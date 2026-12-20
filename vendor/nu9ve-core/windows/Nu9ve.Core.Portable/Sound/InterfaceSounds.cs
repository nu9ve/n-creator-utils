using System.Globalization;

namespace Nu9ve.Sound;

/// <summary>
/// One interaction, as the player gets it. <see cref="Direction"/> follows the movement (a tab, a step);
/// <see cref="DurationMs"/> is a panel's animation; <see cref="Placement"/> is where it happened, −1 the far left of the
/// window and 1 the far right; <see cref="Intensity"/> is 0…1 for a gesture with a real force; <see cref="Level"/> is the
/// gain the settings give (volume × channel × level of the signal).
/// </summary>
public readonly record struct SoundExpression(int Direction = 0, double? DurationMs = null, double Placement = 0,
    double? Intensity = null, double Level = 1);

/// <summary>Where a decided sound goes: the player of the platform, or a stand-in in tests that plays nothing.</summary>
public interface ISoundSink
{
    /// <summary>Gets ready what plays first in a theme (§5): the next click must not wait.</summary>
    void Prepare(SoundTheme theme, SoundGesture[] gestures);

    void Play(SoundGesture gesture, SoundTheme theme, SoundExpression expression, DateTimeOffset now);
}

/// <summary>
/// The recipe the suite plays (§1) and the level targets of each gesture: the loudness and the true-peak ceiling a
/// file of a sound pack must meet (§10). The same table as SoundLevels in Nu9veSound.
/// </summary>
public static class SoundRecipe
{
    /// <summary>The web recipe's version, the same as <c>data/sound/web-reference-v3.json</c>: a new recipe changes both.</summary>
    public const int Version = 3;

    /// <summary>The loudness (LUFS) and true-peak ceiling (dBTP) of a gesture.</summary>
    public static (double Loudness, double TruePeakMax) Target(SoundGesture gesture) => gesture switch
    {
        SoundGesture.Hover => (-37, -20),
        SoundGesture.Focus => (-33, -16),
        SoundGesture.Select => (-30, -14),
        SoundGesture.Tab => (-31, -14),
        SoundGesture.Nav => (-32, -15),
        SoundGesture.ToggleOn => (-30, -14),
        SoundGesture.ToggleOff => (-31, -14),
        SoundGesture.Expand => (-32, -15),
        SoundGesture.Collapse => (-34, -16),
        SoundGesture.PopupOpen => (-31, -14),
        SoundGesture.PopupClose => (-34, -16),
        SoundGesture.Drop => (-29, -12),
        SoundGesture.Send => (-28, -11),
        SoundGesture.Open => (-25, -9),
        SoundGesture.Close => (-27, -9),
        SoundGesture.Enter => (-24, -8),
        SoundGesture.Back => (-26, -9),
        SoundGesture.Warning => (-25, -9),
        SoundGesture.Undo => (-27, -10),
        SoundGesture.Error => (-23, -7),
        SoundGesture.Startup => (-22, -6),
        SoundGesture.Success => (-18, -4),
        SoundGesture.Discovery => (-16, -4),
        SoundGesture.Shift => (-20, -5),
        SoundGesture.Portal => (-17, -4),
        _ => (-14, -3),
    };

    /// <summary>The gestures whose files come in two directions as well (§4, path A): <c>tab</c> and <c>nav</c>.</summary>
    public static bool HasDirections(SoundGesture gesture) => gesture is SoundGesture.Tab or SoundGesture.Nav;

    /// <summary>The variants of each file of a pack (§4, path A).</summary>
    public const int Variants = 3;

    /// <summary>
    /// Where a pack keeps one file, relative to its folder: <c>win99/tab+1-0.wav</c>, <c>light/select-2.wav</c>. A
    /// proposal of this port: the contract fixes what is exported (§4) but not yet the names; the exporter that writes
    /// the pack decides, and the player takes any other layout through its resolver.
    /// </summary>
    public static string PackPath(SoundTheme theme, SoundGesture gesture, int direction, int variant)
    {
        var turn = HasDirections(gesture) && direction != 0 ? (direction > 0 ? "+1" : "-1") : "";
        return string.Create(CultureInfo.InvariantCulture, $"{theme.Code()}/{gesture.Code()}{turn}-{variant}.wav");
    }
}

/// <summary>
/// The realtime rules of the source's player (§5), apart from any audio: the minimum time between two takes of a gesture,
/// how many voices of one gesture sound at once, and the fatigue that softens a run of repeats. The same numbers as
/// SoundPlayer in Nu9veSound (<c>MIN_RETRIGGER_MS</c>, <c>MAX_VOICES_PER_ACTION</c> of the web engine).
/// </summary>
public sealed class SoundThrottle
{
    /// <summary>How long a run of repeats softens: a pointer sweeping a list should not hammer.</summary>
    public const double StreakWindowSeconds = 0.28;
    public const double StreakFloor = 0.62;
    /// <summary>The player closes the audio after this long without sound, so a quiet app does not keep it open (§5).</summary>
    public static readonly TimeSpan Idle = TimeSpan.FromSeconds(20);
    /// <summary>How long a stolen voice fades instead of clicking.</summary>
    public static readonly TimeSpan StolenFade = TimeSpan.FromMilliseconds(12);

    readonly Dictionary<SoundGesture, DateTimeOffset> lastTrigger = new();
    readonly Dictionary<SoundGesture, int> streak = new();

