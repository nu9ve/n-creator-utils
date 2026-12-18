using System.Text.Json.Nodes;
using Nu9ve.WinUI;
using Nuun.Core.CatchUp;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Platform;

namespace Nuun.Pages.FlowRun;

public enum RunStage { Review, Applying, Result }

/// <summary>
/// A run of «Poner al día» (FlowRun.swift `FlowRun`): the rows it covers in order, where it is, the page open in Revisar
/// («Paso 3 de 7»), what each step prepared, and at Aplicar the step in hand and its record. It lives while the window
/// does, so a change of mode (processing, full) never loses it.
/// </summary>
public sealed class CatchUpRun(List<string> ids, string title)
{
    public List<string> Ids { get; } = ids;
    public string Title { get; } = title;
    public RunStage Stage { get; set; } = RunStage.Review;

    /// <summary>The step page open in Revisar, the pages visited before it (for «Volver»), and the ones confirmed.</summary>
    public string? Focus { get; set; }
    public List<string> VisitTrail { get; } = [];
    public HashSet<string> Confirmed { get; } = [];

    /// <summary>Steps whose plan is being read here, and the finals already planned on their own (once).</summary>
    public HashSet<string> Loading { get; } = [];
    public HashSet<string> AutoPrepared { get; } = [];
    /// <summary>Finals: keep the working copy, per step (starts with the engine's own default: release).</summary>
    public Dictionary<string, bool> FinalsKeep { get; } = [];

    /// <summary>Elegir: the step whose source is being chosen in Ingreso; «Volver al recorrido» clears it.</summary>
    public string? Choosing { get; set; }

    public JsonNode? Review { get; set; }
    public string? Failure { get; set; }
    public string? Notice { get; set; }
    public JsonNode? BatchResult { get; set; }

    /// <summary>At Aplicar: the steps as they were, each state, the quick ones, and the plan id and kind of those in the batch.</summary>
    public Dictionary<string, CatchUpItem> Snapshot { get; } = [];
    public Dictionary<string, StepState> ApplyStates { get; } = [];
    public HashSet<string> QuickIds { get; } = [];
    public Dictionary<string, string> BatchPlans { get; } = [];
    public Dictionary<string, string> BatchKinds { get; } = [];

    /// <summary>The step in hand, its place, the steps already run, and «Detener».</summary>
    public string? Current { get; set; }
    public string CurrentTitle { get; set; } = "";
    public int Position { get; set; }
    public int Count { get; set; }
    public List<string> Applied { get; } = [];
    public bool Stopping { get; set; }
    public ActionRecord Record { get; set; } = ActionRecord.Unknown;
    public string? ProgressId { get; set; }
    internal CancellationTokenSource? Cancel { get; set; }

    /// <summary>The `processing` window grown down with «Detalles».</summary>
    public bool ProcessingDetails { get; set; }

    /// <summary>The whole run's fraction, or the step's own when it is a single step.</summary>
    public double? Overall => ActionRun.Shown(Position, Count) ? ActionRun.Fraction(Position, Count, Record.Fraction) : Record.Fraction;

    public const string PlansStep = "flow-run-plans";
}

/// <summary>
/// Everything «Poner al día» knows, for Inicio and for its run (Mac `Model` + SaveAllView.swift + FlowRun.swift), kept
/// apart from <see cref="AppState"/>: the rows read from the engine, the batch draft (`save_all_draft`, whose
/// `excluded` is the same selection Inicio's chips and the run keep), and the run. The window never computes a plan:
/// it asks `plan_finals_document`, `save_all_work_plan`, `save_all_review` and `save_all_apply`, and shows their answers.
/// <see cref="Changed"/> fires on the UI thread after anything changed; <see cref="Progressed"/> only for the record.
/// </summary>
public static class CatchUpState
{
    public static event Action? Changed;
    public static event Action? Progressed;
    static void Notify() => Changed?.Invoke();

    public static IReadOnlyList<CatchUpItem> Items { get; private set; } = [];
    public static CatchUpRun? Run { get; private set; }

    // ----- What the engine answered -----
    public static JsonNode? Captures { get; private set; }
    public static JsonNode? Finals { get; private set; }
    public static JsonNode? Conversations { get; private set; }
    /// <summary>`download_batches`; null when the engine does not answer it on this system (Tandas is then left out).</summary>
    public static IReadOnlyList<JsonNode?>? Batches { get; private set; }
    public static string CaptureError { get; private set; } = "";
    public static string? Error { get; private set; }
    public static bool Loading { get; private set; }
    public static bool Loaded { get; private set; }

    /// <summary>The batch draft: each plan's exact text and its parsed document, and what is unchecked.</summary>
    static Dictionary<string, string> plans = [];
    static Dictionary<string, JsonNode?> displays = [];
    static HashSet<string> excluded = [];
    static IReadOnlyList<JsonNode?> collections = [];
    public static IReadOnlyDictionary<string, JsonNode?> Plans => displays;
    public static bool Updating { get; private set; }

    /// <summary>What the last try of a step said (a failure, «ya está al día»); empty when it went well.</summary>
    public static Dictionary<string, string> Outcomes { get; } = [];

