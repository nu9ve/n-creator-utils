using System.Text.Json.Nodes;
using Nuun.Core.Localization;

namespace Nuun.Core.Library;

/// <summary>
/// One element of the Bandeja (nu9ve-items-v1) as the engine's `items_inbox` joins them: every app's folder with
/// the annotations applied. A port of NuunCore/Tray.swift; values only.
/// </summary>
public sealed record TrayItem
{
    /// <summary>`(app, id)` is the key (§5): two apps may share an id.</summary>
    public string Id => $"{App}/{ItemId}";
    public string App { get; init; } = "";
    public string ItemId { get; init; } = "";
    public string Kind { get; init; } = "";
    /// <summary>nüün wrote it: only these can be edited or deleted here; anyone's can be annotated.</summary>
    public bool Own { get; init; }
    public string Title { get; init; } = "";
    public string Text { get; init; } = "";
    public IReadOnlyList<string> Tags { get; init; } = [];
    public bool Done { get; init; }
    public bool Pinned { get; init; }
    public string Project { get; init; } = "";
    public string ProfileId { get; init; } = "";
    public string CreatedAt { get; init; } = "";
    public string UpdatedAt { get; init; } = "";
    public string Trigger { get; init; } = "";
    public string Command { get; init; } = "";
    /// <summary>A `link`'s own URL; <see cref="Urls"/> adds those of `links` and of the text.</summary>
    public string Url { get; init; } = "";
    public IReadOnlyList<string> Urls { get; init; } = [];
    public bool Favorite { get; init; }
    public string BrowserProfile { get; init; } = "";
    /// <summary>A note said to the microphone, with its audio file and how it was transcribed.</summary>
    public bool Voice { get; init; }
    public double Duration { get; init; }
    public string AudioPath { get; init; } = "";
    public string TranscriptModel { get; init; } = "";
    public bool? TranscriptFinal { get; init; }
    public IReadOnlyList<string> AnnotatedBy { get; init; } = [];
    public bool Remote { get; init; }
    public string RemoteName { get; init; } = "";
    /// <summary>When the phone captured it (`body.captured_at`); <see cref="CreatedAt"/> is when it arrived.</summary>
    public string CapturedAt { get; init; } = "";

    /// <summary>A phone wrote it (the `source:mobile` tag, Navi's convention).</summary>
    public bool Mobile => Tags.Contains(Tray.MobileTag);
    public string ShownAt => CapturedAt.Length == 0 ? CreatedAt : CapturedAt;

    public static TrayItem From(JsonNode? value) => new()
    {
        App = J.S(value, "app"),
        ItemId = J.S(value, "id"),
        Kind = J.S(value, "kind"),
        Own = J.B(value, "own"),
        Title = J.S(value, "title"),
        Text = J.S(value, "text"),
        Tags = J.Strings(value, "tags"),
        Done = J.B(value, "done"),
        Pinned = J.B(value, "pinned"),
        Project = J.S(value, "project"),
        ProfileId = J.S(value, "profile_id"),
        CreatedAt = J.S(value, "created_at"),
        UpdatedAt = J.S(value, "updated_at"),
        Trigger = J.S(value, "source", "trigger"),
        Command = J.S(value, "source", "command"),
        Url = J.S(value, "url"),
        Urls = J.Strings(value, "urls"),
        Favorite = J.B(value, "favorite"),
        BrowserProfile = J.S(value, "browser_profile"),
        Voice = J.B(value, "voice"),
        Duration = J.D(value, "duration_s"),
        AudioPath = J.S(value, "audio", "path"),
        TranscriptModel = J.S(value, "transcript", "model"),
        TranscriptFinal = J.OptionalBool(value, "transcript", "final"),
        AnnotatedBy = J.Arr(value, "annotated_by").Select(entry => J.S(entry, "app")).ToList(),
        CapturedAt = J.S(value, "body", "captured_at"),
        Remote = J.S(value, "remote", "device_id").Length > 0,
        RemoteName = J.S(value, "remote", "name"),
    };

    /// <summary>What a row shows: its title, else the first line of its text, else its URL.</summary>
    public string Label
    {
        get
        {
            if (Title.Length > 0) return Title;
            var line = Text.Split('\n', '\r').Select(part => part.Trim()).FirstOrDefault(part => part.Length > 0) ?? "";
            if (line.Length > 0) return line.Length > 120 ? line[..119] + "…" : line;
            return Url.Length > 0 ? Url : Urls.FirstOrDefault() ?? ItemId;
        }
    }

    /// <summary>A voice note whose words have not arrived (or never will): it shows by its audio.</summary>
    public bool UntranscribedVoice =>
        Voice && Title.Length == 0 && string.IsNullOrWhiteSpace(Text) && Url.Length == 0 && Urls.Count == 0;

