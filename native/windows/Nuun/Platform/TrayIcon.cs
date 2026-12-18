using System.Runtime.InteropServices;
using Nu9ve.WinUI;
using Nuun.Core.Localization;

namespace Nuun.Platform;

/// <summary>
/// nüün's icon in the notification area (windows-app-v1 §8: `Shell_NotifyIcon` v4 with a Win32 menu, no XAML), the
/// pair of the Mac's `NSStatusItem`. Its menu is the Mac's, in the same order: Abrir nüün…, Importador rápido…,
/// Cancelar operación, Ajustes…, Silenciar sonidos and Salir. The tooltip marks «…» while something runs and «•» when
/// something waits on the person, as the Mac's title does.
/// </summary>
/// <remarks>
/// The icon lives in the window's process, on its UI thread, through a hidden top-level window (a message-only window
/// would miss `TaskbarCreated`, so the icon would not come back after Explorer restarts). A per-user background host
/// (`--background-host`, as nove) is the next step and is not here yet.
/// </remarks>
public sealed unsafe class TrayIcon : IDisposable
{
    const uint CallbackMessage = Win32.WM_APP + 1;
    const uint IconId = 1;
    const string WindowClass = "nuun.tray";

    enum Command : uint { Open = 1, Importer, Cancel, Settings, Mute, Quit }

    static nuint Id(Command command) => (uint)command;

    static TrayIcon? current;
    static uint taskbarCreated;
    static bool classRegistered;

    readonly MainWindow shell;
    readonly Action quit;
    readonly nint window;
    nint icon;
    string iconPath = "";
    string tip = "";
    bool added;
    bool disposed;

    /// <param name="quit">«Salir»: the app decides how (it pauses a running copy first).</param>
    public TrayIcon(MainWindow shell, Action quit)
    {
        this.shell = shell;
        this.quit = quit;
        current = this;
        var instance = Win32.GetModuleHandleW(null);
        if (!classRegistered)
        {
            var name = Marshal.StringToHGlobalUni(WindowClass); // kept for the life of the process, as the class
            var windowClass = new Win32.WNDCLASSEXW
            {
                cbSize = (uint)sizeof(Win32.WNDCLASSEXW),
                lpfnWndProc = (nint)(delegate* unmanaged<nint, uint, nint, nint, nint>)&WindowProcedure,
                hInstance = instance,
                lpszClassName = name,
            };
            classRegistered = Win32.RegisterClassExW(windowClass) != 0;
            taskbarCreated = Win32.RegisterWindowMessageW("TaskbarCreated");
        }
        // Top-level and never shown: it only receives the icon's messages and Explorer's broadcasts.
        window = Win32.CreateWindowExW(0, WindowClass, "nüün", 0, 0, 0, 0, 0, 0, 0, instance, 0);
        Update();
        Sounds.MutedChanged += Update;
    }

    /// <summary>True once the icon is in the notification area: only then may closing the window hide it.</summary>
    public bool Shown => added && !disposed;

    /// <summary>Reads the state again: icon (the chosen variant) and tooltip. UI thread.</summary>
    public void Update()
    {
        if (disposed || window == 0) return;
        var path = MainWindow.IconPath();
        if (path != iconPath || icon == 0)
        {
            var loaded = Win32.LoadImageW(0, path, Win32.IMAGE_ICON, Win32.GetSystemMetrics(Win32.SM_CXSMICON),
                Win32.GetSystemMetrics(Win32.SM_CYSMICON), Win32.LR_LOADFROMFILE);
            if (loaded != 0)
            {
                if (icon != 0) Win32.DestroyIcon(icon);
                icon = loaded;
                iconPath = path;
            }
        }
        tip = Tip();
        var data = Data(Win32.NIF_ICON | Win32.NIF_TIP | Win32.NIF_SHOWTIP | Win32.NIF_MESSAGE);
        if (!added)
        {
            added = Win32.Shell_NotifyIconW(Win32.NIM_ADD, ref data);
            if (added)
            {
                data.uVersion = Win32.NOTIFYICON_VERSION_4;
                Win32.Shell_NotifyIconW(Win32.NIM_SETVERSION, ref data);
            }
        }
        else Win32.Shell_NotifyIconW(Win32.NIM_MODIFY, ref data);
    }

    /// <summary>«nüün …» while something runs, «nüün •» when something waits on the person (Mac status item).</summary>
    string Tip()
    {
        var state = shell.State;
        if (state.Busy)
            return state.Progress is { } progress && progress.Verb.Length > 0
                ? $"nüün … {progress.Verb} · {progress.Fraction:P0}"
                : "nüün … " + Loc.T("copiando");
        if (state.Operation is { } doing) return $"nüün … {doing}";
        var attention = state.Attention;
        if (attention > 0) return "nüün • " + Loc.Count(attention, "{0} pendiente", "{0} pendientes");
        return Sounds.Muted ? "nüün · " + Loc.T("sonidos silenciados") : "nüün";
    }

