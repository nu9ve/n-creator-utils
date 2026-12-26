namespace Nu9ve.Stage;

/// <summary>What a scene paints from, in each frame.</summary>
public sealed class StageFrame
{
    /// <summary>Seconds since the scene opened; still when the person turned Windows' animations off.</summary>
    public double Time { get; internal set; }

    /// <summary>Seconds since the previous frame, 0 when still.</summary>
    public double Delta { get; internal set; }

    /// <summary>The install's real fraction, eased between two reports.</summary>
    public double Progress { get; internal set; }

    public StageStep Step { get; internal set; }

    /// <summary>
    /// How awake the scene is, 0…1: near 0 while it waits, up with <see cref="Progress"/>, 1 when it ends. A scene paces
    /// what turns or flies with it, so it opens calm and arrives full.
    /// </summary>
    public double Drive { get; internal set; }

    /// <summary>0…1 at a beat of the music, falling after it.</summary>
    public double Beat { get; internal set; }

    /// <summary>The loudness now, 0…1.</summary>
    public double Level { get; internal set; }

    /// <summary>The spectrum in 16 bands of half an octave or more, low to high, 0…1.</summary>
    public double[] Bands { get; } = new double[16];
}

public enum StageStep { Welcome, Installing, Done }
