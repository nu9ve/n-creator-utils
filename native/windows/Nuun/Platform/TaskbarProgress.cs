namespace Nuun.Platform;

/// <summary>
/// The progress on nüün's taskbar button (`ITaskbarList3`), the Windows pair of the Dock's progress (windows-parity
/// §5). The views report a fraction while a long action runs and null when it ends; nothing else draws there.
/// </summary>
/// <remarks>
/// The COM object is reached by its vtable, so there is no interop interface to keep in step with the SDK. Every call
/// is best effort: before the button exists (or under QA, with no shell) it fails silently and the next call tries
/// again. UI thread only, like the window it marks.
/// </remarks>
public static unsafe class TaskbarProgress
{
    static readonly Guid TaskbarListClass = new("56FDF344-FD6D-11d0-958A-006097C9A090");
    static readonly Guid TaskbarList3 = new("EA1AFB91-9E28-4B86-90E9-9E9F8A5EEFAF");

    // ITaskbarList3 vtable: IUnknown (0–2), ITaskbarList (HrInit 3 … SetActiveAlt 7), ITaskbarList2 (8),
    // then SetProgressValue 9 and SetProgressState 10.
    const int HrInitSlot = 3;
    const int SetProgressValueSlot = 9;
    const int SetProgressStateSlot = 10;

    const int NoProgress = 0x0;
    const int Indeterminate = 0x1;
    const int Normal = 0x2;

    static nint list;
    static bool failed;

    /// <summary>
    /// Shows <paramref name="fraction"/> (0…1) on the button of <paramref name="shell"/>; null removes it. A value
    /// that is not a number shows the moving bar (the action runs, its size is not known yet).
    /// </summary>
    public static void Set(MainWindow shell, double? fraction)
    {
        if (Instance() is not { } taskbar) return;
        var window = WinRT.Interop.WindowNative.GetWindowHandle(shell);
        if (window == 0) return;
        var vtable = *(nint**)taskbar;
        var setState = (delegate* unmanaged[Stdcall]<nint, nint, int, int>)vtable[SetProgressStateSlot];
        if (fraction is not { } value)
        {
            _ = setState(taskbar, window, NoProgress);
            return;
        }
        if (double.IsNaN(value))
        {
            _ = setState(taskbar, window, Indeterminate);
            return;
        }
        const ulong total = 1000;
        var done = (ulong)Math.Round(Math.Clamp(value, 0, 1) * total);
        _ = setState(taskbar, window, Normal);
        var setValue = (delegate* unmanaged[Stdcall]<nint, nint, ulong, ulong, int>)vtable[SetProgressValueSlot];
        _ = setValue(taskbar, window, done, total);
    }

    static nint? Instance()
    {
        if (list != 0) return list;
        if (failed) return null;
        if (Win32.CoCreateInstance(TaskbarListClass, 0, Win32.CLSCTX_INPROC_SERVER, TaskbarList3, out var created) < 0 || created == 0)
        {
            failed = true;
            return null;
        }
        var vtable = *(nint**)created;
        var init = (delegate* unmanaged[Stdcall]<nint, int>)vtable[HrInitSlot];
        if (init(created) < 0)
        {
            // Released through IUnknown::Release (slot 2): the object was made but cannot be used.
            _ = ((delegate* unmanaged[Stdcall]<nint, uint>)vtable[2])(created);
            failed = true;
            return null;
        }
        list = created;
        return list;
    }
}