    /// <summary>Suggestions hidden with «Ahora no», until the next disk arrives.</summary>
    static readonly HashSet<string> hiddenSuggestions = [];
    /// <summary>Other rows hidden with «Ahora no» (a card), until the next disk arrives.</summary>
    static readonly HashSet<string> hiddenRows = [];
    /// <summary>Rows seen before: a new one that is not clear starts unchecked, once (Mac `applyDefaultSelection`).</summary>
    static HashSet<string>? seen;
    const string SeenFile = "catchup.json";

    static bool refreshing, refreshAgain, reviewing, reviewAgain;

    // =====================================================================================================
    // Reading
    // =====================================================================================================

    /// <summary>Reads again everything «Poner al día» lists, without a timer of its own. Calls while one runs coalesce.</summary>
    public static async Task RefreshAsync(AppState state)
    {
        if (!state.Calls.IsLive) { Items = []; Loaded = true; Notify(); return; }
        if (refreshing) { refreshAgain = true; return; }
        refreshing = true;
        Loading = true;
        Notify();
        try
        {
            do
            {
                refreshAgain = false;
                Error = null;
                await ReadOnceAsync(state);
            } while (refreshAgain);
        }
        finally
        {
            refreshing = false;
            Loading = false;
            Loaded = true;
            Notify();
        }
    }

    static async Task ReadOnceAsync(AppState state)
    {
        var calls = state.Calls;
        async Task<JsonNode?> Try(string method, JsonObject? parameters = null)
        {
            try { return J.Copy(await calls.ReadAsync(method, parameters)); }
            catch (EngineFailure) { return null; }
        }

        var overrideRoot = state.Snapshot.Integrations.CaptureOverride;
        var capturesTask = Try("capture_overview", overrideRoot.Length > 0 ? new JsonObject { ["override"] = overrideRoot } : new JsonObject());
        var cardsTask = Try("source_cards");
        var finalsTask = Try("finals_status", state.Archive is { Length: > 0 } archive ? new JsonObject { ["archive"] = archive } : new JsonObject());
        var workTask = Try("library", new JsonObject { ["work_state"] = "pending" });
        var snapshotTask = Try("snapshot");
        var missionsTask = Try("missions_review", new JsonObject());
        var suggestionsTask = Try("suite_suggestions", new JsonObject());
        var conversationsTask = Try("conversations_status", new JsonObject());
        var jobsTask = Try("jobs");
        var draftTask = Try("save_all_draft", new JsonObject());
        JsonNode? batches = null;
        var batchesAnswered = false;
        try { batches = J.Copy(await calls.ReadAsync("download_batches", new JsonObject())); batchesAnswered = true; }
        catch (EngineFailure) { }

        var captures = await capturesTask;
        Captures = captures;
        CaptureError = string.Join("\n", J.Strings(captures, "errors"));
        Finals = await finalsTask;
        Conversations = await conversationsTask;
        Batches = batchesAnswered ? (batches as JsonArray)?.ToList() ?? J.Arr(batches, "batches") : null;
        var draft = await draftTask;
        if (draft is not null) TakeDraft(draft, withCollections: true);

        var snapshot = await snapshotTask;
        var suggestions = J.Arr(await suggestionsTask, "suggestions").Where(s => !hiddenSuggestions.Contains(J.S(s, "key"))).ToList();
        var cards = await cardsTask;
        var library = await workTask;
        var online = (state.LiveVolumes ?? state.Snapshot.Volumes).Where(v => v.Online).SelectMany(v => new[] { v.Id, v.Name }).Where(s => s.Length > 0).ToHashSet();
        var sources = new CatchUpSources
        {
            SourceCards = cards as JsonArray is { } list ? list.ToList() : J.Arr(cards, "cards"),
            Captures = captures,
            Finals = Finals,
            PendingWork = (library as JsonArray)?.ToList() ?? J.Arr(library, "assets"),
            Closures = J.Arr(snapshot, "project_closures"),
            Missions = await missionsTask,
            Suggestions = suggestions,
            Conversations = Conversations,
            Jobs = JobsOf(await jobsTask, snapshot),
            Plans = displays,
            Collections = collections,
            OnlineVolumes = online,
            Profiles = state.Snapshot.Profiles.GroupBy(p => p.Id).ToDictionary(g => g.Key, g => g.First().Name),
        };
        Items = CatchUpItems.Build(sources).Where(i => !hiddenRows.Contains(i.Id)).ToList();
        await ApplyDefaultSelectionAsync(state);
    }

    /// <summary>`jobs` answers a list (or `{jobs}`); without it, the snapshot's own jobs.</summary>
    static IReadOnlyList<JsonNode?> JobsOf(JsonNode? jobs, JsonNode? snapshot)
    {
        if (jobs is JsonArray list) return list.ToList();
        var inner = J.Arr(jobs, "jobs");
        return inner.Count > 0 ? inner : J.Arr(snapshot, "jobs");
    }

    static void TakeDraft(JsonNode draft, bool withCollections)
    {
        var nextPlans = new Dictionary<string, string>();
        var nextDisplays = new Dictionary<string, JsonNode?>();
        foreach (var (key, value) in J.Obj(draft, "plans"))
        {
            var document = value is JsonValue v && v.TryGetValue<string>(out var text) ? text : value?.ToJsonString() ?? "";
            if (document.Length == 0) continue;
            nextPlans[key] = document;
            nextDisplays[key] = CatchUpItems.ParseDocument(document);
        }
        plans = nextPlans;
        displays = nextDisplays;
        excluded = J.Strings(draft, "excluded").ToHashSet();
        if (withCollections) collections = J.Arr(draft, "collections");
    }

