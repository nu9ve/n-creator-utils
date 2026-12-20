using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Nu9ve.Json;
using Nu9ve.Theme;

namespace Nu9ve.Sound;

// nu9ve-sound-v1 §2, §3, §6 and §7: what a component signal plays, which theme a skin sounds in, the settings and when
// the app stays quiet. The same as SoundRules in swift/Sources/Nu9veSound; the reference is scripts/sound-examples.py and
// data/sound-examples-v1.json holds its answers. What plays the sound on Windows is Nu9ve.WinUI.Sound.

/// <summary>The gestures of the recipe (§1): what sounds.</summary>
public enum SoundGesture
{
    Hover, Focus, Select, Tab, Nav, ToggleOn, ToggleOff, Expand, Collapse,
    PopupOpen, PopupClose, Drop, Send, Open, Close, Enter, Back, Undo,
    Warning, Success, Error, Discovery, Shift, Portal, Achievement, Startup,
}

/// <summary>The voices of the recipe (§1), one per theme.</summary>
public enum SoundTheme { Light, Dark, Matrix, Cyber, Sangre, Win99, Pixel, Bitcoin, Y2k, Nora94 }

/// <summary>What a component reports (§2), in the reference's order.</summary>
public enum SoundCueKind
{
    Hover, Press, Select, Step, Tab, ToggleOn, ToggleOff, Focus, Expand, Collapse, PopupOpen, PopupClose,
    Link, Brand, SpaceEntered, WorldEntered,
    WindowOpen, WindowZoom, WindowRestore, WindowMinimize, WindowClose, FullScreenEnter, FullScreenExit,
    FormSend, FormSignedIn, FormFailed, FormBlocked,
    Undo, Drop, JobSucceeded, JobFailed, Attention, Arrived, Milestone, Startup,
}

/// <summary>What the app does with its sounds while this machine records (nu9ve-recording-v1 <c>quiet</c>).</summary>
public enum SoundRecordingPolicy
{
    /// <summary>Everything keeps sounding. The default: quieting is the person's choice.</summary>
    KeepPlaying,
    /// <summary>The interface is quiet; results of the app's work and notices still sound.</summary>
    QuietInterface,
    /// <summary>Nothing sounds, notices included.</summary>
    QuietAll,
}

/// <summary>Why a sound does not play.</summary>
public enum SoundQuietReason { Off, Recording, System, Playback, Background, Muted, ScreenReader, NoVoice }

/// <summary>The contract's words for the enums: <c>toggleOn</c>, <c>win99</c>, <c>keep_playing</c>, <c>screen_reader</c>.</summary>
public static class SoundCodes
{
    static string Camel(string name) => char.ToLowerInvariant(name[0]) + name[1..];
    static string Snake(string name)
    {
        var text = new StringBuilder();
        foreach (var c in name)
        {
            if (char.IsUpper(c) && text.Length > 0) text.Append('_');
            text.Append(char.ToLowerInvariant(c));
        }
        return text.ToString();
    }

    public static string Code(this SoundGesture gesture) => Camel(gesture.ToString());
    public static string Code(this SoundTheme theme) => theme.ToString().ToLowerInvariant();
    public static string Code(this SoundCueKind kind) => Camel(kind.ToString());
    public static string Code(this SoundRecordingPolicy policy) => Snake(policy.ToString());
    public static string Code(this SoundQuietReason reason) => Snake(reason.ToString());

    public static T? Parse<T>(string code, Func<T, string> codeOf) where T : struct, Enum =>
        Enum.GetValues<T>().Select(value => (T?)value).FirstOrDefault(value => codeOf(value!.Value) == code);

