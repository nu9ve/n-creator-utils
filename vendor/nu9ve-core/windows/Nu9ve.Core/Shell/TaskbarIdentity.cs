using System.Runtime.InteropServices;

namespace Nu9ve.Shell;

/// <summary>
/// nu9ve-icon-v1 §6 · the taskbar button of one window. In a packaged app the taskbar takes the icon from the package
/// and ignores the window's: <c>AppWindow.SetIcon</c> alone changes nothing there (seen on Windows 11 22000). A window
/// with its own AppUserModelID is drawn with its own icon, and pinning it keeps that icon and
/// <see cref="Relaunch"/>. The price: Windows treats it as another app, so it does not join a pin of the package.
/// </summary>
public static unsafe partial class TaskbarIdentity
{
    /// <summary>What a pin of the window keeps: its id, how to open the app again, its name and its icon.</summary>
    /// <param name="Icon">An <c>.ico</c> in a folder that survives updates: the package's own changes with each version.</param>
    public sealed record Relaunch(string Id, string Command, string DisplayName, string Icon);

    static readonly Guid Format = new("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
    const uint CommandKey = 2, IconKey = 3, NameKey = 4, IdKey = 5;
    const ushort Empty = 0, Wide = 31;
    const int NoApplication = 15703;

    /// <summary>The AppUserModelID of the package this process runs from (<c>family!app</c>), or null without a package.</summary>
    public static string? PackageId()
    {
        uint length = 0;
        if (GetCurrentApplicationUserModelId(ref length, null) == NoApplication || length == 0) return null;
        var buffer = new char[length];
        fixed (char* first = buffer)
            return GetCurrentApplicationUserModelId(ref length, first) == 0 ? new string(first) : null;
    }

    /// <summary>
    /// The relaunch of a packaged app drawn with another of its icons: <paramref name="variant"/> goes in the id, and
    /// the app opens by its package, so an update does not break the pin.
    /// </summary>
    public static Relaunch ForPackage(string packageId, string variant, string displayName, string icon) =>
        new($"{packageId.Replace('!', '.')}.{variant}", $@"explorer.exe shell:AppsFolder\{packageId}", displayName, icon);

    /// <summary>Gives the window its own taskbar identity. False when Windows refuses it; the window keeps the package's.</summary>
    public static bool Set(nint window, Relaunch relaunch)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(relaunch.Id);
        if (relaunch.Id.Length > 128 || relaunch.Id.Contains(' ')) throw new ArgumentException("An AppUserModelID has up to 128 characters and no spaces.", nameof(relaunch));
        // The id goes last: Windows reads the rest when it sees it.
        return Write(window, (CommandKey, relaunch.Command), (NameKey, relaunch.DisplayName), (IconKey, $"{relaunch.Icon},0"), (IdKey, relaunch.Id));
    }

    /// <summary>Back to the identity of the process: the package's icon and its pin.</summary>
    public static bool Clear(nint window) => Write(window, (IdKey, null), (CommandKey, null), (NameKey, null), (IconKey, null));

    /// <summary>The window's own AppUserModelID, or null while it follows the process.</summary>
    public static string? Read(nint window)
    {
        if (Open(window) is not { } store) return null;
        try
        {
            var key = new Key { Format = Format, Id = IdKey };
            Variant value = default;
            var get = (delegate* unmanaged[Stdcall]<void*, Key*, Variant*, int>)(*(void***)store)[5];
            if (get((void*)store, &key, &value) != 0 || value.Type != Wide) return null;
            var text = Marshal.PtrToStringUni(value.Value);
            Marshal.FreeCoTaskMem(value.Value);
            return text;
        }
        finally { Marshal.Release(store); }
    }

    static bool Write(nint window, params (uint Key, string? Value)[] values)
    {
        if (Open(window) is not { } store) return false;
        try
        {
            var set = (delegate* unmanaged[Stdcall]<void*, Key*, Variant*, int>)(*(void***)store)[6];
            var commit = (delegate* unmanaged[Stdcall]<void*, int>)(*(void***)store)[7];
            foreach (var (id, text) in values)
            {
                var key = new Key { Format = Format, Id = id };
                var value = new Variant { Type = text is null ? Empty : Wide, Value = text is null ? 0 : Marshal.StringToCoTaskMemUni(text) };
                var result = set((void*)store, &key, &value);
                if (value.Value != 0) Marshal.FreeCoTaskMem(value.Value);
                if (result < 0) return false;
            }
            return commit((void*)store) >= 0;
        }
        finally { Marshal.Release(store); }
    }

    static nint? Open(nint window)
    {
        var store = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
        return SHGetPropertyStoreForWindow(window, in store, out var opened) == 0 && opened != 0 ? opened : null;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct Key { public Guid Format; public uint Id; }

    [StructLayout(LayoutKind.Sequential)]
    struct Variant { public ushort Type, A, B, C; public nint Value, Rest; }

    [LibraryImport("shell32.dll")]
    private static partial int SHGetPropertyStoreForWindow(nint window, in Guid type, out nint store);

    [LibraryImport("kernel32.dll")]
    private static partial int GetCurrentApplicationUserModelId(ref uint length, char* id);
}