    /// <summary>
    /// A row seen for the first time starts checked only when its flow is clear (decided by the user, 2026-11-29):
    /// finals ready to back up, cards the recipe recognizes, Stalker libraries whose sessions have a project. Anything
    /// else starts unchecked; after that, the person's choice stands.
    /// </summary>
    static async Task ApplyDefaultSelectionAsync(AppState state)
    {
        var known = seen ??= J.Strings(CatchUpItems.ParseDocument(Storage.Read(SeenFile) ?? "{}"), "seen").ToHashSet();
        var fresh = Items.Where(i => !known.Contains(i.Id)).ToList();
        if (fresh.Count == 0) return;
        var next = excluded.ToHashSet();
        foreach (var item in fresh)
        {
            known.Add(item.Id);
            if (!Clear(item)) next.Add(item.Id);
        }
        Storage.Write(SeenFile, new JsonObject { ["seen"] = J.Array(known.Order(StringComparer.Ordinal).TakeLast(2000)) }.ToJsonString());
        if (next.SetEquals(excluded)) return;
        try { await SaveDraftAsync(state, new JsonObject { ["excluded"] = J.Array(next.Order(StringComparer.Ordinal)) }); }
        catch (EngineFailure failure) { Error = EngineWrites.Explain(failure); }
    }

    static bool Clear(CatchUpItem item) => item.Action switch
    {
        StepAction.Finals => item.Blocked is null,
        StepAction.Card => J.S(item.Payload, "hint", "recommendation").Length > 0,
        StepAction.Stalker => StalkerTagged(item.Key),
        _ => false,
    };

    /// <summary>Every finished Stalker session waiting under <paramref name="root"/> already has its project.</summary>
    public static bool StalkerTagged(string root)
    {
        var sessions = J.Arr(Captures, "pending").Where(c => J.S(c, "root") == root).ToList();
        return sessions.Count > 0 && sessions.All(c => J.S(c, "tag", "name").Length > 0);
    }

    /// <summary>Saves one change of the batch draft (`save_all_save_draft`) and takes the draft it answers.</summary>
    public static async Task SaveDraftAsync(AppState state, JsonObject parameters)
    {
        while (Updating) await Task.Delay(100);
        Updating = true;
        try
        {
            var answer = await state.Calls.WriteAsync("save_all_save_draft", parameters);
            if (answer is not null) TakeDraft(answer, withCollections: false);
        }
        finally { Updating = false; }
    }

    // =====================================================================================================
    // Selection and status
    // =====================================================================================================

    /// <summary>Checked in the batch and plannable now: what «Poner al día · N» counts.</summary>
    public static bool Selectable(CatchUpItem item) => item.Blocked is null && !excluded.Contains(item.Id);

    /// <summary>
    /// Before the run: what prepares on its own (quick steps, plans already in the batch, finals, Stalker with every
    /// session tagged), what needs the person, and what cannot go (blocked, or its last try failed).
    /// </summary>
    public static CatchUpStatus Status(CatchUpItem item)
    {
        if (item.Blocked is not null) return CatchUpStatus.Blocked;
        if (Outcomes.TryGetValue(item.Id, out var outcome) && outcome.Length > 0) return CatchUpStatus.Blocked;
        if (item.Quick || plans.ContainsKey(item.Id)) return CatchUpStatus.Auto;
        return item.Action switch
        {
            StepAction.Finals => CatchUpStatus.Auto,
            StepAction.Stalker => StalkerTagged(item.Key) ? CatchUpStatus.Auto : CatchUpStatus.Review,
            StepAction.Job => J.S(item.Payload, "state") == "failed" ? CatchUpStatus.Blocked : CatchUpStatus.Review,
            _ => CatchUpStatus.Review,
        };
    }

    public static IReadOnlyList<CatchUpEntry> Entries() =>
        Items.Select(i => new CatchUpEntry(i.Id, i.Kind, Status(i), Selectable(i))).ToList();

    /// <summary>«Incluir en «Poner al día»» on a chip's row, the × of a step and «Agregar»: the same selection.</summary>
    public static async Task SetIncludedAsync(AppState state, CatchUpItem item, bool included)
    {
        if (Run is { Stage: RunStage.Review } run)
        {
            if (included && !run.Ids.Contains(item.Id)) run.Ids.Add(item.Id);
            if (!included) { run.Ids.Remove(item.Id); if (run.Focus == item.Id) run.Focus = null; }
            Notify();
        }
        var next = excluded.ToHashSet();
        if (included) next.Remove(item.Id); else next.Add(item.Id);
        if (next.SetEquals(excluded)) { if (Run is not null) _ = ReviewAsync(state); return; }
        try { await SaveDraftAsync(state, new JsonObject { ["excluded"] = J.Array(next.Order(StringComparer.Ordinal)) }); }
        catch (EngineFailure failure) { Error = EngineWrites.Explain(failure); }
        Notify();
        if (Run is not null) await ReviewAsync(state);
    }

    /// <summary>«Ahora no»: the suggestion leaves until the next refresh after a disk arrives.</summary>
    public static void Hide(CatchUpItem item)
    {
        if (item.Action == StepAction.Suite) foreach (var key in CatchUpItems.SuggestionKeys(item.Payload)) hiddenSuggestions.Add(key);
        else hiddenRows.Add(item.Id);
        Items = Items.Where(i => i.Id != item.Id).ToList();
        Notify();
    }