    public static SoundGesture? Gesture(string code) => Parse<SoundGesture>(code, Code);
    public static SoundTheme? Theme(string code) => Parse<SoundTheme>(code, Code);
    public static SoundCueKind? Cue(string code) => Parse<SoundCueKind>(code, Code);
    public static SoundRecordingPolicy? Policy(string code) => Parse<SoundRecordingPolicy>(code, Code);
    public static SoundQuietReason? Reason(string code) => Parse<SoundQuietReason>(code, Code);
}

/// <summary>
/// A mix channel (§7): every sound belongs to one, and the settings give each its own volume under the master. The
/// suite's three are <c>interface</c>, <c>alerts</c> and <c>notifications</c>; an app adds its own (<c>music</c>).
/// </summary>
public readonly record struct SoundCategory
{
    public string Name { get; }
    SoundCategory(string name) => Name = name;

    /// <summary>Clicks, tabs, toggles, panels: what answers the hand.</summary>
    public static readonly SoundCategory Interface = new("interface");
    /// <summary>The results of the app's own work: a long job that ends, something that needs attention, a milestone.</summary>
    public static readonly SoundCategory Alerts = new("alerts");
    /// <summary>The theme sound of a system notice (nu9ve-notifications-v1 §7).</summary>
    public static readonly SoundCategory Notifications = new("notifications");

    /// <summary>Lowercase letters, digits and <c>_</c>, starting with a letter, up to 32: the keys of <c>mix</c>. Null otherwise.</summary>
    public static SoundCategory? From(string name)
    {
        if (name.Length is 0 or > 32 || name[0] is < 'a' or > 'z') return null;
        foreach (var c in name)
            if (!(c is >= 'a' and <= 'z' or >= '0' and <= '9' or '_')) return null;
        return new SoundCategory(name);
    }

    public override string ToString() => Name;
}

