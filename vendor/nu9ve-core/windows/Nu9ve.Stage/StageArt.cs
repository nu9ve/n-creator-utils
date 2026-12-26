using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Windows.Foundation;
using Windows.Graphics.DirectX;
using Windows.UI;

namespace Nu9ve.Stage;

/// <summary>
/// A layer of a scene: an image and where it goes, in the units of the drawing. It is kept at the size it has on screen,
/// scaled once with the best filter, so painting it is a copy.
/// </summary>
public sealed class StageLayer(CanvasBitmap image, Rect place) : IDisposable
{
    public CanvasBitmap Image { get; } = image;
    public Rect Place { get; } = place;

    /// <summary>The part of the image under <paramref name="area"/> (units of the drawing).</summary>
    public Rect Source(Rect area)
    {
        double kx = Image.SizeInPixels.Width / Place.Width, ky = Image.SizeInPixels.Height / Place.Height;
        return new((area.X - Place.X) * kx, (area.Y - Place.Y) * ky, area.Width * kx, area.Height * ky);
    }

    public void Dispose() => Image.Dispose();
}

/// <summary>
/// Loads the layers of a scene from files: the color as JPEG and the cut as PNG (<c>name.jpg</c>, <c>name-alfa.png</c>),
/// about a quarter of what one PNG takes for a picture with grain.
/// </summary>
public static class StageArt
{
    public static async Task<StageLayer> LoadAsync(ICanvasResourceCreator device, string folder, string name, Rect place, double scale)
    {
        using var color = await CanvasBitmap.LoadAsync(device, Path.Combine(folder, name + ".jpg"), 96);
        using var cut = await CanvasBitmap.LoadAsync(device, Path.Combine(folder, name + "-alfa.png"), 96);
        using var masked = new AlphaMaskEffect { Source = color, AlphaMask = cut };
        int w = Math.Max(1, (int)Math.Round(place.Width * scale)), h = Math.Max(1, (int)Math.Round(place.Height * scale));
        var image = Target(device, w, h);
        using (var session = image.CreateDrawingSession())
        {
            session.Clear(Color.FromArgb(0, 0, 0, 0));
            session.DrawImage(masked, new Rect(0, 0, w, h), new Rect(0, 0, color.SizeInPixels.Width, color.SizeInPixels.Height), 1, CanvasImageInterpolation.HighQualityCubic);
        }
        return new(image, place);
    }

    /// <summary>The shadow a layer throws: its cut, blurred by <paramref name="blur"/> and moved, in the same units.</summary>
    public static StageLayer Shadow(ICanvasResourceCreator device, StageLayer layer, double blur, double dx, double dy, double opacity, double scale)
    {
        var m = blur * 3;
        var place = new Rect(layer.Place.X - m + dx, layer.Place.Y - m + dy, layer.Place.Width + 2 * m, layer.Place.Height + 2 * m);
        var image = Target(device, Math.Max(1, (int)(place.Width * scale)), Math.Max(1, (int)(place.Height * scale)));
        using var session = image.CreateDrawingSession();
        session.Clear(Color.FromArgb(0, 0, 0, 0));
        using var shadow = new ShadowEffect { Source = layer.Image, BlurAmount = (float)(blur * scale), ShadowColor = Color.FromArgb((byte)(255 * opacity), 0, 0, 0) };
        session.DrawImage(shadow, (float)(m * scale), (float)(m * scale));
        return new(image, place);
    }

    static CanvasRenderTarget Target(ICanvasResourceCreator device, int width, int height) =>
        new(device, width, height, 96, DirectXPixelFormat.B8G8R8A8UIntNormalized, CanvasAlphaMode.Premultiplied);
}
