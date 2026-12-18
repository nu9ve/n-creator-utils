using System.Text.Json;
using System.Text.Json.Nodes;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Core.Localization;

namespace Nuun.Core.CatchUp;

/// <summary>What a row of «Poner al día» is (SaveAllView.swift `SaveAllItem.Action`).</summary>
public enum StepAction { Card, Stalker, Missions, Finals, Work, Closure, LocalRelease, Job, Music, Suite, Plan }

/// <summary>
/// One row of «Poner al día», and one step of its run. <see cref="Key"/> is what the action acts on: a card's path, a
/// Stalker root, a job id or a plan's key. <see cref="Payload"/> is the engine's row behind it (a finals group, a
/// closeout, a suggestion, the copies' asset ids). <see cref="Blocked"/> says why it cannot be planned from here yet:
/// shown, never checked or visited.
/// </summary>
public sealed record CatchUpItem(string Id, string Title, string Detail, StepAction Action, string Key = "", JsonNode? Payload = null, string? Blocked = null)
{
    /// <summary>The chip a row goes in.</summary>
    public CatchUpKind Kind => Action switch
    {
        StepAction.Card => CatchUpKind.Card,
        StepAction.Stalker or StepAction.LocalRelease => CatchUpKind.Stalker,
        StepAction.Missions => CatchUpKind.Missions,
        StepAction.Finals => CatchUpKind.Finals,
        StepAction.Work => CatchUpKind.Work,
        StepAction.Closure => CatchUpKind.Closure,
        StepAction.Music => CatchUpKind.Music,
        StepAction.Suite => IsConversations ? CatchUpKind.Conversations : CatchUpKind.WorkCopy,
        StepAction.Plan => CatchUpKind.Plan,
        _ => CatchUpKind.Job,
    };

    public string Glyph => Action == StepAction.LocalRelease ? "\uEDA2" : CatchUpChips.Glyph(Kind);

    /// <summary>The conversations' one step: it runs from the batch itself, without an ingest plan.</summary>
    public bool IsConversations => Action == StepAction.Suite && J.S(Payload, "flow").StartsWith("conversations_", StringComparison.Ordinal);

    /// <summary>A quick step runs in the run without an ingest plan (on Windows, only the conversations).</summary>
    public bool Quick => IsConversations;

    /// <summary>What its own button says, by kind (SaveAllItem.Action.label).</summary>
    public string Label => Action switch
    {
        StepAction.Card or StepAction.Stalker => Loc.T("Asignar y planear"),
        StepAction.Missions => Loc.T("Incorporar exports"),
        StepAction.Finals => Loc.T("Preparar plan"),
        StepAction.Work => Loc.T("Preparar copias"),
        StepAction.Closure => Loc.T("Revisar cierre"),
        StepAction.LocalRelease => Loc.T("Revisar liberación"),
        StepAction.Job => Loc.T("Ver actividad"),
        StepAction.Music => Loc.T("Revisar tanda"),
        StepAction.Suite => J.S(Payload, "flow") switch
        {
            "conversations_catchup" => Loc.T("Poner al día"),
            "conversations_backup" => Loc.T("Respaldar ahora"),
            "conversations_update" => Loc.T("Actualizar copia"),
            _ => Loc.T("Revisar copia"),
        },
        _ => Loc.T("Revisar plan"),
    };

    /// <summary>The row's action in a chip's menu (catchupRowLabel).</summary>
    public string RowLabel => Action switch
    {
        StepAction.Missions => Loc.T("Incorporar"),
        StepAction.Card => Loc.T("Preparar"),
        StepAction.Stalker => Loc.T("Preparar lote"),
        StepAction.Finals => Loc.T("Mover al respaldo…"),
        _ => Label,
    };

    /// <summary>A blocked finals row opens Flujos, where its published folder is chosen; a missing disk cannot be fixed here.</summary>
    public bool Fixable => Blocked is not null && Action == StepAction.Finals;
}