    /// <summary>Milliseconds between two takes of the gesture, or null when it has no limit.</summary>
    public static double? MinimumRetriggerMs(SoundGesture gesture) => gesture switch
    {
        SoundGesture.Hover => 32,
        SoundGesture.Focus => 55,
        SoundGesture.Select or SoundGesture.Tab or SoundGesture.Nav or SoundGesture.ToggleOn or SoundGesture.ToggleOff => 18,
        SoundGesture.PopupOpen or SoundGesture.PopupClose => 30,
        SoundGesture.Send => 40,
        _ => null,
    };

    /// <summary>How many voices of the gesture sound at once; a new one steals the oldest.</summary>
    public static int MaximumVoices(SoundGesture gesture) => gesture switch
    {
        SoundGesture.Hover or SoundGesture.Tab or SoundGesture.Nav => 3,
        SoundGesture.Focus or SoundGesture.ToggleOn or SoundGesture.ToggleOff or SoundGesture.Expand or SoundGesture.Collapse
            or SoundGesture.PopupOpen or SoundGesture.PopupClose or SoundGesture.Send => 2,
        SoundGesture.Select => 4,
        _ => 3,
    };

    /// <summary>
    /// The gain over the take's for a take of <paramref name="gesture"/> at <paramref name="now"/>, or null when it comes
    /// too soon after the last one and does not play. A repeat inside the streak window plays a little softer each time,
    /// down to <see cref="StreakFloor"/>.
    /// </summary>
    public double? Take(SoundGesture gesture, DateTimeOffset now)
    {
        var minimum = MinimumRetriggerMs(gesture);
        var known = lastTrigger.TryGetValue(gesture, out var last);
        if (minimum is { } ms && known && (now - last).TotalMilliseconds < ms) return null;
        var gain = 1.0;
        if (minimum is not null)
        {
            var repeat = known && (now - last).TotalSeconds < StreakWindowSeconds;
            var count = repeat ? streak.GetValueOrDefault(gesture) + 1 : 0;
            streak[gesture] = count;
            gain = Math.Max(StreakFloor, Math.Pow(0.94, count));
        }
        lastTrigger[gesture] = now;
        return gain;
    }
}

/// <summary>
/// An app's interface sounds (nu9ve-sound-v1): signals in, the settings and the moment decide, the player plays. The same
/// as InterfaceSounds in Nu9veSound. The app owns the settings (it stores <see cref="SoundSettings.ToJson"/> in its
/// Appearance record), keeps <see cref="Context"/> current (in front, the system's sounds, <c>quiet</c> of
/// nu9ve-recording-v1, its own playback, Narrator) and sets <see cref="Theme"/> from its skin with
/// <see cref="SoundVoices.ForSkin(string, bool)"/>. The components only report signals (§0).
/// </summary>
public sealed class InterfaceSounds
{
    /// <summary>What a click plays first: made ready when the theme changes (§5).</summary>
    public static readonly SoundGesture[] Ready =
    {
        SoundGesture.Hover, SoundGesture.Select, SoundGesture.Tab, SoundGesture.Nav, SoundGesture.ToggleOn,
        SoundGesture.ToggleOff, SoundGesture.PopupOpen, SoundGesture.PopupClose,
    };

    readonly ISoundSink output;
    readonly Func<DateTimeOffset> clock;
    SoundTheme? theme;

    public SoundSettings Settings { get; set; }
    public SoundContext Context { get; set; }

    /// <summary>Null: the skin has no voice, and nothing sounds.</summary>
    public SoundTheme? Theme
    {
        get => theme;
        set
        {
            var old = theme;
            theme = value;
            if (value is { } now && now != old) output.Prepare(now, Ready);
        }
    }

    /// <summary>Whether the person has seen the first-sound line (§7); the app stores it.</summary>
    public bool NoticeShown { get; set; }

    /// <summary>
    /// Raised once, at the first sound, while <see cref="NoticeShown"/> is false: the app shows «Los sonidos de la
    /// interfaz están encendidos · Silenciar · Ajustes» and stores that it did.
    /// </summary>
    public event EventHandler? FirstSound;

    public InterfaceSounds(ISoundSink output, SoundTheme? theme, SoundSettings? settings = null, SoundContext? context = null,
        bool noticeShown = false, Func<DateTimeOffset>? clock = null)
    {
        this.output = output;
        this.clock = clock ?? (() => DateTimeOffset.Now);
        Settings = settings ?? SoundSettings.Default;
        Context = context ?? SoundContext.Calm;
        NoticeShown = noticeShown;
        this.theme = theme;
        if (theme is { } first) output.Prepare(first, Ready);
    }

    /// <summary>
    /// Plays what <paramref name="signal"/> sounds like, if the settings and the moment allow it.
    /// <paramref name="placement"/>: where it happened, −1 the far left of the window and 1 the far right;
    /// <paramref name="intensity"/>: 0…1 for a gesture with a real force.
    /// </summary>
    public SoundDecision Play(SoundCue signal, double placement = 0, double? intensity = null)
    {
        if (theme is not { } voice) return SoundDecision.Quiet(SoundQuietReason.NoVoice);
        var decision = SoundDecision.Of(signal, Settings, Context);
        if (decision.Gain is not { } gain) return decision;
        if (!NoticeShown)
        {
            NoticeShown = true;
            FirstSound?.Invoke(this, EventArgs.Empty);
        }
        output.Play(signal.Gesture, voice,
            new SoundExpression(signal.Direction, signal.DurationMs, placement, intensity, gain), clock());
        return decision;
    }

    /// <summary>The same for a signal by its kind.</summary>
    public SoundDecision Play(SoundCueKind kind, int direction = 0) => Play(new SoundCue(kind, direction));

    /// <summary>Whether a system notice may carry its theme sound now, and at what gain.</summary>
    public SoundDecision NotificationSound() => SoundDecision.OfNotification(Settings, Context);
}