/// <summary>
/// What a component reports (§2): the app decides what it sounds like. <see cref="Direction"/> follows the movement of a
/// step or a tab; <see cref="DurationMs"/> lets a panel sound as long as its animation.
/// </summary>
public readonly record struct SoundCue(SoundCueKind Kind, int Direction = 0, double? DurationMs = null)
{
    /// <summary>The gesture it plays.</summary>
    public SoundGesture Gesture => Table(Kind).Gesture;
    /// <summary>Its mix channel.</summary>
    public SoundCategory Category => Table(Kind).Category;
    /// <summary>Its level over the gesture's (a <c>select</c> is a lighter press).</summary>
    public double Level => Table(Kind).Level;
    /// <summary>What still sounds with the app in the background (§6): the end of a long job.</summary>
    public bool SoundsInBackground => Kind is SoundCueKind.JobSucceeded or SoundCueKind.JobFailed;

    static (SoundGesture Gesture, SoundCategory Category, double Level) Table(SoundCueKind kind) => kind switch
    {
        SoundCueKind.Hover => (SoundGesture.Hover, SoundCategory.Interface, 1),
        SoundCueKind.Press => (SoundGesture.Select, SoundCategory.Interface, 1),
        SoundCueKind.Select => (SoundGesture.Select, SoundCategory.Interface, 0.7),
        SoundCueKind.Step => (SoundGesture.Nav, SoundCategory.Interface, 1),
        SoundCueKind.Tab => (SoundGesture.Tab, SoundCategory.Interface, 1),
        SoundCueKind.ToggleOn => (SoundGesture.ToggleOn, SoundCategory.Interface, 1),
        SoundCueKind.ToggleOff => (SoundGesture.ToggleOff, SoundCategory.Interface, 1),
        SoundCueKind.Focus => (SoundGesture.Focus, SoundCategory.Interface, 1),
        SoundCueKind.Expand => (SoundGesture.Expand, SoundCategory.Interface, 1),
        SoundCueKind.Collapse => (SoundGesture.Collapse, SoundCategory.Interface, 1),
        SoundCueKind.PopupOpen => (SoundGesture.PopupOpen, SoundCategory.Interface, 1),
        SoundCueKind.PopupClose => (SoundGesture.PopupClose, SoundCategory.Interface, 1),
        SoundCueKind.Link => (SoundGesture.Enter, SoundCategory.Interface, 1),
        SoundCueKind.Brand => (SoundGesture.Discovery, SoundCategory.Interface, 1),
        SoundCueKind.SpaceEntered => (SoundGesture.Shift, SoundCategory.Interface, 1),
        SoundCueKind.WorldEntered => (SoundGesture.Portal, SoundCategory.Interface, 1),
        SoundCueKind.WindowOpen => (SoundGesture.Open, SoundCategory.Interface, 1),
        SoundCueKind.WindowZoom => (SoundGesture.Expand, SoundCategory.Interface, 1),
        SoundCueKind.WindowRestore => (SoundGesture.Collapse, SoundCategory.Interface, 1),
        SoundCueKind.WindowMinimize => (SoundGesture.Collapse, SoundCategory.Interface, 1),
        SoundCueKind.WindowClose => (SoundGesture.Close, SoundCategory.Interface, 1),
        SoundCueKind.FullScreenEnter => (SoundGesture.Enter, SoundCategory.Interface, 1),
        SoundCueKind.FullScreenExit => (SoundGesture.Back, SoundCategory.Interface, 1),
        SoundCueKind.FormSend => (SoundGesture.Send, SoundCategory.Interface, 1),
        SoundCueKind.FormSignedIn => (SoundGesture.Discovery, SoundCategory.Interface, 1),
        SoundCueKind.FormFailed => (SoundGesture.Error, SoundCategory.Interface, 1),
        SoundCueKind.FormBlocked => (SoundGesture.Warning, SoundCategory.Interface, 1),
        SoundCueKind.Undo => (SoundGesture.Undo, SoundCategory.Interface, 1),
        SoundCueKind.Drop => (SoundGesture.Drop, SoundCategory.Interface, 1),
        SoundCueKind.JobSucceeded => (SoundGesture.Success, SoundCategory.Alerts, 1),
        SoundCueKind.JobFailed => (SoundGesture.Error, SoundCategory.Alerts, 1),
        SoundCueKind.Attention => (SoundGesture.Warning, SoundCategory.Alerts, 1),
        SoundCueKind.Arrived => (SoundGesture.Discovery, SoundCategory.Alerts, 1),
        SoundCueKind.Milestone => (SoundGesture.Achievement, SoundCategory.Alerts, 1),
        _ => (SoundGesture.Startup, SoundCategory.Alerts, 1),
    };
}

/// <summary>§3: the voice of each skin.</summary>
public static class SoundVoices
{
    /// <summary>
    /// The theme a skin of the catalog sounds in (its id, as <see cref="ThemeSkinInfo.Id"/> writes it), in light or dark.
    /// Null: the skin has no voice yet, and the app stays quiet with it.
    /// </summary>
    public static SoundTheme? ForSkin(string skin, bool dark) => skin switch
    {
        "glass" => dark ? SoundTheme.Dark : SoundTheme.Light,
        "classicMac" or "pixel" => SoundTheme.Pixel,
        "win9x" => SoundTheme.Win99,
        "terminal" => SoundTheme.Matrix,
        "gothic" => SoundTheme.Sangre,
        "y2k" or "chrome" => SoundTheme.Y2k,
        _ => null,
    };

    /// <summary>The same for a skin of <see cref="ThemeSkin"/>.</summary>
    public static SoundTheme? ForSkin(ThemeSkin skin, bool dark) => ForSkin(skin.Id(), dark);
}