/// <summary>What the engine answered, as the builder needs it. Every list may be empty; null means not read.</summary>
public sealed record CatchUpSources
{
    public IReadOnlyList<JsonNode?> SourceCards { get; init; } = [];
    /// <summary>`capture_overview`: `pending`, `sessions`, `roots`, `errors`.</summary>
    public JsonNode? Captures { get; init; }
    /// <summary>`finals_status`: `groups`.</summary>
    public JsonNode? Finals { get; init; }
    /// <summary>`library {work_state: pending}`: assets whose copy for editing is pending.</summary>
    public IReadOnlyList<JsonNode?> PendingWork { get; init; } = [];
    /// <summary>The snapshot's `project_closures`.</summary>
    public IReadOnlyList<JsonNode?> Closures { get; init; } = [];
    /// <summary>`missions_review`: `files`.</summary>
    public JsonNode? Missions { get; init; }
    /// <summary>`suite_suggestions`: `suggestions`, without the ones hidden with «Ahora no».</summary>
    public IReadOnlyList<JsonNode?> Suggestions { get; init; } = [];
    /// <summary>`conversations_status`.</summary>
    public JsonNode? Conversations { get; init; }
    /// <summary>`jobs`.</summary>
    public IReadOnlyList<JsonNode?> Jobs { get; init; } = [];
    /// <summary>The batch draft (`save_all_draft`): each plan's key and its parsed document.</summary>
    public IReadOnlyDictionary<string, JsonNode?> Plans { get; init; } = new Dictionary<string, JsonNode?>();
    /// <summary>The draft's `collections` (folder backups), for a living plan's name.</summary>
    public IReadOnlyList<JsonNode?> Collections { get; init; } = [];
    /// <summary>Registered disks online now, by id.</summary>
    public IReadOnlySet<string> OnlineVolumes { get; init; } = new HashSet<string>();
    /// <summary>Profile id → name.</summary>
    public IReadOnlyDictionary<string, string> Profiles { get; init; } = new Dictionary<string, string>();
    /// <summary>The writes this engine declares on this system (`engine_info.writes`); null when it was not read.</summary>
    public IReadOnlySet<string>? Writes { get; init; }
}

/// <summary>
/// The rows of «Poner al día» (SaveAllView.swift `saveAllItems`), in the Mac's order: missions, cards, Stalker, finals,
/// copies to edit, closeouts, archived Stalker originals, suggestions, saved plans and jobs. What Windows cannot do
/// yet (mission exports, closeouts and local releases need macOS or Unix in the engine, windows-parity §4) is still
/// listed, blocked with the reason, so nothing the person would expect is missing in silence. Pure.
/// </summary>
public static class CatchUpItems
{
    public const string ConversationsKey = "conversations";
    public static string MissionsUnavailable => Loc.T("Incorporar exports de misiones todavía no existe en Windows: el motor sólo lo hace en macOS.");
    public static string ClosureUnavailable => Loc.T("Completar y liberar todavía no existe en este motor de Windows: depende de la exclusión de Clipper, que sólo está en macOS y Linux.");

    /// <summary>A closeout can be planned and applied here: the engine declares `closure_plan` and `closure_apply` (Windows: only without Clipper).</summary>
    public static bool ClosureDeclared(IReadOnlySet<string>? writes) => writes is not null && writes.Contains("closure_plan") && writes.Contains("closure_apply");
    public static string ReleaseUnavailable => Loc.T("Liberar originales de Stalker todavía no existe en Windows: depende de la exclusión de Clipper, que sólo está en macOS y Linux.");