    /// <summary>The URL «Abrir» opens: the link's own, else the first one found.</summary>
    public string? OpenTarget => Url.Length > 0 ? Url : Urls.FirstOrDefault();
}

/// <summary>A URL inside a note or an idea, with the element it comes from.</summary>
public sealed record TrayNoteLink(string Url, string Saved, string FromApp, string FromId, string FromKind, string FromTitle,
    string Excerpt, string CreatedAt, string Trigger)
{
    public static TrayNoteLink From(JsonNode? value) => new(
        J.S(value, "url"), J.S(value, "saved"), J.S(value, "from", "app"), J.S(value, "from", "id"), J.S(value, "from", "kind"),
        J.S(value, "from", "title"), J.S(value, "from", "excerpt"), J.S(value, "from", "created_at"), J.S(value, "from", "source", "trigger"));
}

/// <summary>One answer of `items_inbox`.</summary>
public sealed record TrayPageData(IReadOnlyList<TrayItem> Items, IReadOnlyList<TrayNoteLink> NoteLinks,
    IReadOnlyDictionary<string, int> Kinds, IReadOnlyList<string> Profiles, IReadOnlyList<string> Projects,
    IReadOnlyList<string> Apps, string Migration)
{
    public static readonly TrayPageData Empty = new([], [], new Dictionary<string, int>(), [], [], [], "");

    public static TrayPageData From(JsonNode? value) => new(
        J.Arr(value, "items").Select(TrayItem.From).ToList(),
        J.Arr(value, "note_links").Select(TrayNoteLink.From).ToList(),
        J.Obj(value, "facets", "kinds").ToDictionary(pair => pair.Key, pair => J.I(pair.Value)),
        J.Strings(value, "facets", "profiles"),
        J.Strings(value, "facets", "projects"),
        J.Strings(value, "facets", "apps"),
        J.S(value, "migration", "state"));
}

/// <summary>What the Bandeja asks for. Null is «any»; an empty profile or project is «without one».</summary>
public sealed record TrayFilter(string? Kind = null, string? Profile = null, string? Project = null, string Query = "", bool ShowDone = true)
{
    /// <summary>The parameters of `items_inbox`.</summary>
    public JsonObject Parameters()
    {
        var parameters = new JsonObject();
        if (!string.IsNullOrEmpty(Kind)) parameters["kind"] = Kind;
        if (Profile is not null) parameters["profile"] = Profile;
        if (Project is not null) parameters["project"] = Project;
        if (Query.Trim() is { Length: > 0 } query) parameters["q"] = query;
        if (!ShowDone) parameters["done"] = false;
        return parameters;
    }

    public string ProfileLabel => Profile switch { null => Loc.T("Perfil"), "" => Loc.T("Sin perfil"), { } p => p };
    public string ProjectLabel => Project switch { null => Loc.T("Proyecto"), "" => Loc.T("Sin proyecto"), { } p => p };
}

/// <summary>What the quick entry of Notas rápidas saves.</summary>
public abstract record QuickEntry
{
    /// <summary>Several web URLs and nothing else (a pasted list): one link each.</summary>
    public sealed record Links(IReadOnlyList<string> Urls) : QuickEntry;
    /// <summary>Any other text: one `items_save`, where the engine keeps a lone URL as a link and the rest as a note.</summary>
    public sealed record Text(string Value) : QuickEntry;
}

public static class Tray
{
    /// <summary>The kinds the Bandeja filters by, in the picker's order.</summary>
    public static readonly string[] Kinds = ["note", "link", "idea", "sound"];
    public const string MobileTag = "source:mobile";

    /// <summary>Segoe Fluent Icons glyph for a kind (the Mac's SF Symbols in Tray.symbol).</summary>
    public static string Glyph(string kind, bool voice = false, bool favorite = false) => kind switch
    {
        "note" => voice ? "\uE720" : "\uE70B",
        "link" => favorite ? "\uE735" : "\uE71B",
        "idea" => "\uEA80",
        "sound" => "\uE767",
        _ => "\uE7C3",
    };

    public static string AppName(string app) => app switch
    {
        "nuun" => "nüün",
        "stalker" => "Stalker",
        "soundbender" => "SoundBender",
        "clipper" => "Clipper",
        "atlas" => "Atlas",
        "kyu" => "Kyū",
        "fractos" => "Fractos",
        "navi" => "Navi",
        _ => app,
    };

    public static string KindName(string kind) => kind switch
    {
        "note" => Loc.T("Nota"),
        "link" => Loc.T("Enlace"),
        "idea" => Loc.T("Idea"),
        "sound" => Loc.T("Sonido"),
        _ => kind,
    };