/// <summary>
/// The <c>sound</c> object of the Appearance record (§7), read field by field: what is missing or wrong takes its default,
/// volumes are clamped to 0…1, and a mix key that is not a category name is left out. Equal when every field is.
/// </summary>
public sealed record SoundSettings
{
    public bool Enabled { get; init; } = true;
    /// <summary>The master volume.</summary>
    public double Volume { get; init; } = 0.6;
    public bool Haptics { get; init; } = true;
    /// <summary>Each channel's volume under the master; a channel not listed plays at 1. Read-only: change it with <see cref="WithMix"/>.</summary>
    public IReadOnlyDictionary<string, double> Mix { get; init; } = DefaultMix();
    public SoundRecordingPolicy WhileRecording { get; init; } = SoundRecordingPolicy.KeepPlaying;
    /// <summary>The interface and results are quiet while the app plays or records audio of its own. Off by default.</summary>
    public bool QuietWhilePlaying { get; init; }

    public static readonly SoundSettings Default = new();

    static Dictionary<string, double> DefaultMix() => new(StringComparer.Ordinal)
    {
        [SoundCategory.Interface.Name] = 1, [SoundCategory.Alerts.Name] = 1, [SoundCategory.Notifications.Name] = 1,
    };

    /// <summary>A channel's volume, 1 when the settings do not list it.</summary>
    public double LevelOf(SoundCategory category) => Mix.TryGetValue(category.Name, out var level) ? level : 1;

    /// <summary>The same settings with one channel at <paramref name="level"/> (clamped to 0…1).</summary>
    public SoundSettings WithMix(SoundCategory category, double level)
    {
        var mix = new Dictionary<string, double>(Mix, StringComparer.Ordinal) { [category.Name] = Math.Clamp(level, 0, 1) };
        return this with { Mix = mix };
    }

    /// <summary>From the text of the <c>sound</c> object; anything unreadable gives the defaults.</summary>
    public static SoundSettings Read(string text) => Read(Encoding.UTF8.GetBytes(text));

    /// <summary>From the UTF-8 bytes of the <c>sound</c> object; anything unreadable gives the defaults.</summary>
    public static SoundSettings Read(ReadOnlyMemory<byte> utf8)
    {
        try
        {
            return JsonNode.Parse(utf8.Span) is JsonObject doc ? Read(doc) : Default;
        }
        catch (JsonException)
        {
            return Default;
        }
        catch (InvalidOperationException)
        {
            // A string with a lone surrogate cannot be read as text.
            return Default;
        }
    }

    /// <summary>From the <c>sound</c> object already parsed (the Appearance record's).</summary>
    public static SoundSettings Read(JsonObject doc)
    {
        var settings = Default;
        if (Bool(doc["enabled"]) is { } enabled) settings = settings with { Enabled = enabled };
        if (Unit(doc["volume"]) is { } volume) settings = settings with { Volume = volume };
        if (Bool(doc["haptics"]) is { } haptics) settings = settings with { Haptics = haptics };
        if (doc["mix"] is JsonObject channels)
        {
            var mix = DefaultMix();
            foreach (var (name, value) in channels)
                if (SoundCategory.From(name) is not null && Unit(value) is { } level) mix[name] = level;
            settings = settings with { Mix = mix };
        }
        if (CanonicalJson.StringValue(doc["while_recording"]) is { } policyText && SoundCodes.Policy(policyText) is { } policy)
            settings = settings with { WhileRecording = policy };
        if (Bool(doc["quiet_while_playing"]) is { } quiet) settings = settings with { QuietWhilePlaying = quiet };
        return settings;
    }

    /// <summary>The object, as the app stores it in its Appearance record.</summary>
    public JsonObject ToJson()
    {
        var mix = new JsonObject();
        foreach (var (name, level) in Mix.OrderBy(pair => pair.Key, StringComparer.Ordinal)) mix[name] = level;
        return new JsonObject
        {
            ["enabled"] = Enabled, ["volume"] = Volume, ["haptics"] = Haptics, ["mix"] = mix,
            ["while_recording"] = WhileRecording.Code(), ["quiet_while_playing"] = QuietWhilePlaying,
        };
    }

    /// <summary>Canonical JSON (nu9ve-json-v1, sorted keys).</summary>
    public string ToCanonicalString() => CanonicalJson.Write(ToJson());