    /// <summary>A disk arrived: what «Ahora no» hid comes back.</summary>
    public static void ForgetHidden() { hiddenSuggestions.Clear(); hiddenRows.Clear(); }

    /// <summary>«No volver a preguntar» for this disk and flow; it stays in the catalog until brought back.</summary>
    public static async Task SilenceSuggestionAsync(AppState state, CatchUpItem item)
    {
        foreach (var key in CatchUpItems.SuggestionKeys(item.Payload))
        {
            var problem = await state.OperateAsync("Guardando la preferencia…",
                () => state.Calls.WriteAsync("suggestions_dismiss", new JsonObject { ["key"] = key, ["dismissed"] = true }));
            if (problem is not null) { state.Report(problem); return; }
        }
        Items = Items.Where(i => i.Id != item.Id).ToList();
        Notify();
    }

    /// <summary>Inicio's badge, the Mac's count: cards with something to suggest, Stalker, jobs waiting and closeouts to release.</summary>
    public static int Attention =>
        Items.Count(i => i.Action == StepAction.Card) + (J.Arr(Captures, "pending").Count > 0 ? 1 : 0)
        + Items.Count(i => i.Action == StepAction.Job && CatchUpItems.NeedsAttention(i.Payload))
        + Items.Count(i => i.Action == StepAction.Closure);

    // =====================================================================================================
    // The run
    // =====================================================================================================

    /// <summary>The catch-up of what is checked, or a few rows on their own: both start at Revisar.</summary>
    public static void Start(AppState state, IEnumerable<CatchUpItem> items, string title)
    {
        if (Run is { Stage: RunStage.Applying }) return;
        var list = items.ToList();
        Run = new CatchUpRun(list.Select(i => i.Id).ToList(), title);
        foreach (var item in list.Where(i => i.Quick)) Outcomes.Remove(item.Id);
        Notify();
        _ = ReviewAsync(state);
    }

    /// <summary>«Poner al día» from anywhere (Inicio, the bar): the run at Revisar with what is checked.</summary>
    public static void StartCatchUp(AppState state) => Start(state, Items.Where(Selectable), "Poner al día");

    /// <summary>A chip opens the run at its kind: the run with what is checked, at the page of its first row.</summary>
    public static void OpenChip(AppState state, CatchUpChip chip)
    {
        var entries = Entries();
        if (CatchUpChips.Target(chip, entries) is not { } target || Items.FirstOrDefault(i => i.Id == target) is not { } item) return;
        StartCatchUp(state);
        if (Run is not { } run) return;
        if (!run.Ids.Contains(target)) _ = SetIncludedAsync(state, item, true);
        OpenStep(target);
    }

    public static void End()
    {
        if (Run is { Stage: RunStage.Applying }) return;
        Run = null;
        Notify();
    }

    /// <summary>The run's steps, as they are now or as they were when Aplicar started.</summary>
    public static IReadOnlyList<CatchUpItem> StepItems()
    {
        if (Run is not { } run) return [];
        var all = Items.GroupBy(i => i.Id).ToDictionary(g => g.Key, g => g.First());
        return run.Ids.Select(id => all.TryGetValue(id, out var item) ? item : run.Snapshot.GetValueOrDefault(id)).OfType<CatchUpItem>().ToList();
    }

    /// <summary>Pending rows this run does not include yet.</summary>
    public static IReadOnlyList<CatchUpItem> Others()
    {
        var ids = Run?.Ids.ToHashSet() ?? [];
        return Items.Where(i => !ids.Contains(i.Id)).ToList();
    }

    /// <summary>The reviewed plans of this run: a step whose plan is in the batch draft and not unchecked.</summary>
    public static IReadOnlyList<(string Key, string Document, JsonNode? Display)> RunPlans()
    {
        var ids = Run?.Ids.ToHashSet() ?? [];
        return plans.Where(p => ids.Contains(p.Key) && !excluded.Contains(p.Key)).OrderBy(p => p.Key, StringComparer.Ordinal)
            .Select(p => (p.Key, p.Value, displays.GetValueOrDefault(p.Key))).ToList();
    }

    /// <summary>Each step as the gate sees it: a checked step is meant to run, so one without a plan holds Aplicar.</summary>
    public static StepState StepStateOf(CatchUpItem item)
    {
        var state = PlanState(item);
        if (state == StepState.Ready && Releases(item) && Run?.Confirmed.Contains(item.Id) != true) return StepState.ToConfirm;
        return state;
    }

    static StepState PlanState(CatchUpItem item)
    {
        if (item.Blocked is not null) return StepState.Blocked;
        if (item.Action is StepAction.Job) return StepState.Outside;
        // Copies between work disks have their own page on Mac; on Windows they are looked at in Biblioteca → Discos.
        if (item.Action is StepAction.Suite && !item.IsConversations) return StepState.Outside;
        if (Run?.Loading.Contains(item.Id) == true) return StepState.Loading;
        if (item.Quick) return StepState.Ready;
        if (RunPlans().Any(p => p.Key == item.Id)) return Run?.Review is null ? StepState.Loading : StepState.Ready;
        if (item.Action == StepAction.Finals && Run?.AutoPrepared.Contains(item.Id) == false) return StepState.Loading;
        return StepState.NeedsPreparing;
    }

