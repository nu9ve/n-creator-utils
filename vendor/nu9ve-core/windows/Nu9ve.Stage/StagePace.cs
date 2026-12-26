namespace Nu9ve.Stage;

/// <summary>The numbers that move a scene. Pure: Nu9ve.Setup.Tests proves them without a window.</summary>
public static class StagePace
{
    /// <summary>What a scene does while nobody has asked for anything: it breathes.</summary>
    public const double Idle = 0.06;

    /// <summary>Where <see cref="StageFrame.Drive"/> goes: calm in the welcome, up as the install advances, full at the end.</summary>
    public static double Drive(StageStep step, double progress) => step switch
    {
        StageStep.Done => 1,
        StageStep.Installing => Idle + (0.62 - Idle) * Math.Pow(Math.Clamp(progress, 0, 1), 1.4),
        _ => Idle,
    };

    /// <summary>One value going to another with a time constant, the same at any frame rate.</summary>
    public static double Ease(double from, double to, double seconds, double constant) =>
        constant <= 0 ? to : to + (from - to) * Math.Exp(-Math.Max(0, seconds) / constant);

    /// <summary>
    /// Where the next sample of a loop comes from: <paramref name="position"/> as it is until <paramref name="end"/>, and
    /// from there back one <paramref name="loop"/>. The file carries the start of the next turn after its end, so the
    /// jump lands on the same music.
    /// </summary>
    public static long Wrap(long position, long end, long loop) => position < end || loop <= 0 ? position : end - loop + (position - end) % loop;

    /// <summary>Splits a magnitude spectrum in bands half an octave wide, in 0…1 over 60 dB, as an analyser shows it.</summary>
    public static void Bands(ReadOnlySpan<float> magnitude, Span<double> bands)
    {
        for (var i = 0; i < bands.Length; i++)
        {
            int low = (int)Math.Pow(2, i * 0.5), high = Math.Max(low + 1, (int)Math.Pow(2, (i + 1) * 0.5));
            var peak = 0f;
            for (var k = low; k < high && k < magnitude.Length; k++) peak = Math.Max(peak, magnitude[k]);
            bands[i] = Math.Clamp((20 * Math.Log10(peak + 1e-9) + 62) / 50, 0, 1);
        }
    }

    /// <summary>The magnitudes of a real signal of 2ⁿ samples under a Hann window, one per bin up to half the rate.</summary>
    public static void Spectrum(ReadOnlySpan<float> signal, Span<float> magnitude)
    {
        var n = signal.Length;
        Span<double> re = stackalloc double[n], im = stackalloc double[n];
        for (int i = 0, j = 0; i < n; i++)
        {
            re[j] = signal[i] * (0.5 - 0.5 * Math.Cos(2 * Math.PI * i / n));
            im[j] = 0;
            var bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) j ^= bit;
            j ^= bit;
        }
        for (var size = 2; size <= n; size <<= 1)
        {
            var step = -2 * Math.PI / size;
            for (var k = 0; k < size / 2; k++)
            {
                double c = Math.Cos(step * k), s = Math.Sin(step * k);
                for (var a = k; a < n; a += size)
                {
                    var b = a + size / 2;
                    double x = re[b] * c - im[b] * s, y = re[b] * s + im[b] * c;
                    (re[b], im[b]) = (re[a] - x, im[a] - y);
                    (re[a], im[a]) = (re[a] + x, im[a] + y);
                }
            }
        }
        for (var i = 0; i < magnitude.Length; i++) magnitude[i] = (float)(Math.Sqrt(re[i] * re[i] + im[i] * im[i]) * 4 / n);
    }
}
