using System.Runtime.InteropServices;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;

namespace Nu9ve.WinUI.Setup;

/// <summary>
/// A window with the shape of its app (windows-app-v1 §9 «Instalador con identidad»): no frame and no title bar, cut
/// to an outline with <c>SetWindowRgn</c>, dragged by the rectangles the app names (<c>InputNonClientPointerSource</c>).
/// The outline is the app's (<see cref="WindowOutline"/>, in DIPs); this class only applies it.
/// <para>
/// Windows 11 draws a 1 px rounded border around the window's rectangle, outside the region, unless the window asks
/// for no border color (<c>DWMWA_BORDER_COLOR</c> = <c>DWMWA_COLOR_NONE</c>) and no rounding
/// (<c>DWMWA_WINDOW_CORNER_PREFERENCE</c> = <c>DWMWCP_DONOTROUND</c>). <see cref="Apply"/> and <see cref="Reshape"/> ask for both.
/// </para>
/// </summary>
public static partial class ShapedWindow
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Point32 { public int X, Y; }

    [LibraryImport("gdi32.dll")]
    private static partial nint CreatePolygonRgn([In] Point32[] points, int count, int fillMode);

    [LibraryImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool DeleteObject(nint handle);

    [LibraryImport("user32.dll")]
    private static partial int SetWindowRgn(nint hwnd, nint region, [MarshalAs(UnmanagedType.Bool)] bool redraw);

    [LibraryImport("dwmapi.dll")]
    private static partial int DwmSetWindowAttribute(nint hwnd, int attribute, ref uint value, int size);

    const int Winding = 2;
    const int DwmBorderColor = 34, DwmCornerPreference = 33;
    const uint DwmColorNone = 0xFFFFFFFE, DwmDoNotRound = 1;

    /// <summary>Takes the frame and the title bar away and fixes the size: call once, in the window's constructor.</summary>
    public static void Borderless(Window window)
    {
        var presenter = OverlappedPresenter.Create();
        presenter.SetBorderAndTitleBar(false, false);
        presenter.IsResizable = false;
        presenter.IsMaximizable = false;
        window.AppWindow.SetPresenter(presenter);
    }

    /// <summary>
    /// First placement: sizes the window to <paramref name="widthDip"/> × <paramref name="heightDip"/> at
    /// <paramref name="scale"/>, centres it in the work area of its monitor, cuts it to <paramref name="outline"/> (DIPs)
    /// and marks <paramref name="caption"/> (DIPs) as the area that drags it. Call once, when the window loads; when the
    /// scale changes later, call <see cref="Reshape"/>, which does not move the window back to the centre.
    /// </summary>
    public static void Apply(Window window, double widthDip, double heightDip, double scale, IReadOnlyList<OutlinePoint> outline,
        IReadOnlyList<(double X, double Y, double Width, double Height)> caption)
    {
        int w = (int)Math.Round(widthDip * scale), h = (int)Math.Round(heightDip * scale);
        var area = DisplayArea.GetFromWindowId(window.AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        window.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X + (area.Width - w) / 2, area.Y + Math.Max(0, (area.Height - h) / 2), w, h));
        Shape(window, scale, outline, caption);
    }

    /// <summary>
    /// Redoes size, region and drag area for a new <paramref name="scale"/> (<c>XamlRoot.Changed</c> with another
    /// <c>RasterizationScale</c>: a region is in device pixels) and keeps the window's centre where the person left it.
    /// Unlike <see cref="Apply"/> it never re-centres, so a dragged window stays put. <c>XamlRoot.Changed</c> also
    /// arrives on minimize and restore: calling this then is harmless.
    /// </summary>
    public static void Reshape(Window window, double widthDip, double heightDip, double scale, IReadOnlyList<OutlinePoint> outline,
        IReadOnlyList<(double X, double Y, double Width, double Height)> caption)
    {
        int w = (int)Math.Round(widthDip * scale), h = (int)Math.Round(heightDip * scale);
        var now = window.AppWindow.Position;
        var size = window.AppWindow.Size;
        int x = now.X + (size.Width - w) / 2, y = now.Y + (size.Height - h) / 2;
        window.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(x, y, w, h));
        Shape(window, scale, outline, caption);
    }

    static void Shape(Window window, double scale, IReadOnlyList<OutlinePoint> outline,
        IReadOnlyList<(double X, double Y, double Width, double Height)> caption)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
        var native = WindowOutline.Pixels(outline, scale).Select(p => new Point32 { X = p.X, Y = p.Y }).ToArray();
        var region = CreatePolygonRgn(native, native.Length, Winding);
        // On success the window owns the region; only a refused one is ours to delete.
        if (region != 0 && SetWindowRgn(hwnd, region, true) == 0) _ = DeleteObject(region);
        uint none = DwmColorNone, square = DwmDoNotRound;
        _ = DwmSetWindowAttribute(hwnd, DwmBorderColor, ref none, sizeof(uint));
        _ = DwmSetWindowAttribute(hwnd, DwmCornerPreference, ref square, sizeof(uint));
        var rects = caption.Select(r => new Windows.Graphics.RectInt32((int)(r.X * scale), (int)(r.Y * scale), (int)(r.Width * scale), (int)(r.Height * scale))).ToArray();
        InputNonClientPointerSource.GetForWindowId(window.AppWindow.Id).SetRegionRects(NonClientRegionKind.Caption, rects);
    }

    /// <summary>Minimizes the window: a shaped Setup draws its own − button.</summary>
    public static void Minimize(Window window) => (window.AppWindow.Presenter as OverlappedPresenter)?.Minimize();
}