    /// <summary>The step's plan releases space: it stops on its page before Aplicar.</summary>
    public static bool Releases(CatchUpItem item) =>
        item.Action == StepAction.Finals && J.B(displays.GetValueOrDefault(item.Id), "cleanup");

    public static IReadOnlyList<(string Id, StepState State)> Steps() =>
        StepItems().Select(i => (i.Id, StepStateOf(i))).ToList();

    /// <summary>What happened to a step, for Resultado.</summary>
    public static StepOutcome OutcomeOf(CatchUpItem item)
    {
        if (Run is not { } run) return new StepOutcome.NotApplied(NotAppliedReason.Stopped);
        run.BatchPlans.TryGetValue(item.Id, out var planId);
        var row = planId is null ? null : J.Arr(run.BatchResult, "results").FirstOrDefault(r => J.S(r, "id") == planId);
        var error = row is not null && J.At(row, "error") is JsonObject ? J.S(row, "error", "message") : null;
        Outcomes.TryGetValue(item.Id, out var quick);
        var state = run.ApplyStates.TryGetValue(item.Id, out var known) ? known : StepStateOf(item);
        return FlowRunGate.Outcome(state, run.QuickIds.Contains(item.Id), run.QuickIds.Contains(item.Id) && run.Applied.Contains(item.Id) ? quick ?? "" : null,
            planId is not null, row is null ? null : J.S(row, "state"), error);
    }

    /// <summary>Reads what each step will do: finals plans on their own, then the engine's review of the plans together.</summary>
    public static async Task ReviewAsync(AppState state)
    {
        if (reviewing) { reviewAgain = true; return; }
        reviewing = true;
        try
        {
            do
            {
                reviewAgain = false;
                await ReviewOnceAsync(state, retried: false);
                Notify();
            } while (reviewAgain && Run is not null);
        }
        finally { reviewing = false; }
    }

    static async Task ReviewOnceAsync(AppState state, bool retried)
    {
        if (Run is not { Stage: RunStage.Review } run) return;
        foreach (var item in StepItems().Where(i => i.Blocked is null && i.Action == StepAction.Finals))
        {
            if (plans.ContainsKey(item.Id) || run.AutoPrepared.Contains(item.Id)) continue;
            run.AutoPrepared.Add(item.Id);
            await PrepareFinalsAsync(state, item);
        }
        var batch = RunPlans();
        if (batch.Count == 0) { run.Review = null; return; }
        try
        {
            var parameters = new JsonObject { ["plans"] = J.Array(batch.Select(p => p.Document)) };
            var review = J.Copy(await state.Calls.ReadAsync("save_all_review", parameters));
            // A saved finals plan whose files a closeout already took leaves the batch and prepares again.
            var stale = J.Arr(review, "stale").Select(s => J.S(s, "id")).ToHashSet();
            if (stale.Count > 0 && !retried)
            {
                foreach (var (key, _, display) in batch.Where(p => stale.Contains(J.S(p.Display, "id"))))
                {
                    await SaveDraftAsync(state, new JsonObject { ["key"] = key });
                    run.AutoPrepared.Remove(key);
                }
                await ReviewOnceAsync(state, retried: true);
                return;
            }
            run.Review = review;
            run.Failure = null;
        }
        catch (EngineFailure failure) { run.Failure = EngineWrites.Explain(failure); }
    }

    /// <summary>
    /// Finals of a profile: the same plan as «Preparar plan» (`plan_finals_document`), read without leaving the run,
    /// keeping or releasing the working copy as the step says.
    /// </summary>
    static async Task PrepareFinalsAsync(AppState state, CatchUpItem item)
    {
        if (Run is not { } run) return;
        run.Loading.Add(item.Id);
        Outcomes.Remove(item.Id);
        Notify();
        try
        {
            var group = item.Payload;
            var keep = run.FinalsKeep.GetValueOrDefault(item.Id);
            var archive = state.Archive ?? J.S(Finals, "archive");
            var parameters = new JsonObject
            {
                ["profile"] = J.S(group, "profile"), ["archive"] = archive, ["work"] = J.S(group, "work"), ["release"] = !keep,
            };
            var answer = await state.Calls.WriteAsync("plan_finals_document", parameters);
            var document = answer is JsonValue value && value.TryGetValue<string>(out var text) ? text : J.S(answer, "document");
            if (document.Length == 0) throw new EngineFailure("invalid_plan", "El motor no devolvió el plan de finales.");
            await ReplacePlanAsync(state, item.Id, document);
        }
        catch (EngineFailure failure) { Outcomes[item.Id] = EngineWrites.Explain(failure); }
        finally { run.Loading.Remove(item.Id); Notify(); }
    }

