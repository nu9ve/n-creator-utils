using System.Text.Json;
using System.Text.Json.Nodes;
using Nu9ve.WinUI;
using Nuun.Core.Shell;

namespace Nuun.Settings;

/// <summary>
/// The window's own preferences (windows-app-v1 §9–§10), next to theme.json under <see cref="Storage.Root"/>: the last
/// Ajustes section, the development switch, the ingest options and the frame of each window mode. Never media data:
/// that belongs to the engine's catalog.
/// </summary>
public static class AppPreferences
{
    const string FileName = "window.json";
    static readonly JsonSerializerOptions Indented = new() { WriteIndented = true };
    static JsonObject? data;

    static JsonObject Data => data ??= Load();

    static JsonObject Load()
    {
        try { return JsonNode.Parse(Storage.Read(FileName) ?? "{}") as JsonObject ?? new JsonObject(); }
        catch (JsonException) { return new JsonObject(); }
    }

    static void Save() => Storage.Write(FileName, Data.ToJsonString(Indented));

    static string Text(string key, string fallback) => Data[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : fallback;
    static bool Flag(string key, bool fallback) => Data[key] is JsonValue v && v.TryGetValue<bool>(out var b) ? b : fallback;
    static void Set(string key, JsonNode? value) { Data[key] = value; Save(); }

    /// <summary>Ajustes opens where it was left (windows-app-v1 §7). Profiles the first time, as on Mac.</summary>
    public static string SettingsSection { get => Text("settingsSection", "profiles"); set => Set("settingsSection", value); }

    /// <summary>Ajustes → Idioma: "es", "en", or empty for the system's language (Mac `AppleLanguages`). Read at launch.</summary>
    public static string Language { get => Text("language", ""); set => Set("language", value); }

    /// <summary>Biblioteca's last subtab.</summary>
    public static string LibrarySection { get => Text("librarySection", "projects"); set => Set("librarySection", value); }

    /// <summary>
    /// Diagnóstico → «Mostrar lo que falta (desarrollo)». On by default, as on Mac (`DevelopmentStatus`): what is not built
    /// or not tried with real hardware shows apart; off, nüün looks as anyone would use it.
    /// </summary>
    public static bool ShowDevelopment { get => Flag("showDevelopment", true); set => Set("showDevelopment", value); }

    /// <summary>Ingreso → read the card's contents when Ingreso opens (Mac `autoInspect`).</summary>
    public static bool AutoInspect { get => Flag("autoInspect", true); set => Set("autoInspect", value); }

    /// <summary>Ingreso → offer the compact importer when a card is connected (Mac `showQuickImporter`).</summary>
    public static bool ShowQuickImporter { get => Flag("showQuickImporter", true); set => Set("showQuickImporter", value); }

    /// <summary>
    /// windows-app-v1 §8: closing the window with nothing running keeps nüün in the notification area instead of
    /// quitting. With a copy or an action running the window always hides, so the X never stops a job in silence.
    /// </summary>
    public static bool KeepInTray { get => Flag("keepInTray", true); set => Set("keepInTray", value); }

    // ----- Flujos → Finales: the Clipper retirement at closeout (Mac `retireClipperWithCloseout` and siblings). -----

    public static bool RetireClipperWithCloseout { get => Flag("retireClipperWithCloseout", false); set => Set("retireClipperWithCloseout", value); }
    public static bool RetireClipperAfterPublication { get => Flag("retireClipperAfterPublication", false); set => Set("retireClipperAfterPublication", value); }
    public static bool TrashEditorWithCloseout { get => Flag("trashEditorWithCloseout", false); set => Set("trashEditorWithCloseout", value); }

    // ----- Sound (nu9ve-sound-v1 §7). On and off is `interfaceSounds` in the theme record; these are the levels. -----

    /// <summary>«Volumen general», 0…1; 60 % by default (§7).</summary>
    public static double SoundVolume { get => Number("sound.volume", 0.6); set => Set("sound.volume", Math.Clamp(value, 0, 1)); }

    /// <summary>The mix (§7): `interface`, `alerts` (Resultados) and `notifications` (Avisos), 0…1, 100 % by default.</summary>
    public static double SoundLevel(string channel) => Number("sound.mix." + channel, 1);

    public static void SetSoundLevel(string channel, double value) => Set("sound.mix." + channel, Math.Clamp(value, 0, 1));

    /// <summary>«Mientras se graba»: `keep_playing` (default), `quiet_interface` or `quiet_all` (§6).</summary>
    public static string SoundWhileRecording
    {
        get
        {
            var value = Text("sound.whileRecording", "keep_playing");
            return value is "quiet_interface" or "quiet_all" ? value : "keep_playing";
        }
        set => Set("sound.whileRecording", value);
    }

    /// <summary>
    /// «Callar al reproducir» (§6, `quiet_while_playing`): while a voice note plays in the Bandeja, the interface and the
    /// results are quiet. Off by default, as on Mac.
    /// </summary>
    public static bool QuietWhilePlaying { get => Flag("sound.quietWhilePlaying", false); set => Set("sound.quietWhilePlaying", value); }

    static double Number(string key, double fallback) =>
        Data[key] is JsonValue v && v.TryGetValue<double>(out var d) && double.IsFinite(d) ? Math.Clamp(d, 0, 1) : fallback;

    /// <summary>The last frame of a mode, in physical pixels; null when there is none yet.</summary>
    public static (int X, int Y, int Width, int Height)? Frame(WindowMode mode)
    {
        if (Data[$"frame.{Id(mode)}"] is not JsonArray { Count: 4 } values) return null;
        var numbers = new int[4];
        for (var i = 0; i < 4; i++)
        {
            if (values[i] is not JsonValue v || !v.TryGetValue<int>(out numbers[i])) return null;
        }
        return numbers[2] > 0 && numbers[3] > 0 ? (numbers[0], numbers[1], numbers[2], numbers[3]) : null;
    }

    public static void SetFrame(WindowMode mode, (int X, int Y, int Width, int Height) frame) =>
        Set($"frame.{Id(mode)}", new JsonArray(frame.X, frame.Y, frame.Width, frame.Height));

    /// <summary>Forgets a mode's frame (Mac «Restablecer posición de la ventana compacta»).</summary>
    public static void ForgetFrame(WindowMode mode) { Data.Remove($"frame.{Id(mode)}"); Save(); }

    static string Id(WindowMode mode) => mode switch
    {
        WindowMode.Compact => "compact", WindowMode.Selection => "selection", WindowMode.Processing => "processing", _ => "full",
    };
}
