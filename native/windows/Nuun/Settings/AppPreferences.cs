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