    /// <summary>Copies to edit (fase 4): their plan is read here (`save_all_work_plan`) and becomes the step's.</summary>
    static async Task PrepareWorkAsync(AppState state, CatchUpItem item)
    {
        if (Run is not { } run) return;
        var work = state.Work ?? state.OnlineDestinations(VolumeRole.Work).FirstOrDefault()?.Name;
        if (work is null)
        {
            Outcomes[item.Id] = "Conecta un disco de trabajo registrado para preparar las copias.";
            Notify();
            return;
        }
        run.Loading.Add(item.Id);
        run.Failure = null;
        Notify();
        try
        {
            var answer = await state.Calls.ReadAsync("save_all_work_plan", new JsonObject { ["asset_ids"] = J.Copy(item.Payload), ["work"] = work });
            if (J.Copy(answer) is not JsonObject plan) throw new EngineFailure("invalid_plan", "El motor no devolvió el plan de copias.");
            plan["title"] = item.Title;
            await SaveDraftAsync(state, new JsonObject { ["key"] = item.Id, ["document"] = plan.ToJsonString(), ["include"] = true });
            Outcomes.Remove(item.Id);
        }
        catch (EngineFailure failure) { run.Failure = EngineWrites.Explain(failure); }
        finally { run.Loading.Remove(item.Id); Notify(); }
        await ReviewAsync(state);
    }

    /// <summary>One plan per source: an older plan of the same source under another key leaves the batch first.</summary>
    static async Task ReplacePlanAsync(AppState state, string key, string document)
    {
        var source = J.S(CatchUpItems.ParseDocument(document), "source");
        foreach (var other in displays.Where(p => p.Key != key && source.Length > 0 && J.S(p.Value, "source") == source).Select(p => p.Key).Order(StringComparer.Ordinal).ToList())
            await SaveDraftAsync(state, new JsonObject { ["key"] = other });
        await SaveDraftAsync(state, new JsonObject { ["key"] = key, ["document"] = document, ["include"] = true });
    }

    /// <summary>
    /// A step without a plan: copies to edit are read here; a card or Stalker opens Ingreso (Elegir) with «Volver al
    /// recorrido»; the activity opens Actividad. What Windows cannot do yet stays blocked with its reason.
    /// </summary>
    public static void Prepare(AppState state, MainWindow shell, CatchUpItem item)
    {
        if (Run is not { Stage: RunStage.Review } run) return;
        switch (item.Action)
        {
            case StepAction.Work:
                _ = PrepareWorkAsync(state, item);
                break;
            case StepAction.Finals:
                run.AutoPrepared.Add(item.Id);
                _ = PrepareThenReviewAsync(state, item);
                break;
            case StepAction.Card or StepAction.Stalker or StepAction.Plan:
                Choose(state, shell, item);
                break;
            case StepAction.Job:
                shell.ShowLibrary("activity");
                break;
            case StepAction.Suite when !item.IsConversations && item.Payload is { } suggestion:
                // Mac openWorkCopy: «Copiar al otro disco» with its source, destination and paths already chosen.
                Nuun.Pages.Disks.WorkCopyView.Open(state, shell, suggestion);
                break;
            case StepAction.Suite:
                shell.ShowLibrary("disks");
                break;
        }
    }

    static async Task PrepareThenReviewAsync(AppState state, CatchUpItem item)
    {
        await PrepareFinalsAsync(state, item);
        await ReviewAsync(state);
    }

    /// <summary>
    /// Elegir: Ingreso as it is, under the run's stages, with the step's source chosen when it is a card. «Agregar al
    /// recorrido» brings its reviewed plan back to Revisar; «Volver al recorrido» goes back without it.
    /// </summary>
    public static void Choose(AppState state, MainWindow shell, CatchUpItem item)
    {
        if (Run is not { Stage: RunStage.Review } run) return;
        run.Choosing = item.Id;
        if (item.Action == StepAction.Card)
        {
            var card = (state.LiveCards ?? state.Snapshot.Cards).FirstOrDefault(c => c.Path == item.Key)
                ?? (item.Payload is { } payload ? SourceCard.Parse(payload) : null);
            if (card is not null && state.Source?.Path != card.Path) state.ChooseSource(card);
        }
        Notify();
        shell.Navigate("ingest");
    }

    /// <summary>«Volver al recorrido»: back to Revisar without the plan; what was chosen stays in Ingreso.</summary>
    public static void ReturnToRun(MainWindow shell)
    {
        if (Run is not { } run) return;
        run.Choosing = null;
        Notify();
        shell.Navigate("ingest");
    }

    /// <summary>
    /// «Agregar al recorrido»: the plan Ingreso reviewed (its exact `plan_document` text) joins the batch under the step
    /// being chosen, and the run goes back to Revisar.
    /// </summary>
    public static async Task AddChosenPlanAsync(AppState state, MainWindow shell)
    {
        if (Run is not { } run || state.Plan?.Document is not { Length: > 0 } document) return;
        var key = run.Choosing ?? CatchUpItems.PlanKey(CatchUpItems.ParseDocument(document));
        try
        {
            await ReplacePlanAsync(state, key, document);
            if (!run.Ids.Contains(key)) run.Ids.Add(key);
            Outcomes.Remove(key);
            run.Choosing = null;
            state.NewIngest();
        }
        catch (EngineFailure failure) { state.Report(EngineWrites.Explain(failure)); }
        Notify();
        shell.Navigate("ingest");
        await ReviewAsync(state);
    }

    // ----- Going through the steps («Paso 3 de 7») -----

    public static void StartVisit()
    {
        if (Run is not { Stage: RunStage.Review } run) return;
        run.VisitTrail.Clear();
        run.Focus = FlowRunGate.Next(null, Steps());
        Notify();
    }

    public static void OpenStep(string id)
    {
        if (Run is not { Stage: RunStage.Review } run) return;
        if (run.Focus is { } current && current != id) run.VisitTrail.Add(current);
        run.Focus = id;
        Notify();
    }