    public static string KindsName(string kind) => kind switch
    {
        "note" => Loc.T("Notas"),
        "link" => Loc.T("Enlaces"),
        "idea" => Loc.T("Ideas"),
        "sound" => Loc.T("Sonidos"),
        _ => kind,
    };

    public static string TriggerName(string trigger) => trigger switch
    {
        "ui" => Loc.T("ventana"),
        "hotkey" => Loc.T("atajo"),
        "midi" => "MIDI",
        "menu" => Loc.T("menú"),
        "mcp" => Loc.T("agente"),
        "voice" => Loc.T("voz"),
        "automation" => Loc.T("automatización"),
        "import" => Loc.T("importado"),
        _ => trigger,
    };

    /// <summary>«Stalker · MIDI · 13 dic 2026, 18:02»: the app, the trigger and the time, as far as they are known.</summary>
    public static string Origin(string app, string trigger, string at) =>
        string.Join(" · ", new[] { AppName(app), trigger.Length == 0 ? "" : TriggerName(trigger), at.Length == 0 ? "" : Timestamps.Label(at) }
            .Where(part => part.Length > 0));

    /// <summary>What a row calls an element: its label, or «Nota de voz sin texto» while its words have not come.</summary>
    public static string Label(TrayItem item) => item.UntranscribedVoice ? Loc.T("Nota de voz sin texto") : item.Label;

    /// <summary>«Navi» for a phone's note; «nüün · PC» for another device's that came through the account.</summary>
    public static string Source(TrayItem item)
    {
        if (item.Mobile) return AppName(item.App);
        if (item.Remote) return $"{AppName(item.App)} · {(item.RemoteName.Length == 0 ? Loc.T("otro dispositivo") : item.RemoteName)}";
        return AppName(item.App);
    }

    /// <summary>A row's origin; another device's leaves out its trigger, which was that device's.</summary>
    public static string Origin(TrayItem item) => item.Mobile || item.Remote
        ? string.Join(" · ", new[] { Source(item), item.ShownAt.Length == 0 ? "" : Timestamps.Label(item.ShownAt) }.Where(p => p.Length > 0))
        : Origin(item.App, item.Trigger, item.CreatedAt);

    /// <summary>
    /// The `set` of an annotation for tags typed by the person: comma separated, trimmed, up to 64 characters, and
    /// only those the element does not have. Null when there is nothing to add.
    /// </summary>
    public static IReadOnlyList<string>? TagsToAdd(string typed, IReadOnlyList<string> existing)
    {
        var tags = new List<string>();
        foreach (var part in typed.Split(','))
        {
            var tag = part.Trim();
            if (tag.Length > 64) tag = tag[..64];
            if (tag.Length > 0 && !existing.Contains(tag) && !tags.Contains(tag)) tags.Add(tag);
        }
        return tags.Count == 0 ? null : tags;
    }

    public static QuickEntry? Quick(string typed)
    {
        var text = typed.Trim();
        if (text.Length == 0) return null;
        var parts = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length > 1 && parts.All(IsWebUrl)) return new QuickEntry.Links(parts);
        return new QuickEntry.Text(text);
    }

    /// <summary>An `http` or `https` URL with a host and no credentials.</summary>
    public static bool IsWebUrl(string text) =>
        Uri.TryCreate(text, UriKind.Absolute, out var uri)
        && (uri.Scheme == Uri.UriSchemeHttp || uri.Scheme == Uri.UriSchemeHttps)
        && uri.Host.Length > 0 && uri.UserInfo.Length == 0;

    /// <summary>Notas rápidas: what is not done, pinned first, then favorite links, then the engine's order.</summary>
    public static List<TrayItem> QuickItems(IEnumerable<TrayItem> items, int limit = 6)
    {
        static int Rank(TrayItem item) => item.Pinned ? 0 : item.Kind == "link" && item.Favorite ? 1 : 2;
        return items.Where(item => !item.Done).Select((item, index) => (item, index))
            .OrderBy(entry => Rank(entry.item)).ThenBy(entry => entry.index)
            .Select(entry => entry.item).Take(limit).ToList();
    }

    /// <summary>The engine's words for an annotation or deletion it refuses.</summary>
    public static string Explain(string code, string message) => code switch
    {
        "not_owner" => Loc.T("Es de otra app: nüün sólo le agrega anotaciones."),
        "not_found" => Loc.T("Ese elemento ya no está: se volvió a leer la Bandeja."),
        "items_unavailable" => Loc.T("No se encontró la carpeta de elementos de la suite en este equipo."),
        _ => message,
    };
}