    public bool Equals(SoundSettings? other) =>
        other is not null && Enabled == other.Enabled && Volume.Equals(other.Volume) && Haptics == other.Haptics
        && WhileRecording == other.WhileRecording && QuietWhilePlaying == other.QuietWhilePlaying
        && Mix.Count == other.Mix.Count && Mix.All(pair => other.Mix.TryGetValue(pair.Key, out var level) && level.Equals(pair.Value));

    public override int GetHashCode() => HashCode.Combine(Enabled, Volume, Haptics, WhileRecording, QuietWhilePlaying, Mix.Count);

    static bool? Bool(JsonNode? node) =>
        node is JsonValue value && value.GetValueKind() is JsonValueKind.True or JsonValueKind.False ? value.GetValueKind() == JsonValueKind.True : null;

    static double? Unit(JsonNode? node) =>
        CanonicalJson.TryGetNumber(node, out var number) && double.IsFinite(number) ? Math.Clamp(number, 0, 1) : null;
}

/// <summary>What the app knows of its moment (§6). The app keeps it current.</summary>
/// <param name="Active">The app is in front.</param>
/// <param name="SystemEffects">The system's interface sounds are on (Windows: a sound scheme other than «Sin sonidos»).</param>
/// <param name="Recording">nu9ve-recording-v1 <c>quiet</c>: someone on this machine records or counts down to it.</param>
/// <param name="Playback">The app plays or records audio of its own, or shows video full screen. It quiets only with <see cref="SoundSettings.QuietWhilePlaying"/>.</param>
/// <param name="ScreenReader">Narrator or another screen reader is on: they have their own sounds, so no hover.</param>
public readonly record struct SoundContext(bool Active, bool SystemEffects, bool Recording, bool Playback, bool ScreenReader)
{
    public static readonly SoundContext Calm = new(true, true, false, false, false);
}

/// <summary>The gain a sound plays at (volume × channel × level), or why it is quiet.</summary>
public readonly record struct SoundDecision(double? Gain, SoundQuietReason? Reason)
{
    public bool Plays => Gain is not null;

    public static SoundDecision Play(double gain) => new(gain, null);
    public static SoundDecision Quiet(SoundQuietReason reason) => new(null, reason);

    /// <summary>§6 and §7 for a component signal.</summary>
    public static SoundDecision Of(SoundCue signal, SoundSettings settings, SoundContext context) => Decide(signal, settings, context);

    /// <summary>§6 and §7 for the theme sound of a system notice: it asks only the settings and the recording.</summary>
    public static SoundDecision OfNotification(SoundSettings settings, SoundContext context) => Decide(null, settings, context);

    static SoundDecision Decide(SoundCue? signal, SoundSettings settings, SoundContext context)
    {
        if (!settings.Enabled) return Quiet(SoundQuietReason.Off);
        var category = signal?.Category ?? SoundCategory.Notifications;
        var policy = settings.WhileRecording;
        if (context.Recording && (policy == SoundRecordingPolicy.QuietAll || (policy == SoundRecordingPolicy.QuietInterface && category == SoundCategory.Interface)))
            return Quiet(SoundQuietReason.Recording);
        if (signal is { } cue)
        {
            if (!context.SystemEffects) return Quiet(SoundQuietReason.System);
            if (context.Playback && settings.QuietWhilePlaying) return Quiet(SoundQuietReason.Playback);
            if (!(context.Active || cue.SoundsInBackground)) return Quiet(SoundQuietReason.Background);
            if (context.ScreenReader && cue.Gesture == SoundGesture.Hover) return Quiet(SoundQuietReason.ScreenReader);
        }
        var gain = settings.Volume * settings.LevelOf(category) * (signal?.Level ?? 1);
        return gain > 0 ? Play(gain) : Quiet(SoundQuietReason.Muted);
    }
}