    /// <summary>
    /// Avanzar: a step without a plan opens its own screen; a step that releases is confirmed; then the next step that
    /// needs the person, or the list with Aplicar when none is left.
    /// </summary>
    public static void Advance(AppState state, MainWindow shell)
    {
        if (Run is not { Stage: RunStage.Review, Focus: { } id } run || Updating) return;
        if (StepItems().FirstOrDefault(i => i.Id == id) is not { } item) return;
        switch (StepStateOf(item))
        {
            case StepState.Loading: return;
            case StepState.NeedsPreparing: Prepare(state, shell, item); return;
            case StepState.ToConfirm: run.Confirmed.Add(id); break;
        }
        run.VisitTrail.Add(id);
        var next = FlowRunGate.Next(id, Steps());
        run.Focus = next == id ? null : next;
        Notify();
    }

    /// <summary>Volver: the page visited before, or the list.</summary>
    public static void Back()
    {
        if (Run is not { Focus: not null } run) return;
        if (run.VisitTrail.Count > 0)
        {
            run.Focus = run.VisitTrail[^1];
            run.VisitTrail.RemoveAt(run.VisitTrail.Count - 1);
        }
        else run.Focus = null;
        Notify();
    }

    /// <summary>Saltar este: the step leaves the run (unchecked, as with ×) and the next one opens.</summary>
    public static void Skip(AppState state)
    {
        if (Run is not { Focus: { } id } run || StepItems().FirstOrDefault(i => i.Id == id) is not { } item) return;
        var next = FlowRunGate.Next(id, Steps());
        run.Focus = next == id ? null : next;
        _ = SetIncludedAsync(state, item, false);
    }

    /// <summary>A finals step's one option, «Conservar la copia de edición»: changing it plans again.</summary>
    public static void ToggleKeep(AppState state, CatchUpItem item)
    {
        if (Run is not { Stage: RunStage.Review } run || run.Loading.Contains(item.Id)) return;
        run.FinalsKeep[item.Id] = !run.FinalsKeep.GetValueOrDefault(item.Id);
        run.Confirmed.Remove(item.Id);
        _ = PrepareThenReviewAsync(state, item);
    }

    // ----- Aplicar -----

    /// <summary>
    /// Aplicar: never part of what was checked (2026-12-06). The quick steps (the conversations) run first, then the
    /// reviewed plans in one `save_all_apply` with the review's digest. Each step's record is read with
    /// `action_progress` while it runs; the window goes to `processing` when it was left as a window.
    /// </summary>
    public static async Task ApplyAsync(AppState state, MainWindow shell)
    {
        if (Run is not { Stage: RunStage.Review } run || Updating || FlowRunGate.Primary(Steps()) is not GatePrimary.Apply) return;
        var items = StepItems();
        var quick = items.Where(i => i.Quick && StepStateOf(i) == StepState.Ready).ToList();
        var batch = RunPlans();
        var reviewed = run.Review;
        run.ApplyStates.Clear();
        foreach (var item in items) run.ApplyStates[item.Id] = StepStateOf(item);
        run.QuickIds.Clear();
        foreach (var item in quick) run.QuickIds.Add(item.Id);
        run.BatchPlans.Clear();
        run.BatchKinds.Clear();
        foreach (var (key, _, display) in batch)
        {
            run.BatchPlans[key] = J.S(display, "id");
            run.BatchKinds[key] = J.S(display, "source_kind");
        }
        run.Snapshot.Clear();
        foreach (var item in items) run.Snapshot[item.Id] = item;
        var withBatch = reviewed is not null && batch.Count > 0;
        run.Stage = RunStage.Applying;
        run.Failure = null;
        run.Stopping = false;
        run.BatchResult = null;
        run.Applied.Clear();
        run.Current = null;
        run.Position = 0;
        run.Count = quick.Count + (withBatch ? 1 : 0);
        run.Focus = null;
        run.ProcessingDetails = false;
        foreach (var item in quick) Outcomes.Remove(item.Id);
        Notify();
        shell.EnterProcessing();

        var failed = false;
        try
        {
            foreach (var item in quick)
            {
                if (run.Stopping) break;
                Begin(run, item.Id, item.Title);
                var problem = await RunConversationsAsync(state, shell, run, item);
                Outcomes[item.Id] = problem ?? "";
                failed |= problem is not null;
            }
            if (withBatch && !run.Stopping)
            {
                Begin(run, CatchUpRun.PlansStep, $"Planes revisados ({batch.Count})");
                var request = new JsonObject
                {
                    ["plans"] = J.Array(batch.Select(p => p.Document)), ["digest"] = J.Copy(J.At(reviewed, "digest")),
                };
                try
                {
                    run.BatchResult = J.Copy(await TrackAsync(state, shell, run, "save_all_apply", request));
                    failed |= J.Arr(run.BatchResult, "results").Any(r => J.At(r, "error") is JsonObject);
                }
                catch (EngineFailure failure) when (failure.Code == "cancelled")
                {
                    run.Failure = "Se detuvo en un punto recuperable: lo copiado queda verificado y nada se limpió. Reanúdalo en Actividad.";
                }
                catch (EngineFailure failure)
                {
                    run.Failure = EngineWrites.Explain(failure);
                    failed = true;
                }
            }
        }
        finally
        {
            if (run.Current is { } current) run.Applied.Add(current);
            run.Current = null;
            run.Stage = RunStage.Result;
            run.Cancel = null;
            TaskbarProgress.Set(shell, null);
            Notify();
        }
        shell.LeaveProcessing();
        Sounds.Play(failed || run.Failure is not null ? SoundCue.JobFailed : SoundCue.JobSucceeded);
        Notifier.Show("Poner al día", Summary(run), "home");
        await RefreshAsync(state);
    }