    Win32.NOTIFYICONDATAW Data(uint flags)
    {
        var data = new Win32.NOTIFYICONDATAW
        {
            cbSize = (uint)sizeof(Win32.NOTIFYICONDATAW),
            hWnd = window,
            uID = IconId,
            uFlags = flags,
            uCallbackMessage = CallbackMessage,
            hIcon = icon,
        };
        data.SetTip(tip);
        return data;
    }

    [UnmanagedCallersOnly]
    static nint WindowProcedure(nint hwnd, uint message, nint wParam, nint lParam)
    {
        try
        {
            if (current is { disposed: false } tray && hwnd == tray.window)
            {
                if (message == CallbackMessage)
                {
                    tray.OnIcon((uint)(lParam.ToInt64() & 0xFFFF), wParam);
                    return 0;
                }
                if (message == taskbarCreated && taskbarCreated != 0)
                {
                    // Explorer restarted: the icon is gone and must be added again.
                    tray.added = false;
                    tray.Update();
                    return 0;
                }
            }
        }
        catch (Exception error)
        {
            // Nothing may cross back into Win32; keep it for diagnosis (no media data).
            Storage.Write("last-tray-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
        }
        return Win32.DefWindowProcW(hwnd, message, wParam, lParam);
    }

    void OnIcon(uint @event, nint anchor)
    {
        switch (@event)
        {
            case Win32.NIN_SELECT or Win32.NIN_KEYSELECT or Win32.WM_LBUTTONDBLCLK:
                Run(Command.Open);
                break;
            case Win32.WM_CONTEXTMENU or Win32.WM_RBUTTONUP:
                // v4: the anchor's screen coordinates come in wParam (GET_X_LPARAM / GET_Y_LPARAM).
                var value = anchor.ToInt64();
                var x = (short)(value & 0xFFFF);
                var y = (short)((value >> 16) & 0xFFFF);
                if (@event == Win32.WM_RBUTTONUP && Win32.GetCursorPos(out var cursor)) (x, y) = ((short)cursor.X, (short)cursor.Y);
                ShowMenu(x, y);
                break;
        }
    }

    void ShowMenu(int x, int y)
    {
        var menu = Win32.CreatePopupMenu();
        if (menu == 0) return;
        try
        {
            var busy = shell.State.Busy;
            Win32.AppendMenuW(menu, Win32.MF_STRING, Id(Command.Open), Loc.T("Abrir nüün…"));
            Win32.AppendMenuW(menu, Win32.MF_STRING, Id(Command.Importer), Loc.T("Importador rápido…"));
            // The catalog's «Cancelar operación» (ingest.cancel): only while a copy runs; it pauses at a recoverable point.
            Win32.AppendMenuW(menu, busy ? Win32.MF_STRING : Win32.MF_GRAYED, Id(Command.Cancel), Loc.T("Cancelar operación"));
            Win32.AppendMenuW(menu, Win32.MF_SEPARATOR, 0, null);
            Win32.AppendMenuW(menu, Win32.MF_STRING, Id(Command.Settings), Loc.T("Ajustes…"));
            Win32.AppendMenuW(menu, Win32.MF_STRING, Id(Command.Mute), Sounds.MuteTitle + "\tCtrl+Alt+S");
            Win32.AppendMenuW(menu, Win32.MF_STRING, Id(Command.Quit), Loc.T(busy ? "Salir (pausa la copia)" : "Salir"));
            Win32.SetMenuDefaultItem(menu, (uint)Command.Open, 0);
            // KB135788: the menu closes when focus leaves only if its owner is in front, and WM_NULL after it.
            Win32.SetForegroundWindow(window);
            var chosen = Win32.TrackPopupMenuEx(menu, Win32.TPM_RIGHTBUTTON | Win32.TPM_RETURNCMD | Win32.TPM_NONOTIFY, x, y, window, 0);
            Win32.PostMessageW(window, Win32.WM_NULL, 0, 0);
            if (chosen > 0) Run((Command)chosen);
        }
        finally
        {
            Win32.DestroyMenu(menu);
        }
    }

    void Run(Command command)
    {
        switch (command)
        {
            case Command.Open: Activation.Go("open"); break;
            case Command.Importer: Activation.Go("importer"); break;
            case Command.Cancel: shell.State.Cancel(); break;
            case Command.Settings: shell.OpenSettings(); break;
            case Command.Mute: Sounds.ToggleMuted(); break;
            case Command.Quit: quit(); break;
        }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        Sounds.MutedChanged -= Update;
        if (added)
        {
            var data = Data(0);
            Win32.Shell_NotifyIconW(Win32.NIM_DELETE, ref data);
            added = false;
        }
        if (window != 0) Win32.DestroyWindow(window);
        if (icon != 0) Win32.DestroyIcon(icon);
        icon = 0;
        if (current == this) current = null;
    }
}
