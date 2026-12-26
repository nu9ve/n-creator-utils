using System.Runtime.InteropServices;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;

namespace Nu9ve.Stage;

/// <summary>
/// A window with nothing behind its content: what the content does not paint shows the desktop, pixel by pixel, so the
/// edge of a drawing is as smooth as the drawing. WinUI 3 has no switch for it: the backdrop is a transparent brush, and
/// the window asks DWM to blend its own surface (blur behind over an empty region) and erases it to zero.
/// </summary>
public sealed partial class ClearBackdrop : SystemBackdrop
{
    [StructLayout(LayoutKind.Sequential)] private struct Queue { public int Size, Thread, Apartment; }
    [StructLayout(LayoutKind.Sequential)] private struct Blur { public uint Flags; public int Enable; public nint Region; public int Maximized; }
    [StructLayout(LayoutKind.Sequential)] private struct Rect32 { public int Left, Top, Right, Bottom; }

    [LibraryImport("CoreMessaging.dll")] private static partial int CreateDispatcherQueueController(Queue options, out nint controller);
    [LibraryImport("dwmapi.dll")] private static partial int DwmEnableBlurBehindWindow(nint hwnd, in Blur blur);
    [LibraryImport("dwmapi.dll")] private static partial int DwmExtendFrameIntoClientArea(nint hwnd, in Rect32 margins);
    [LibraryImport("gdi32.dll")] private static partial nint CreateRectRgn(int left, int top, int right, int bottom);
    [LibraryImport("gdi32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool DeleteObject(nint handle);
    [LibraryImport("gdi32.dll")] private static partial nint CreateSolidBrush(uint color);
    [LibraryImport("user32.dll")] private static partial int FillRect(nint dc, in Rect32 rect, nint brush);
    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetClientRect(nint hwnd, out Rect32 rect);
    [LibraryImport("comctl32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool SetWindowSubclass(nint hwnd, nint procedure, nuint id, nint data);
    [LibraryImport("comctl32.dll")] private static partial nint DefSubclassProc(nint hwnd, uint message, nint w, nint l);

    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool SetWindowPos(nint hwnd, nint after, int x, int y, int width, int height, uint flags);

    delegate nint Subclass(nint hwnd, uint message, nint w, nint l, nuint id, nint data);
    const uint EraseBackground = 0x0014, SizeClient = 0x0083, CompositionChanged = 0x031E;
    const uint FrameChanged = 0x0037; // SWP_FRAMECHANGED, without moving, sizing, reordering or activating

    static nint queue;
    static readonly nint black = CreateSolidBrush(0);
    readonly Subclass procedure;
    readonly nint hwnd;
    global::Windows.UI.Composition.Compositor? compositor;

    /// <summary>Clears <paramref name="window"/>. Call once, in its constructor, after taking its frame away.</summary>
    public static void Apply(Window window) => window.SystemBackdrop = new ClearBackdrop(WinRT.Interop.WindowNative.GetWindowHandle(window));

    ClearBackdrop(nint hwnd)
    {
        this.hwnd = hwnd;
        procedure = OnMessage;
        _ = SetWindowSubclass(hwnd, Marshal.GetFunctionPointerForDelegate(procedure), 9, 0);
        Blend();
        _ = SetWindowPos(hwnd, 0, 0, 0, 0, 0, FrameChanged);
    }

    protected override void OnTargetConnected(ICompositionSupportsSystemBackdrop target, XamlRoot root)
    {
        // The brush is of the system compositor, which wants a system dispatcher queue on the thread.
        if (queue == 0 && global::Windows.System.DispatcherQueue.GetForCurrentThread() is null)
            _ = CreateDispatcherQueueController(new Queue { Size = Marshal.SizeOf<Queue>(), Thread = 2, Apartment = 2 }, out queue);
        compositor ??= new();
        target.SystemBackdrop = compositor.CreateColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0));
        Blend();
    }

    /// <summary>Nothing here follows the theme or the focus; the base would look for a target it never registered.</summary>
    protected override void OnDefaultSystemBackdropConfigurationChanged(ICompositionSupportsSystemBackdrop target, XamlRoot root) { }

    protected override void OnTargetDisconnected(ICompositionSupportsSystemBackdrop target)
    {
        target.SystemBackdrop = null;
    }

    void Blend()
    {
        _ = DwmExtendFrameIntoClientArea(hwnd, default);
        var region = CreateRectRgn(-2, -2, -1, -1);
        _ = DwmEnableBlurBehindWindow(hwnd, new Blur { Flags = 3, Enable = 1, Region = region });
        _ = DeleteObject(region);
    }

    nint OnMessage(nint window, uint message, nint w, nint l, nuint id, nint data)
    {
        // A window without border or title bar still keeps a 3 px dialog frame, white around the drawing: all of it is content.
        if (message == SizeClient && w != 0) return 0;
        if (message == EraseBackground && GetClientRect(window, out var area))
        {
            _ = FillRect(w, area, black);
            return 1;
        }
        if (message == CompositionChanged) Blend();
        return DefSubclassProc(window, message, w, l);
    }
}