    static void Begin(CatchUpRun run, string id, string title)
    {
        if (run.Current is { } current) run.Applied.Add(current);
        run.Current = id;
        run.CurrentTitle = title;
        run.Position++;
        run.Count = Math.Max(run.Count, run.Position);
        run.Record = ActionRecord.Unknown;
        Notify();
    }

    /// <summary>
    /// The conversations step in order: each copy on a work disk (`conversations_export_working`), then the backup
    /// (`conversations_run`). A failure is said on the step, and the rest still goes.
    /// </summary>
    static async Task<string?> RunConversationsAsync(AppState state, MainWindow shell, CatchUpRun run, CatchUpItem item)
    {
        var failures = new List<string>();
        foreach (var step in J.Arr(item.Payload, "steps").Where(s => J.S(s, "flow") == "conversations_update"))
        {
            if (run.Stopping) break;
            var destination = J.At(step, "destination");
            var parameters = new JsonObject
            {
                ["destination"] = J.S(destination, "root"),
                ["collections"] = J.Array(J.Arr(step, "collections").Select(c => J.S(c, "id")).Where(c => c.Length > 0)),
                ["confirm_personal"] = true,
            };
            if (J.At(destination, "volume_id") is JsonValue volume) parameters["volume_id"] = J.Copy(volume);
            try { await TrackAsync(state, shell, run, "conversations_export_working", parameters); }
            catch (EngineFailure failure) { failures.Add(EngineWrites.Explain(failure)); }
        }
        if (J.B(item.Payload, "backup") && !run.Stopping)
        {
            try { await TrackAsync(state, shell, run, "conversations_run", new JsonObject { ["when"] = "now" }); }
            catch (EngineFailure failure) { failures.Add(EngineWrites.Explain(failure)); }
        }
        return failures.Count == 0 ? null : string.Join(" · ", failures);
    }

    /// <summary>
    /// One write with its own `progress_id`, its record read every half second while it runs (on the bar, in the
    /// processing window and on the taskbar). «Detener» cancels it through the worker when its record says it can.
    /// </summary>
    static async Task<JsonNode?> TrackAsync(AppState state, MainWindow? shell, CatchUpRun run, string method, JsonObject parameters)
    {
        var progressId = ActionRun.NewProgressId("catchup");
        parameters["progress_id"] = progressId;
        run.ProgressId = progressId;
        using var cancel = new CancellationTokenSource();
        run.Cancel = cancel;
        using var polling = new CancellationTokenSource();
        var poll = PollAsync(state, shell, run, progressId, polling.Token);
        try
        {
            return await state.Calls.WriteAsync(method, parameters, cancel.Token);
        }
        catch (OperationCanceledException)
        {
            throw new EngineFailure("cancelled", "Detenido en un punto recuperable.");
        }
        finally
        {
            polling.Cancel();
            try { await poll; } catch (OperationCanceledException) { }
            run.Cancel = null;
            // The last record, so Resultado and the processing window end on what the engine wrote.
            try { run.Record = ActionRecord.Parse(J.Copy(await state.Calls.ReadAsync("action_progress", new JsonObject { ["progress_id"] = progressId }))); }
            catch (EngineFailure) { }
            Progressed?.Invoke();
        }
    }

    static async Task PollAsync(AppState state, MainWindow? shell, CatchUpRun run, string progressId, CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            await Task.Delay(500, token);
            try
            {
                var record = ActionRecord.Parse(J.Copy(await state.Calls.ReadAsync("action_progress", new JsonObject { ["progress_id"] = progressId }, token)));
                if (token.IsCancellationRequested) return;
                run.Record = record;
                if (shell is not null) TaskbarProgress.Set(shell, run.Overall);
                Progressed?.Invoke();
            }
            catch (EngineFailure) { }
        }
    }

    /// <summary>«Detener» or the red: the step in hand is cancelled when its record says it can be, and no other starts.</summary>
    public static void Stop()
    {
        if (Run is not { Stage: RunStage.Applying } run) return;
        run.Stopping = true;
        if (run.Record.Cancellable) run.Cancel?.Cancel();
        Notify();
    }

    /// <summary>One line for the notice at the end: what ran, what failed, what did not apply.</summary>
    static string Summary(CatchUpRun run)
    {
        if (run.Failure is not null) return run.Failure;
        var items = run.Snapshot.Values.ToList();
        var outcomes = items.Select(OutcomeOf).ToList();
        var done = outcomes.Count(o => o is StepOutcome.Done or StepOutcome.Applied);
        var failed = outcomes.Count(o => o is StepOutcome.Failed);
        var notApplied = outcomes.Count(o => o is StepOutcome.NotApplied);
        var parts = new List<string> { $"{done} hechos" };
        if (failed > 0) parts.Add($"{failed} fallaron");
        if (notApplied > 0) parts.Add($"{notApplied} sin aplicar");
        return string.Join(" · ", parts);
    }
}
