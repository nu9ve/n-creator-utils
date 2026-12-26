using Microsoft.Graphics.Canvas;
using Windows.Foundation;
using Windows.UI;

namespace Nu9ve.Stage;

/// <summary>
/// The drawing of a Setup in one of its styles, <see cref="StageSpec.Width"/> × <see cref="StageSpec.Height"/> units with
/// y down. What it does not paint is not window. From the window's thread.
/// </summary>
public abstract class StageScene : IDisposable
{
    /// <summary>Loads the art for a screen where one unit is <paramref name="scale"/> pixels; again when that changes.</summary>
    public abstract Task LoadAsync(CanvasDevice device, double scale);

    public abstract void Draw(CanvasDrawingSession session, StageFrame frame);

    public abstract void Dispose();

    protected static Color Rgb(uint color, double alpha = 1) =>
        Color.FromArgb((byte)(255 * Math.Clamp(alpha, 0, 1)), (byte)(color >> 16), (byte)(color >> 8), (byte)color);

    protected static void Paint(CanvasDrawingSession session, StageLayer layer, double opacity = 1, CanvasComposite composite = CanvasComposite.SourceOver) =>
        session.DrawImage(layer.Image, layer.Place, layer.Image.Bounds, (float)opacity, CanvasImageInterpolation.Linear, composite);
}
