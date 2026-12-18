using Nu9ve.Shell;

namespace Nuun.Core.Shell;

/// <summary>
/// One window, four presentations of the same state (docs/features/nuun-window.md, NuunCore/WindowMode.swift).
/// `Processing` is the 4:3 window while a flow run applies; «Detalles» grows it downward.
/// </summary>
public enum WindowMode { Compact, Selection, Full, Processing }

public static class WindowLayout
{
    // Mismos puntos que en Mac (440×700, 780×820, 1180×900, 480×360). En Windows son DIPs; AppWindow los
    // multiplica por la escala del monitor (windows-app-v1 §2: mínimos reales por DPI).
    public static (double Width, double Height) Size(WindowMode mode) => mode switch
    {
        WindowMode.Compact => (440, 700),
        WindowMode.Selection => (780, 820),
        WindowMode.Processing => (480, 360),
        _ => (1180, 900),
    };

    public static (double Width, double Height) MinimumSize(WindowMode mode) => mode switch
    {
        WindowMode.Compact => (400, 560),
        WindowMode.Selection => (640, 560),
        WindowMode.Processing => (420, 320),
        _ => (760, 600),
    };

    /// <summary>`processing` with «Detalles» open: the same width and top edge, taller.</summary>
    public const double ProcessingDetailsHeight = 640;

    /// <summary>Compact floats above other windows, like the Mac app; the rest stay normal.</summary>
    public static bool AlwaysOnTop(WindowMode mode) => mode == WindowMode.Compact;

    /// <summary>Ctrl+\: compact ↔ full. From `processing` or `selection` it goes back to full.</summary>
    public static WindowMode Toggle(WindowMode mode) => mode == WindowMode.Full ? WindowMode.Compact : WindowMode.Full;

    public static (int X, int Y, int Width, int Height) Fit((int X, int Y, int Width, int Height) frame, (int X, int Y, int Width, int Height) workArea) => Layout.Fit(frame, workArea);

    public static double Gutter(double width) => Layout.Gutter(width);

    /// <summary>
    /// Where a window without a saved frame goes. Compact: its center at three quarters of the width and a little above
    /// the middle, beside what the person is doing (Mac `WindowPlacement.compact`); the others centered. Always inside.
    /// </summary>
    public static (int X, int Y, int Width, int Height) Place(WindowMode mode, int width, int height, (int X, int Y, int Width, int Height) workArea)
    {
        var (cx, cy) = mode == WindowMode.Compact ? (0.75, 0.44) : (0.5, 0.5);
        var x = workArea.X + (int)Math.Round(workArea.Width * cx - width / 2.0);
        var y = workArea.Y + (int)Math.Round(workArea.Height * cy - height / 2.0);
        return Fit((x, y, width, height), workArea);
    }

    /// <summary>
    /// The `processing` frame with or without «Detalles»: the width and the top edge stay, the height changes (in
    /// physical pixels, <paramref name="scale"/> per DIP), and it stays inside the work area.
    /// </summary>
    public static (int X, int Y, int Width, int Height) ProcessingFrame((int X, int Y, int Width, int Height) frame, bool details, double scale,
        (int X, int Y, int Width, int Height) workArea)
    {
        var height = (int)Math.Round((details ? ProcessingDetailsHeight : Size(WindowMode.Processing).Height) * scale);
        return Fit((frame.X, frame.Y, frame.Width, height), workArea);
    }

    /// <summary>
    /// Whether applying shrinks the window to `processing`: only a full window the person left as a window. Full
    /// screen, a maximized window or one that fills the work area keep their size and show the large progress.
    /// </summary>
    public static bool EntersProcessing(WindowMode current, (int Width, int Height) frame, (int Width, int Height) workArea, bool fullScreen, bool maximized) =>
        current == WindowMode.Full && !fullScreen && !maximized && workArea.Width > 0
        && (frame.Width < workArea.Width * 0.95 || frame.Height < workArea.Height * 0.95);
}

/// <summary>What the title bar keeps as it narrows. A pure rule so it can be tested (windows-app-v1 §1).</summary>
public sealed record TitleBarFit(bool NavigationLabels, bool Disks, bool Subtitle, bool Wordmark, bool DiskFree = false)
{
    // Como en Mac (`WindowTopBar`, `TitleBarDisks`): por debajo de 900 las pestañas quedan sólo con su ícono
    // (con su nombre accesible), y los chips de disco ceden antes que las pestañas: caben desde 950 + 90 por disco
    // y muestran el espacio libre desde 1150 + 160 por disco. La marca es lo último.
    public static TitleBarFit For(double width, int disks = 0) => new(
        NavigationLabels: width >= 900,
        Disks: width >= 950 + 90 * Math.Max(0, disks),
        Subtitle: width >= 950,
        Wordmark: width >= 360,
        DiskFree: width >= 1150 + 160 * Math.Max(0, disks));
}