    public static IReadOnlyList<CatchUpItem> Build(CatchUpSources sources)
    {
        var items = new List<CatchUpItem>();

        var missions = J.Arr(sources.Missions, "files").Where(f => J.S(f, "state") != "invalid").ToList();
        if (missions.Count > 0)
            items.Add(new("missions", Loc.T("Exports de misiones"), Loc.F("{0} por incorporar", missions.Count), StepAction.Missions, Blocked: MissionsUnavailable));

        foreach (var card in sources.SourceCards)
        {
            var hint = J.At(card, "hint");
            if (!CatchUpChips.CardActionable(hint)) continue;
            var path = J.S(card, "path");
            items.Add(new("card:" + path, J.S(card, "name"), CardKindLabel(hint), StepAction.Card, path, J.Copy(card)));
        }

        var pending = J.Arr(sources.Captures, "pending");
        foreach (var group in pending.GroupBy(c => J.S(c, "root")).Where(g => g.Key.Length > 0).OrderBy(g => g.Key, StringComparer.Ordinal))
        {
            var count = group.Count();
            var tagged = group.Count(c => J.S(c, "tag", "name").Length > 0);
            items.Add(new("stalker:" + group.Key, "Stalker", Loc.F("{0} sesiones · {1} con proyecto · {2}", count, tagged, LastName(group.Key)), StepAction.Stalker, group.Key));
        }

        foreach (var group in J.Arr(sources.Finals, "groups"))
        {
            if (J.D(group, "pending") <= 0) continue;
            // Without a published folder the engine refuses the plan (`no_published_folder`): the row says what to do.
            string? blocked = J.S(group, "published_folder").Length > 0 ? null
                : J.Arr(group, "subfolders").Count == 0
                    ? Loc.T("Sin carpeta de publicados: crea una (p. ej. 03_subidos) y elígela en Flujos")
                    : Loc.T("Sin carpeta de publicados: elígela en Flujos");
            var profile = J.S(group, "profile");
            var name = sources.Profiles.TryGetValue(profile, out var known) ? known : profile;
            items.Add(new("finals:" + J.S(group, "folder"), Loc.F("Finales publicados · {0}", name), Presentation.Bytes((long)J.D(group, "pending_bytes")),
                StepAction.Finals, J.S(group, "folder"), J.Copy(group), blocked));
        }

        foreach (var project in sources.PendingWork.GroupBy(ProjectId).Where(g => g.Key.Length > 0).OrderBy(g => g.Key, StringComparer.Ordinal))
        {
            var first = project.First();
            var title = J.S(first, "project");
            if (title.Length == 0) title = J.Arr(first, "projects").Select(p => J.S(p, "title")).FirstOrDefault(t => t.Length > 0) ?? "";
            var ids = J.Array(project.Select(a => J.S(a, "id")).Where(id => id.Length > 0).Distinct());
            items.Add(new("work:" + project.Key, title.Length == 0 ? Loc.T("Copias para editar") : title, Loc.F("{0} copias para editar pendientes", project.Count()),
                StepAction.Work, project.Key, ids));
        }

        foreach (var project in sources.Closures.Where(p => J.B(p, "needs_release")))
        {
            var waiting = J.I(project, "unpublished_verticals");
            var detail = waiting > 0 ? Loc.F("{0} verticales por publicar · Revisar respaldo y cierre", waiting) : Loc.T("Revisar entregas y dependencias");
            items.Add(new("closure:" + J.S(project, "id"), J.S(project, "title"), detail, StepAction.Closure, J.S(project, "id"), J.Copy(project), ClosureDeclared(sources.Writes) ? null : ClosureUnavailable));
        }

        foreach (var capture in J.Arr(sources.Captures, "sessions").Where(c => J.B(c, "archived") && J.S(c, "status") == "completed"))
        {
            var path = J.S(capture, "path");
            items.Add(new("local:" + path, LastName(path), Loc.T("Stalker · original local archivado"), StepAction.LocalRelease, path, J.Copy(capture), ReleaseUnavailable));
        }

        items.AddRange(SuiteItems(sources));
        items.AddRange(DraftPlanItems(sources, items));

        foreach (var job in sources.Jobs.OfType<JsonNode>())
        {
            var summary = JobSummary.Parse(job);
            var dismissed = J.B(job, "dismissed");
            if (dismissed || !(NeedsAttention(job) || summary.Resumable)) continue;
            items.Add(new("job:" + summary.Id, summary.Title, Presentation.JobState(summary.State), StepAction.Job, summary.Id, J.Copy(job)));
        }
        return items;
    }

    /// <summary>A job waiting on the person (Mac `needsAttention`): a physical camera step, a failure or a pause.</summary>
    public static bool NeedsAttention(JsonNode? job) =>
        J.B(job, "attention") || J.S(job, "state") is "camera_action_required" or "failed" or "paused" or "interrupted";

