namespace Nu9ve.Theme;

// nu9ve-icon-v1 §4 y §6 · la marca de la barra de título, la silueta de mark-20@3x.png, al tamaño y con la tinta que pide
// la ventana. En Mac lo hace el sistema con la plantilla de mark.pdf.

/// <summary>
/// A monochrome mark kept as its alpha channel (row by row, one byte a pixel), drawn at an exact pixel size in one ink.
/// Each pixel is the average of the area it covers, so thin lines soften instead of breaking when the mark shrinks.
/// </summary>
public sealed record MarkRaster(byte[] Alpha, int Width, int Height)
{
    /// <summary>Width over height.</summary>
    public double Aspect => (double)Width / Height;

    /// <summary>The silhouette of an image in 8-bit BGRA or RGBA.</summary>
    public static MarkRaster FromPixels(ReadOnlySpan<byte> pixels, int width, int height)
    {
        if (width <= 0 || height <= 0 || pixels.Length != width * height * 4) throw new ArgumentException("The pixels do not match the size.", nameof(pixels));
        var alpha = new byte[width * height];
        for (var i = 0; i < alpha.Length; i++) alpha[i] = pixels[i * 4 + 3];
        return new MarkRaster(alpha, width, height);
    }

    /// <summary>The mark in premultiplied BGRA at <paramref name="width"/>×<paramref name="height"/> pixels.</summary>
    public byte[] Render(int width, int height, byte red, byte green, byte blue, byte opacity = 255)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(width);
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(height);
        var across = Spans(Width, width);
        var down = Spans(Height, height);
        var result = new byte[width * height * 4];
        for (var y = 0; y < height; y++)
            for (var x = 0; x < width; x++)
            {
                double sum = 0;
                foreach (var (row, tall) in down[y])
                    foreach (var (column, wide) in across[x])
                        sum += Alpha[row * Width + column] * tall * wide;
                var alpha = sum * opacity / 255;
                var at = (y * width + x) * 4;
                result[at] = Level(blue * alpha / 255);
                result[at + 1] = Level(green * alpha / 255);
                result[at + 2] = Level(red * alpha / 255);
                result[at + 3] = Level(alpha);
            }
        return result;
    }

    static byte Level(double value) => (byte)Math.Clamp(Math.Round(value), 0, 255);

    /// <summary>For each target pixel, the source pixels it covers and how much of it each one fills (they add up to 1).</summary>
    static (int Index, double Share)[][] Spans(int source, int target)
    {
        var step = (double)source / target;
        var spans = new (int, double)[target][];
        for (var i = 0; i < target; i++)
        {
            double from = i * step, to = Math.Min(source, (i + 1) * step);
            var span = new List<(int, double)>();
            for (var pixel = (int)from; pixel < source && pixel < to; pixel++)
            {
                var share = (Math.Min(to, pixel + 1) - Math.Max(from, pixel)) / (to - from);
                if (share > 0) span.Add((pixel, share));
            }
            spans[i] = [.. span];
        }
        return spans;
    }
}