    /// <summary>
    /// The suite's suggestions for the disks that are here: the conversations are one row, «Poner al día las
    /// conversaciones» (2026-12-17), and each copy between work disks is its own.
    /// </summary>
    static IEnumerable<CatchUpItem> SuiteItems(CatchUpSources sources)
    {
        var conversations = sources.Suggestions.Where(s => J.S(s, "flow").StartsWith("conversations_", StringComparison.Ordinal)).ToList();
        var others = sources.Suggestions.Where(s => !J.S(s, "flow").StartsWith("conversations_", StringComparison.Ordinal)).ToList();
        if (conversations.Count > 0) yield return ConversationsItem(conversations, sources);
        foreach (var suggestion in others)
        {
            var title = J.S(suggestion, "flow") == "work_copy_changed" ? Loc.T("Trabajo nuevo o cambiado entre discos") : Loc.T("Trabajo por copiar entre discos");
            var detail = $"{J.S(suggestion, "source", "label")} → {J.S(suggestion, "destination", "label")}";
            yield return new("suite:" + J.S(suggestion, "key"), title, detail, StepAction.Suite, J.S(suggestion, "key"), J.Copy(suggestion));
        }
    }

    /// <summary>
    /// One step for the conversations: the copies to update on work disks first, then the backup when it is due or
    /// set up with its disk here (`backup`).
    /// </summary>
    static CatchUpItem ConversationsItem(IReadOnlyList<JsonNode?> suggestions, CatchUpSources sources)
    {
        var updates = suggestions.Where(s => J.S(s, "flow") == "conversations_update").ToList();
        var rest = suggestions.Where(s => J.S(s, "flow") != "conversations_update").ToList();
        var backup = rest.Count > 0 || CanRunConversations(sources.Conversations, sources.OnlineVolumes);
        var archive = suggestions.Where(s => J.S(s, "flow") == "conversations_backup").Select(s => J.S(s, "archive", "name")).FirstOrDefault(n => n.Length > 0)
            ?? J.S(sources.Conversations, "settings", "archive");
        var parts = updates.Select(u => Loc.F("Copia en {0}", J.S(u, "destination", "label"))).ToList();
        if (backup && archive.Length > 0) parts.Add(Loc.F("Respaldo en {0}", archive));
        var steps = new JsonArray();
        foreach (var step in updates.Concat(rest)) steps.Add(J.Copy(step));
        var payload = new JsonObject
        {
            ["flow"] = "conversations_catchup", ["key"] = ConversationsKey, ["steps"] = steps, ["backup"] = backup,
        };
        return new("suite:" + ConversationsKey, Loc.T("Poner al día las conversaciones"), string.Join(" · ", parts), StepAction.Suite, ConversationsKey, payload);
    }

    /// <summary>Respaldar is possible: its disk is chosen and here, and a collection was decided.</summary>
    public static bool CanRunConversations(JsonNode? status, IReadOnlySet<string> online)
    {
        var archive = J.S(status, "archive", "id");
        return archive.Length > 0 && online.Contains(archive)
            && J.Arr(status, "collections").Any(c => J.B(c, "present") && J.S(c, "decided_at").Length > 0);
    }

    /// <summary>The engine's keys behind a suggestion row: the conversations' one step holds several.</summary>
    public static IReadOnlyList<string> SuggestionKeys(JsonNode? payload)
    {
        var steps = J.Arr(payload, "steps");
        return steps.Count == 0 ? [J.S(payload, "key")] : steps.Select(s => J.S(s, "key")).Where(k => k.Length > 0).ToList();
    }

    /// <summary>
    /// Plans in the batch draft that no pending row stands for: a folder backup, or a plan saved before whose card or
    /// session is not here now («el lote guardado»). Each one is a step.
    /// </summary>
    static IEnumerable<CatchUpItem> DraftPlanItems(CatchUpSources sources, IReadOnlyList<CatchUpItem> items)
    {
        var ids = items.Select(i => i.Id).ToHashSet();
        var keys = items.Where(i => i.Action is StepAction.Card or StepAction.Stalker or StepAction.Finals).Select(i => i.Key).ToHashSet();
        foreach (var (key, plan) in sources.Plans.OrderBy(p => p.Key, StringComparer.Ordinal))
        {
            var source = J.S(plan, "source");
            if (ids.Contains(key) || keys.Contains(source)) continue;
            var name = LastName(source);
            var title = J.S(plan, "title");
            switch (J.S(plan, "schema"))
            {
                case "nuun-save-all-living/1":
                    var collection = sources.Collections.FirstOrDefault(c => J.S(c, "source") == source);
                    yield return new(key, Loc.F("Respaldar {0}", collection is null ? name : J.S(collection, "name")), source, StepAction.Plan, key);
                    break;
                case "nuun-save-all-work/1":
                    yield return new(key, title.Length == 0 ? Loc.T("Copias para editar") : title, Loc.T("Plan guardado"), StepAction.Plan, key);
                    break;
                default:
                    yield return new(key, title.Length == 0 ? name : title, Loc.T("Plan guardado"), StepAction.Plan, key);
                    break;
            }
        }
    }

    /// <summary>The batch key a reviewed ingest plan goes under (Mac `saveAllPlanKey`).</summary>
    public static string PlanKey(JsonNode? plan) => J.S(plan, "source_kind") switch
    {
        "stalker" => "stalker:" + J.S(plan, "source"),
        "delivery" => "delivery:" + J.S(plan, "source"),
        _ => "card:" + J.S(plan, "source"),
    };

    /// <summary>A draft plan as JSON (the draft keeps each document as its exact text).</summary>
    public static JsonNode? ParseDocument(string document)
    {
        try { return JsonNode.Parse(document); }
        catch (JsonException) { return null; }
    }

    /// <summary>A card's line: its device, or its family.</summary>
    public static string CardKindLabel(JsonNode? hint)
    {
        var model = J.S(hint, "device", "model");
        if (model.StartsWith("DCR-SR", StringComparison.OrdinalIgnoreCase)) return "Sony Handycam " + model;
        var device = J.S(hint, "device", "label").Length > 0 ? J.S(hint, "device", "label") : J.S(hint, "device", "source");
        return device.Length > 0 ? device : J.S(hint, "family") switch
        {
            "sony" => "Sony", "dji" => "DJI", "h6" => "Zoom H6", "gopro" => "GoPro", "insta360" => "Insta360", "canon" => "Canon",
            "stalker" => "Stalker", var other => other.Length == 0 ? Loc.T("Tarjeta") : other,
        };
    }

    /// <summary>The project of a pending copy: its own id, or the first project it belongs to.</summary>
    static string ProjectId(JsonNode? asset)
    {
        var id = J.S(asset, "project_id");
        return id.Length > 0 ? id : J.Arr(asset, "projects").Select(p => J.S(p, "id")).FirstOrDefault(p => p.Length > 0) ?? "";
    }

    /// <summary>The last component of a path, with either separator.</summary>
    public static string LastName(string path)
    {
        var trimmed = path.TrimEnd('/', '\\');
        var at = trimmed.LastIndexOfAny(['/', '\\']);
        return at >= 0 ? trimmed[(at + 1)..] : trimmed;
    }

    /// <summary>A state of a plan of the batch in words, by its source kind (Mac `stateLabel(_:kind:)`).</summary>
    public static string StateLabel(string state, string kind) => state switch
    {
        "completed" when kind == "delivery" => Loc.T("Respaldado · copia de edición liberada"),
        "source_retained" when kind == "delivery" => Loc.T("Respaldado · copia de edición conservada"),
        "completed" when kind == "stalker" => Loc.T("Respaldo verificado · originales liberados"),
        "completed" => Loc.T("Respaldo verificado · origen liberado"),
        "stale" => Loc.T("Ya no aplica · el origen cambió"),
        _ => Presentation.JobState(state),
    };

    /// <summary>«1 paso» / «3 pasos».</summary>
    public static string Steps(int count) => Loc.Count(count, "{0} paso", "{0} pasos");
}
