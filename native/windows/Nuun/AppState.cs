using System.ComponentModel;
using System.Text.Json.Nodes;
using Microsoft.UI.Dispatching;
using Nu9ve.Shell;
using Nuun.Core.Shell;
using Nuun.Core.Engine;
using Nuun.Core.Ingest;
using Nuun.Core.Library;
using Nuun.Pages.Ingest;
using Nuun.Platform;
using Nuun.Settings;

namespace Nuun;

/// <summary>The step bar's three pills: Entrada (source, content) → Flujo (destinations, review) → Resultado (run).</summary>
public enum IngestStep { Entry, Flow, Result }

/// <summary>A session ingest kept aside when another source is chosen («Retomar otro ingreso de esta sesión»).</summary>
public sealed record ParkedIngest(IngestDraft Draft, SourceCard Source, PlanPreview? Plan);

/// <summary>
/// The window's state, shared by every mode, page and the Ajustes window (docs/features/nuun-window.md: one model,
/// several presentations). It holds what the engine said; it does not compute plans or cleanup.
/// </summary>
public sealed class AppState(DispatcherQueue dispatcher) : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    void Changed(string name) => dispatcher.TryEnqueue(() => PropertyChanged?.Invoke(this, new(name)));

    /// <summary>
    /// Raised (as a property name) when something only Ingreso shows changed: the content read, the plan, the
    /// drafts. The shell ignores it; the ingest view rebuilds. <see cref="Step"/>, <see cref="Source"/> and
    /// <see cref="Busy"/> keep their own names, which the shell follows.
    /// </summary>
    public const string IngestChanged = "Ingest";

    /// <summary>Asks the ingest view to put the cursor in the project field (Mac `ingestInputRequest`).</summary>
    public const string IngestInputRequested = "IngestInput";

    void IngestChange() => Changed(IngestChanged);

    public IMediaEngine Engine { get; private set; } = new FixtureEngine();

    /// <summary>
    /// What the views ask the engine (`IEngineCalls`): reads through the persistent `rpc-serve` (or one `rpc` for the
    /// reads the engine answers only once), writes in their own `rpc` worker. With the maqueta it is not live and every
    /// call answers `not_ported`.
    /// </summary>
    public IEngineCalls Calls { get; private set; } = new MaquetaCalls();

    // ----- Long actions outside the ingest (Ajustes, Discos): the bar shows them (nu9ve-interaction-v1 §7) -----

    /// <summary>What is running now, in words («Guardando perfil»); null at rest. The copy of an ingest is <see cref="Busy"/>.</summary>
    public string? Operation { get; private set; }

    /// <summary>The last thing that finished well, for a success banner; null when there is nothing to say.</summary>
    public string? Notice { get; private set; }

    public void Notify(string message) { Notice = message; Changed(nameof(Notice)); }
    public void ClearNotice() { Notice = null; Changed(nameof(Notice)); }

    /// <summary>
    /// Runs one engine action with its name on the bar. Returns null when it went well, or the engine's reason in words
    /// (never thrown at the view). <paramref name="done"/> is the success line; null keeps the bar quiet.
    /// </summary>
    public async Task<string?> OperateAsync(string doing, Func<Task> work, string? done = null)
    {
        if (Operation is not null) return "Otra acción está en curso; espera a que termine.";
        Operation = doing;
        Changed(nameof(Operation));
        try
        {
            await work();
            if (done is not null) Notify(done);
            return null;
        }
        catch (EngineFailure failure) { return EngineWrites.Explain(failure); }
        finally
        {
            Operation = null;
            Changed(nameof(Operation));
        }
    }

    /// <summary>
    /// The badge on Inicio, as on Mac (`AppNavigation.attention`): jobs waiting on the person and cards the engine read and
    /// has something to suggest for.
    /// </summary>
    public int Attention => Snapshot.Jobs.Count(j => j.NeedsAttention) + (Engine.IsFixture ? 0 : (LiveCards ?? []).Count(c => c.HasHint));
    public Snapshot Snapshot { get; private set; } = new([], [], [], []);
    public IReadOnlyList<RecipeCard> Recipe { get; private set; } = [];
    /// <summary>What the Rust engine itself read from this PC (never fixture data); null when not ported here.</summary>
    public IReadOnlyList<Volume>? LiveVolumes { get; private set; }
    public IReadOnlyList<SourceCard>? LiveCards { get; private set; }
    public string? RustBinary { get; private set; }
    public string? StateDirectory { get; private set; }

    /// <summary>Registers a destination through the Rust engine (configuration only), then reads again.</summary>
    public async Task<string?> RegisterDestinationAsync(string name, string role, string root, string? prefix, bool allowLocal)
    {
        if (RustBinary is null) return "El motor de Rust no está disponible.";
        try
        {
            await EngineWrites.RegisterVolumeAsync(RustBinary, StateDirectory, name, role, root, prefix, allowLocal);
            await RefreshAsync();
            return null;
        }
        catch (EngineFailure failure) { return EngineWrites.Explain(failure); }
    }
    public string? Error { get; private set; }

    public WindowMode Mode { get; set; } = WindowMode.Full;

    // =====================================================================================================
    // Ingreso (ingest-flow-v1, the Mac's IngestFlow): Fuente y proyecto → Contenido → Destinos → Revisar → Copiar
    // =====================================================================================================

    /// <summary>The step on screen, one of five.</summary>
    public IngestStage Stage { get; private set; } = IngestStage.Source;

    /// <summary>The pill the stage belongs to (what the shell's subtitle and processing view follow).</summary>
    public IngestStep Step => Group(Stage);

    static IngestStep Group(IngestStage stage) => stage switch
    {
        IngestStage.Source or IngestStage.Content => IngestStep.Entry,
        IngestStage.Destinations or IngestStage.Review => IngestStep.Flow,
        _ => IngestStep.Result,
    };

    /// <summary>What the person is preparing: source, project, policy and the units with their choices.</summary>
    public IngestDraft Draft { get; private set; } = new();

    /// <summary>The chosen card, folder or Stalker library; null before choosing.</summary>
    public SourceCard? Source { get; private set; }

    /// <summary>The batch's project: it fills the units without a project of their own.</summary>
    public string Project
    {
        get => Draft.Project;
        set
        {
            if (Draft.Project == value) return;
            Draft.Project = value;
            InvalidatePlan();
            // In Flujo the plan follows the field a moment after the last key (Mac `flowReviewKey`).
            if (Stage is IngestStage.Destinations or IngestStage.Review) ScheduleReview();
        }
    }

    public PlanPreview? Plan { get; private set; }
    public ActionProgress? Progress { get; private set; }
    public bool Busy { get; private set; }
    /// <summary>The job the last run left paused or interrupted: Resultado offers «Reanudar».</summary>
    public string? PausedJob { get; private set; }
    /// <summary>The engine's answer of the last `apply`/`resume` that finished; null while copying or after a stop.</summary>
    public JsonNode? LastResult { get; private set; }
    /// <summary>The job of the run on screen (to resume it, to name it).</summary>
    public string? ActiveJob { get; private set; }
    /// <summary>The footer's status line (Mac `message`).</summary>
    public string Message { get; private set; } = "Listo";
    public bool DiscoveryLoading { get; private set; }
    public string DiscoveryError { get; private set; } = "";
    /// <summary>A card being ejected: its tile and the result's button wait.</summary>
    public string? Ejecting { get; private set; }
    CancellationTokenSource? applying;
    CancellationTokenSource? discovering;
    CancellationTokenSource? reviewing;

    /// <summary>Ingests of this session set aside, by source path (Mac `ingestDrafts`); not kept after closing.</summary>
    public Dictionary<string, ParkedIngest> Parked { get; } = [];

    /// <summary>Projects of the plans reviewed in this session: the project fields offer them first.</summary>
    public List<string> SessionProjects { get; } = [];

    /// <summary>Changes when a project is pinned or unpinned: the project fields read their suggestions again.</summary>
    public int ProjectPicksRevision { get; private set; }

    /// <summary>The window has no Rust engine: the maqueta shows its demo cards and plans, labelled as such.</summary>
    public bool Maqueta => Engine.IsFixture;

    // ----- Destinations for the plan (registered names, as the engine's `archive`/`work` parameters) -----

    /// <summary>Registered archive destination chosen for the plan.</summary>
    public string? Archive { get; set; }
    /// <summary>Registered work destination for the copy for editing; null means none chosen («Sin SSD»).</summary>
    public string? Work { get; set; }
    /// <summary>«Esta vez, continuar sin el SSD»: archive-only is confirmed per operation, never a default.</summary>
    public bool ConfirmArchiveOnly
    {
        get => Draft.ArchiveExceptionConfirmed;
        set => Draft.ArchiveExceptionConfirmed = value;
    }
    /// <summary>Release the card after every required destination is verified. Never for a chosen folder.</summary>
    public bool Cleanup
    {
        get => Draft.Cleanup;
        set => Draft.Cleanup = value;
    }

    /// <summary>The cards to show: the engine's, or the maqueta's demo cards.</summary>
    public IReadOnlyList<SourceCard> Cards => Maqueta ? Snapshot.Cards : LiveCards ?? Snapshot.Cards;

    /// <summary>Registered volumes as the engine read them (the maqueta's demo ones without an engine).</summary>
    public IReadOnlyList<Volume> Volumes => LiveVolumes ?? Snapshot.Volumes;

    /// <summary>Registered destinations online now, by role, as the engine read them.</summary>
    public IReadOnlyList<Volume> OnlineDestinations(VolumeRole role) =>
        (LiveVolumes ?? []).Where(v => v.Role == role && v.Online).ToList();

    public Volume? VolumeNamed(string? name) =>
        name is { Length: > 0 } ? Volumes.FirstOrDefault(v => v.Name == name) : null;

    public bool AnyDestinationOnline => Volumes.Any(v => v.Online && v.Role is VolumeRole.Archive or VolumeRole.Work);

    public bool WorkOnline => VolumeNamed(Work) is { Online: true };

    /// <summary>The mounted card chosen as source (not a folder or Stalker).</summary>
    public SourceCard? SelectedCard => Source is { Folder: false } card && Draft.SourceKind == "card" ? card : null;

    /// <summary>The registered work disk that already holds the chosen folder: only the backup applies.</summary>
    public Volume? SourceWorkVolume => Draft.Source.Length == 0 ? null
        : Volumes.FirstOrDefault(v => v.Role == VolumeRole.Work && v.Root.Length > 0 && IngestDraft.OnDisk(Draft.Source, v.Root));

    public bool ContentLoaded => Maqueta ? Source is not null : Draft.ContentLoaded(Archive);

    void ChooseDefaultDestinations()
    {
        var archives = Volumes.Where(v => v.Role == VolumeRole.Archive).ToList();
        if (Archive is null || archives.All(v => v.Name != Archive))
            Archive = (archives.FirstOrDefault(v => v.Online) ?? archives.FirstOrDefault())?.Name;
        var works = Volumes.Where(v => v.Role == VolumeRole.Work).ToList();
        if (Work is not null && works.All(v => v.Name != Work)) Work = null;
        if (Work is null && !defaultsRead) Work = (works.FirstOrDefault(v => v.Online) ?? works.FirstOrDefault())?.Name;
    }

    public async Task StartAsync()
    {
        // The Rust engine next to the app (or NUUN_ENGINE_BIN); without it, or with --maqueta, the maqueta, which the
        // window labels as such. The engine answers what it has ported; the maqueta answers the rest.
        if (!Program.RequestedMaqueta && EngineProcess.FindRustEngine() is { } rust)
        {
            try
            {
                // QA keeps the catalog under its own root; otherwise the engine's default (%LOCALAPPDATA%/n-creator-utils/media).
                var state = Environment.GetEnvironmentVariable("NUUN_QA_ROOT") is { Length: > 0 } qa ? Path.Combine(qa, "state") : null;
                var (process, connection) = EngineProcess.StartRust(rust, state);
                RustBinary = rust;
                StateDirectory = state;
                // Writes (plan_document, apply, resume) each run in their own `rpc` worker of the same binary and catalog.
                Engine = new MethodByMethodEngine(new RpcEngine(connection, new ProcessOwner(process), new EngineWorker(rust, state)),
                    new FixtureEngine());
                var live = new LiveEngineCalls(connection, rust, state);
                // A write from a view (a profile, a disk) changes what the window shows: read again.
                live.Wrote += method => dispatcher.TryEnqueue(() => _ = RefreshAsync());
                Calls = live;
            }
            catch (Exception error) when (error is EngineFailure or System.ComponentModel.Win32Exception)
            {
                Report($"Motor de Rust no disponible, se usa la maqueta: {error.Message}");
            }
        }
        await RefreshAsync();
        if (Maqueta)
        {
            // The maqueta starts on its demo card and project, labelled as such.
            if (Source is null && Snapshot.Cards.FirstOrDefault() is { } demo) UseSource(demo, "card");
            if (Draft.Project.Length == 0) Draft.Project = "proyecto-demo";
        }
        else await ReadDefaultsAsync();
        // A card connected or removed reads the cards again; with a destination online it may open the importer.
        CardWatcher.Start(this, dispatcher);
    }

    bool defaultsRead;

    /// <summary>The batch's last choices (`defaults`): profile, place and destinations; a new card never inherits the project.</summary>
    async Task ReadDefaultsAsync()
    {
        if (!Calls.IsLive) return;
        try
        {
            var values = await Calls.ReadAsync("defaults");
            LastProject = J.S(values, "project");
            if (Draft.Profile.Length == 0) Draft.Profile = J.S(values, "profile");
            if (Draft.Country.Length == 0) Draft.Country = J.S(values, "country");
            if (Draft.City.Length == 0) Draft.City = J.S(values, "city");
            if (VolumeNamed(J.S(values, "archive")) is { Role: VolumeRole.Archive } archive) Archive = archive.Name;
            var work = J.S(values, "work");
            if (VolumeNamed(work) is { Role: VolumeRole.Work } disk) Work = disk.Name;
            defaultsRead = true;
            ChooseDefaultDestinations();
            IngestChange();
        }
        catch (EngineFailure) { }
    }

    /// <summary>The project of the last ingest, offered as «Último proyecto» (never filled in silently).</summary>
    public string LastProject { get; private set; } = "";

    public async Task RefreshAsync()
    {
        try
        {
            Snapshot = await Engine.SnapshotAsync();
            Recipe = await Engine.RecipeAsync();
            if (Engine is MethodByMethodEngine mixed)
            {
                LiveVolumes = await mixed.PrimaryOnlyAsync(e => e.VolumesAsync());
                LiveCards = await mixed.PrimaryOnlyAsync(e => e.SourceCardsAsync());
            }
            ChooseDefaultDestinations();
            // The chosen card read again (its identity, its hint), without choosing it again.
            if (Source is { Folder: false } chosen && Cards.FirstOrDefault(c => c.Path == chosen.Path) is { } fresh) Source = fresh;
            Changed(nameof(Snapshot));
            if (Calls.IsLive) { _ = LoadCapturesAsync(); _ = MissionsChangedAsync(); }
        }
        catch (EngineFailure failure) { Report(failure.Message); }
    }

    public void Report(string message) { Error = message; Changed(nameof(Error)); }
    public void ClearError() { Error = null; Changed(nameof(Error)); }

    // ----- Stalker (capture_overview) -----

    /// <summary>Stalker sessions finished and waiting for a backup, as `capture_overview` lists them.</summary>
    public IReadOnlyList<JsonNode?> PendingCaptures { get; private set; } = [];
    /// <summary>Stalker library folders this PC has.</summary>
    public IReadOnlyList<string> CaptureRoots { get; private set; } = [];
    public string CaptureError { get; private set; } = "";

    async Task LoadCapturesAsync()
    {
        try
        {
            var data = await Calls.ReadAsync("capture_overview", new JsonObject { ["override"] = Snapshot.Integrations.CaptureOverride });
            PendingCaptures = J.Arr(data, "pending");
            CaptureRoots = J.Strings(data, "roots");
            CaptureError = string.Join("\n", J.Strings(data, "errors"));
            IngestChange();
        }
        catch (EngineFailure failure) { CaptureError = EngineWrites.Explain(failure); }
    }

    public int PendingSessions(string root) => PendingCaptures.Count(c => J.S(c, "root") == root);

    /// <summary>Folders with something to back up; each one is still its own reviewed plan.</summary>
    public IReadOnlyList<string> PendingCaptureRoots => CaptureRoots.Where(r => PendingSessions(r) > 0).ToList();

    /// <summary>One Stalker tile, only with something to back up (or while it is the source).</summary>
    public bool ShowsStalkerSource => CaptureRoots.Count > 0
        && (PendingCaptures.Count > 0 || (Draft.SourceKind == "stalker" && CaptureRoots.Contains(Draft.Source)));

    /// <summary>Names this window is working with: plans reviewed here, drafts set aside and Stalker sessions waiting.</summary>
    public IReadOnlyList<string> ContextProjectNames
    {
        get
        {
            var pending = PendingCaptures.Select(c => J.S(c, "tag", "name") is { Length: > 0 } tag ? tag : J.S(c, "project_hint", "name"));
            var drafts = Parked.Values.SelectMany(p => new[] { p.Draft.Project }.Concat(p.Draft.Units.Select(u => u.Project))).Order(StringComparer.Ordinal);
            return SessionProjects.Concat(drafts).Concat(pending).Where(n => n.Length > 0).Distinct().ToList();
        }
    }

    // ----- Missions (Atlas): the export inbox against the archive's registry, read only -----

    /// <summary>`missions_review` for the chosen archive: exports waiting in Descargas; null without a mission flow.</summary>
    public JsonNode? MissionInbox { get; private set; }

    public bool MissionArchiveOnline => VolumeNamed(Archive) is { Online: true };

    public IReadOnlyList<JsonNode?> PendingMissionExports =>
        J.Arr(MissionInbox, "files").Where(f => J.S(f, "state") != "invalid").ToList();

    async Task MissionsChangedAsync()
    {
        try
        {
            var parameters = new JsonObject();
            if (MissionArchiveOnline && Archive is { } archive) parameters["archive"] = archive;
            MissionInbox = await Calls.ReadAsync("missions_review", parameters);
        }
        catch (EngineFailure) { MissionInbox = null; }
        IngestChange();
    }

    // ----- Choosing the source -----

    /// <summary>A card from Inicio, a tile or a mount: show its content (read only), as the Mac's `previewCard`.</summary>
    public void ChooseSource(SourceCard card)
    {
        if (Busy) return;
        if (card.Folder) { UseSource(card, "card"); return; }
        if (Source?.Path != card.Path || Draft.SourceKind != "card" || (!ContentLoaded && !DiscoveryLoading))
        {
            UseSource(card, "card");
            _ = DiscoverAsync();
        }
        GoTo(IngestStage.Content);
    }

    /// <summary>«Carpeta, tarjeta o disco…»: a mounted card is used as a card; any other folder is backed up and kept.</summary>
    public void UseFolder(string path)
    {
        if (Busy || string.IsNullOrWhiteSpace(path)) return;
        var full = path.Trim();
        if (!Directory.Exists(full)) { Report("Esa carpeta no existe o no está disponible."); return; }
        if (Cards.FirstOrDefault(c => string.Equals(c.Path.TrimEnd('\\'), full.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) is { } card)
        {
            ChooseSource(card);
            return;
        }
        var stalker = HoldsStalkerSessions(full);
        UseSource(SourceCard.FromFolder(full), stalker ? "stalker" : "card");
        if (stalker) Draft.Project = "";
        if (SourceWorkVolume is not null) Draft.SetCopyChoice("none");
        GoTo(IngestStage.Content);
    }

    /// <summary>A source says what it is: a folder of `.stalker` bundles is Stalker.</summary>
    static bool HoldsStalkerSessions(string path)
    {
        if (path.EndsWith(".stalker", StringComparison.OrdinalIgnoreCase)) return true;
        try { return Directory.EnumerateFileSystemEntries(path).Any(n => n.EndsWith(".stalker", StringComparison.OrdinalIgnoreCase)); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>The Stalker tile: the first folder with pending sessions, read for its sessions.</summary>
    public void SelectStalker(string? root = null)
    {
        if (Busy || !ShowsStalkerSource) return;
        var chosen = root ?? PendingCaptureRoots.FirstOrDefault() ?? CaptureRoots.FirstOrDefault();
        if (chosen is null) return;
        if (Draft.SourceKind != "stalker" || Draft.Source != chosen)
        {
            UseSource(SourceCard.FromFolder(chosen), "stalker");
            Draft.Project = "";
        }
        GoTo(IngestStage.Content);
    }

    /// <summary>Starts a draft for <paramref name="card"/>, setting the current one aside if it has something.</summary>
    void UseSource(SourceCard card, string kind)
    {
        ParkDraft();
        Parked.Remove(card.Path);
        discovering?.Cancel();
        DiscoveryLoading = false;
        DiscoveryError = "";
        var previous = Draft;
        Draft = new IngestDraft
        {
            Source = card.Path, SourceKind = kind, Profile = previous.Profile, Country = previous.Country, City = previous.City,
            DeferWork = previous.DeferWork,
        };
        var handycam = IngestText.HandycamModel(card.Hint) is not null;
        Draft.Cleanup = kind == "card" && !card.Folder && !handycam;
        if (handycam) Draft.SetCopyChoice("none");
        Source = card;
        Plan = null;
        ResetOutcome();
        Stage = IngestStage.Source;
        Changed(nameof(Source));
        Changed(nameof(Step));
        IngestChange();
    }

    void ParkDraft()
    {
        if (Busy || LastResult is not null || Source is null || Draft.Source.Length == 0) return;
        if (Draft.Units.Count == 0 && Draft.Project.Length == 0 && Plan is null) return;
        Parked[Draft.Source] = new(Draft, Source, Plan);
    }

    /// <summary>«Retomar otro ingreso de esta sesión».</summary>
    public void RestoreDraft(string path)
    {
        if (Busy || !Parked.Remove(path, out var saved)) return;
        ParkDraft();
        Draft = saved.Draft;
        Source = saved.Source;
        Plan = saved.Plan;
        ResetOutcome();
        Stage = IngestStage.Content;
        Changed(nameof(Source));
        Changed(nameof(Step));
        IngestChange();
        if (!ContentLoaded) _ = DiscoverAsync();
    }

    void ResetOutcome()
    {
        LastResult = null; ActiveJob = null; PausedJob = null; Progress = null;
        Draft.ClearFilters();
        Message = "Listo";
    }

    /// <summary>
    /// Reads the chosen source's contents with `discover` (read only, one `rpc`). Choosing a source in Ajustes'
    /// «Inspeccionar automáticamente» or by a click reads it; the maqueta has nothing to read.
    /// </summary>
    public async Task DiscoverAsync()
    {
        if (Source is null || !Calls.IsLive || Busy || Draft.Source.Length == 0) return;
        discovering?.Cancel();
        var cancellation = new CancellationTokenSource();
        discovering = cancellation;
        var key = Draft.SourceKey(Archive);
        Draft.LoadedKey = "";
        DiscoveryLoading = true;
        DiscoveryError = "";
        IngestChange();
        try
        {
            var parameters = new JsonObject { ["source"] = Draft.Source, ["source_kind"] = Draft.SourceKind };
            if (Archive is { } archive) parameters["archive"] = archive;
            var data = await Calls.ReadAsync("discover", parameters, cancellation.Token);
            if (cancellation.IsCancellationRequested || Draft.SourceKey(Archive) != key) return;
            Message = Draft.Load(data, Archive, SelectedCard?.Hint is { } hint ? IngestText.CardKind(hint) : null);
            Plan = null;
            if (focusAfterInspection == Draft.Source)
            {
                focusAfterInspection = null;
                if (!Draft.ProjectIsReady) RequestInput();
            }
        }
        catch (EngineFailure failure)
        {
            if (!cancellation.IsCancellationRequested && Draft.SourceKey(Archive) == key) DiscoveryError = EngineWrites.Explain(failure);
        }
        catch (OperationCanceledException) { }
        finally
        {
            if (discovering == cancellation)
            {
                discovering = null;
                DiscoveryLoading = false;
            }
            cancellation.Dispose();
            IngestChange();
        }
    }

    string? focusAfterInspection;

    void RequestInput() => Changed(IngestInputRequested);

    // ----- Choices that change the plan -----

    /// <summary>A plan no longer describes the draft: it goes, and the footer says so (Mac `invalidatePlan`).</summary>
    public void InvalidatePlan()
    {
        if (Plan is null) return;
        Plan = null;
        if (!Busy) Message = "Cambios pendientes · revisa el plan de nuevo";
    }

    /// <summary>Choosing destinations or options invalidates a reviewed plan, like choosing another source.</summary>
    public void ChangePlanOptions(Action change)
    {
        if (Busy) return;
        change();
        InvalidatePlan();
        IngestChange();
        if (Stage is IngestStage.Destinations or IngestStage.Review) ScheduleReview();
    }

    /// <summary>A change in Contenido (an assignment, a discard, a mark): no rebuild, the view updates its part.</summary>
    public void ChangeUnits(Action<IngestDraft> change)
    {
        if (Busy) return;
        change(Draft);
        InvalidatePlan();
    }

    public void SetCopyChoice(string choice) => ChangePlanOptions(() =>
    {
        Draft.SetCopyChoice(choice);
        if (choice == "some") GoTo(IngestStage.Content);
    });

    public void SelectProfile(string id)
    {
        ChangePlanOptions(() =>
        {
            Draft.Profile = id;
            if (Snapshot.Profiles.FirstOrDefault(p => p.Id == id) is { } profile)
            {
                if (VolumeNamed(profile.Work) is { Role: VolumeRole.Work } work) Work = work.Name;
                if (VolumeNamed(profile.Archive) is { Role: VolumeRole.Archive } archive) Archive = archive.Name;
            }
        });
    }

    /// <summary>The ID stays in folders and receipts; people read the name they gave it.</summary>
    public string ProfileName(string id)
    {
        var name = Snapshot.Profiles.FirstOrDefault(p => p.Id == id)?.Name ?? "";
        return name.Length == 0 ? (id.Length == 0 ? "Sin perfil" : id) : name;
    }

    // ----- Steps -----

    public bool ProjectIsReady => Maqueta ? Draft.Project.Trim().Length > 0 : Draft.ProjectIsReady;

    public bool WaitsForMissionExport => Draft.WaitsForMissionExport(Archive);

    public IReadOnlyList<string> PlanBlockers => Maqueta
        ? (Source is null ? (string[])["Elige una fuente"] : [])
        : Draft.PlanBlockers(Archive, WaitsForMissionExport);

    public bool CanEnterFlow => Maqueta ? Source is not null : Draft.CanEnterFlow(Archive);

    /// <summary>The planner may be asked: nothing blocks, and an SSD that is not here was confirmed for this time.</summary>
    public bool CanPrepare
    {
        get
        {
            if (Maqueta) return Source is not null;
            var offlineWork = !Draft.NoWork && !WorkOnline;
            return CanEnterFlow && PlanBlockers.Count == 0 && (!offlineWork || Draft.ArchiveExceptionConfirmed);
        }
    }

    /// <summary>The same availability drives the footer's primary button and its shortcut.</summary>
    public bool CanAdvance
    {
        get
        {
            if (Busy || DiscoveryLoading) return false;
            return Stage switch
            {
                IngestStage.Source or IngestStage.Content => CanEnterFlow,
                IngestStage.Destinations or IngestStage.Review => Plan is null ? CanPrepare : true,
                _ => false,
            };
        }
    }

    /// <summary>Done marks on the step bar (Mac `StepBar.done`).</summary>
    public bool StepDone(IngestStep step) => step switch
    {
        IngestStep.Entry => Source is not null && ProjectIsReady,
        IngestStep.Flow => Plan is not null,
        _ => LastResult is not null,
    };

    /// <summary>Moves to a stage (Mac `goToStep`). Contenido reads the source if it was not read yet.</summary>
    public void GoTo(IngestStage stage)
    {
        if (Busy && stage != IngestStage.Run) return;
        if (stage == IngestStage.Run && Progress is null && LastResult is null) return;
        var before = Step;
        Stage = stage;
        if (stage == IngestStage.Content && Source is not null && !ContentLoaded && !DiscoveryLoading) _ = DiscoverAsync();
        if (stage is IngestStage.Destinations or IngestStage.Review && Plan is null) ScheduleReview();
        if (Step != before) Changed(nameof(Step));
        IngestChange();
    }

    /// <summary>The pills and the shortcuts: Entrada, Flujo or Resultado.</summary>
    public void Go(IngestStep step)
    {
        switch (step)
        {
            case IngestStep.Entry: GoTo(Source is null ? IngestStage.Source : IngestStage.Content); break;
            case IngestStep.Flow:
                if (!CanEnterFlow) { Next(); return; }
                GoTo(Plan is null ? IngestStage.Destinations : IngestStage.Review);
                break;
            default: GoTo(IngestStage.Run); break;
        }
    }

    /// <summary>
    /// The footer's primary action before the plan exists (Mac `nextStep`): read the source, ask for what is missing,
    /// go to Flujo, or prepare the plan. Running the reviewed plan asks for confirmation in the view first.
    /// </summary>
    public void Next()
    {
        if (Busy || DiscoveryLoading) return;
        if (Stage == IngestStage.Run) { NewIngest(); return; }
        if (!CanAdvance)
        {
            if (Source is not null && !ContentLoaded) { _ = DiscoverAsync(); return; }
            if (Source is null || !ProjectIsReady || Draft.Units.Any(u => u.NeedsCameraReview))
            {
                if (Stage is IngestStage.Destinations or IngestStage.Review) GoTo(IngestStage.Content);
                RequestInput();
            }
            else if (PlanBlockers.FirstOrDefault() is { } blocker) Message = blocker;
            else if (!Draft.NoWork && !WorkOnline && !Draft.ArchiveExceptionConfirmed)
                Message = "Confirma aquí continuar sin el SSD para esta operación";
            IngestChange();
            return;
        }
        switch (Stage)
        {
            case IngestStage.Source or IngestStage.Content: GoTo(IngestStage.Destinations); break;
            case IngestStage.Destinations or IngestStage.Review when Plan is null: _ = ReviewAsync(); break;
        }
    }

    /// <summary>«Atrás» from Flujo, «Cerrar» from Entrada: the secondary action (Mac `ingestControllerStep(.secondary)`).</summary>
    public void Back()
    {
        if (Busy) return;
        if (Stage is IngestStage.Destinations or IngestStage.Review) GoTo(IngestStage.Content);
        else if (Stage == IngestStage.Run) GoTo(IngestStage.Review);
    }

    /// <summary>In Flujo the plan is prepared when the draft is ready, a moment after the last change (Mac `flowReviewKey`).</summary>
    public void ScheduleReview()
    {
        reviewing?.Cancel();
        if (Maqueta || Busy) return;
        var cancellation = new CancellationTokenSource();
        reviewing = cancellation;
        _ = Later();

        async Task Later()
        {
            try { await Task.Delay(350, cancellation.Token); }
            catch (OperationCanceledException) { return; }
            if (cancellation.IsCancellationRequested || Plan is not null || Busy) return;
            if (Stage is not (IngestStage.Destinations or IngestStage.Review)) return;
            if (!ContentLoaded && !DiscoveryLoading) { await DiscoverAsync(); return; }
            if (CanPrepare) await ReviewAsync();
        }
    }

    bool planning;

    /// <summary>«Preparar plan»: `plan_document`. Nothing is copied or deleted; the plan is what the button will run.</summary>
    public async Task ReviewAsync()
    {
        if (Source is null || Busy || planning) return;
        if (!Maqueta && Archive is null)
        {
            Report("Registra y conecta un destino de archivo (Biblioteca → Discos) antes de planear.");
            return;
        }
        if (!Maqueta && Draft.SourceKind == "stalker" && (!ContentLoaded || Draft.Units.Count == 0))
        {
            Report("No hay sesiones Stalker terminadas pendientes en esta fuente");
            return;
        }
        PlanRequest request;
        if (Maqueta) request = new PlanRequest(Source, Draft.Project, "MEDIA-DEMO", "EDICION-DEMO", false, null, true);
        else
        {
            string? work = null, pending = null;
            var confirm = false;
            if (Draft.NoWork) confirm = true;
            else if (WorkOnline) work = Work;
            else if (Draft.ArchiveExceptionConfirmed) { confirm = true; pending = Draft.DeferWork ? Work : null; }
            else { Message = "Confirma aquí continuar sin el SSD para esta operación"; IngestChange(); return; }
            request = new PlanRequest(Source, Draft.Project, Archive, work, confirm, pending, Draft.Cleanup && Draft.SourceKind == "card" && !Draft.HandycamArchiveOnly)
            {
                SourceKind = Draft.SourceKind, Profile = Draft.Profile, Country = Draft.Country, City = Draft.City,
                Assignments = Draft.Assignments(),
            };
        }
        planning = true;
        Message = "Preparando plan";
        IngestChange();
        var reviewedKey = Draft.ReviewKey(Archive, Work);
        try
        {
            // Stalker: each session keeps its project; the tags are written before planning, as on Mac.
            if (!Maqueta)
                foreach (var tag in Draft.CaptureTags())
                    await Calls.WriteAsync("save_capture_tags", new JsonObject
                    {
                        ["session_ids"] = new JsonArray(tag.Sessions.Select(s => (JsonNode?)JsonValue.Create(s)).ToArray()),
                        ["project"] = tag.Project, ["country"] = tag.Country,
                    });
            var plan = await Engine.PlanAsync(request);
            // A change while the engine planned makes this plan describe something else.
            if (Draft.ReviewKey(Archive, Work) != reviewedKey) { ScheduleReview(); return; }
            Plan = plan;
            foreach (var project in J.Arr(plan.Raw, "units").Where(u => !J.B(u, "support")).Select(u => J.S(u, "project")))
                if (project.Length > 0 && !SessionProjects.Contains(project)) SessionProjects.Add(project);
            ClearError();
            Message = "Plan listo para revisar; no se ha copiado ni borrado media";
            var before = Step;
            Stage = IngestStage.Review;
            if (Step != before) Changed(nameof(Step));
        }
        catch (EngineFailure failure) { Report(EngineWrites.Explain(failure)); Message = "No se preparó el plan"; }
        finally
        {
            planning = false;
            IngestChange();
        }
    }

    public bool Planning => planning;

    // ----- Copiar -----

    public Task ApplyAsync() => Plan is { } plan ? RunAsync(plan.Id, plan.Files, (p, c) => Engine.ApplyAsync(plan, p, c), true) : Task.CompletedTask;

    /// <summary>Continues a paused or interrupted job from its journal; the copies already verified are not read again.</summary>
    public Task ResumeAsync(string jobId) => RunAsync(jobId, 0, (p, c) => Engine.ResumeAsync(jobId, p, c), false);

    async Task RunAsync(string jobId, int files, Func<IProgress<ActionProgress>, CancellationToken, Task> run, bool applying)
    {
        if (Busy) return;
        reviewing?.Cancel();
        Busy = true;
        PausedJob = null;
        LastResult = null;
        ActiveJob = jobId;
        ClearError();
        var cancellation = new CancellationTokenSource();
        this.applying = cancellation;
        Progress = new ActionProgress("Preparando", 0, 1, 0, files, null, null, null, [], false);
        Message = applying ? "Copiando y verificando" : "Reanudando job";
        var before = Step;
        Stage = IngestStage.Run;
        if (Step != before) Changed(nameof(Step));
        Changed(nameof(Busy));
        IngestChange();
        var shell = CardWatcher.Shell;
        if (shell is not null) TaskbarProgress.Set(shell, 0);
        var finished = false;
        ActionProgress Stopped(string verb) =>
            (Progress ?? new ActionProgress("", 0, 1, 0, 0, null, null, null, [], false)) with { Verb = verb, Finished = true };
        var outcome = "";
        try
        {
            // Progress<T> posts to the UI thread: a late poll never replaces the final report.
            await run(new Progress<ActionProgress>(p =>
            {
                if (finished && !p.Finished) return;
                // While pausing, the copy in hand still advances: keep saying what was asked.
                var shown = !p.Finished && cancellation.IsCancellationRequested ? p with { Verb = "Pausando en un punto recuperable…" } : p;
                Progress = shown;
                if (!p.Finished && p.Job is { } job) Message = Jobs.ProgressLabel(job);
                if (shell is not null && !p.Finished) TaskbarProgress.Set(shell, shown.Fraction);
                Changed(nameof(Progress));
            }), cancellation.Token);
            finished = true;
            LastResult = Maqueta ? new JsonObject { ["state"] = "completed", ["id"] = jobId } : Progress?.Job;
            Message = LastResult is { } result ? Jobs.Label(result) : "Listo";
            outcome = "done";
            if (!Maqueta)
            {
                Plan = null;
                Draft.LoadedKey = "";
                await SaveDefaultsAsync();
            }
        }
        catch (EngineFailure failure) when (failure.Code == "cancelled")
        {
            finished = true;
            PausedJob = jobId;
            Progress = Stopped("En pausa: lo copiado queda verificado, nada se limpió");
            Message = "En pausa; se puede reanudar";
            outcome = "paused";
        }
        catch (OperationCanceledException)
        {
            // Only the maqueta cancels by token: it never wrote anything.
            finished = true;
            Progress = Stopped("Cancelado (maqueta): nada se copió ni se limpió");
            Message = "Cancelado";
            outcome = "paused";
        }
        catch (EngineFailure failure)
        {
            finished = true;
            if (!Maqueta) PausedJob = jobId;
            Progress = Stopped("Se detuvo: nada se limpió sin verificar");
            Message = "La operación se detuvo";
            Report(EngineWrites.Explain(failure));
            outcome = "failed:" + EngineWrites.Explain(failure);
        }
        finally
        {
            Busy = false;
            this.applying = null;
            cancellation.Dispose();
            if (shell is not null) TaskbarProgress.Set(shell, null);
            Changed(nameof(Progress));
            Changed(nameof(Busy));
            IngestChange();
        }
        Announce(outcome);
        if (!Maqueta) await RefreshAsync();
    }

    /// <summary>The system notice and the sound of a run that ended (Mac: avisos and gesture sounds).</summary>
    void Announce(string outcome)
    {
        var place = Source?.Name ?? "Ingreso";
        if (outcome == "done")
        {
            Sounds.Play(SoundCue.JobSucceeded);
            Notifier.Show("Respaldo verificado", $"{place} · {Message}", "ingest:result");
        }
        else if (outcome == "paused")
            Notifier.Show("Ingreso en pausa", $"{place} · lo copiado queda verificado y se puede reanudar", "library:activity");
        else if (outcome.StartsWith("failed:", StringComparison.Ordinal))
        {
            Sounds.Play(SoundCue.JobFailed);
            Notifier.Show("El ingreso se detuvo", $"{place} · {outcome["failed:".Length..]}", "ingest:result");
        }
    }

    /// <summary>The batch's choices for the next ingest (`defaults`); the project is offered, never filled in.</summary>
    async Task SaveDefaultsAsync()
    {
        LastProject = Draft.Project;
        try
        {
            await Calls.WriteAsync("defaults", new JsonObject
            {
                ["project"] = Draft.Project, ["profile"] = Draft.Profile, ["country"] = Draft.Country, ["city"] = Draft.City,
                ["archive"] = Archive ?? "", ["work"] = Work ?? "",
            });
        }
        catch (EngineFailure) { }
    }

    /// <summary>Asks the engine to pause at the next recoverable point; the copies already verified stay.</summary>
    public void Cancel()
    {
        if (applying is not { IsCancellationRequested: false } running) return;
        running.Cancel();
        if (Progress is { } p) { Progress = p with { Verb = "Pausando en un punto recuperable…" }; Changed(nameof(Progress)); }
    }

    /// <summary>«Nueva ingesta»: the result goes, Entrada opens; the receipt and the journal stay in the catalog.</summary>
    public void NewIngest()
    {
        if (Busy) return;
        var previous = Draft;
        Draft = new IngestDraft { Profile = previous.Profile, Country = previous.Country, City = previous.City, DeferWork = previous.DeferWork };
        Source = null;
        Plan = null;
        ResetOutcome();
        Stage = IngestStage.Source;
        if (Maqueta) Draft.Project = "proyecto-demo";
        Changed(nameof(Source));
        Changed(nameof(Step));
        IngestChange();
    }

    // ----- The card: eject and the Sony follow-up -----

    /// <summary>«Expulsar SD de forma segura» (`eject_card` with the identity the engine read).</summary>
    public async Task EjectAsync(SourceCard card)
    {
        if (Busy || Ejecting is not null || (DiscoveryLoading && card.Path == Source?.Path)) return;
        if (Maqueta) { Report("Maqueta: expulsar necesita el motor de Rust junto a la app."); return; }
        if (card.Identity is null) { Report("El motor no leyó la identidad de esta tarjeta; vuelve a conectarla."); return; }
        Ejecting = card.Path;
        IngestChange();
        var error = await OperateAsync("Expulsando SD", async () =>
        {
            await Calls.WriteAsync("eject_card", new JsonObject { ["source"] = card.Path, ["identity"] = card.Identity.DeepClone() });
        });
        Ejecting = null;
        if (error is null)
        {
            if (Source?.Path == card.Path && !Busy)
            {
                var result = LastResult;
                Source = null;
                Draft = new IngestDraft { Profile = Draft.Profile, Country = Draft.Country, City = Draft.City, DeferWork = Draft.DeferWork };
                // The receipt stays on screen after ejecting (ingest-flow-v1 «Salida de Resultado»).
                LastResult = result;
                Changed(nameof(Source));
            }
            Message = "SD expulsada · puedes retirarla";
            Notify("SD expulsada · puedes retirarla");
        }
        else Report(error);
        IngestChange();
    }

    /// <summary>
    /// Sony cards waiting for the camera's format, when one is connected: the engine observes it
    /// (`reconcile_sony_cleanup`) and closes the job if it was formatted. Nothing is confirmed by the window.
    /// </summary>
    public async Task ReconcileSonyAsync()
    {
        if (!Calls.IsLive || Busy) return;
        try
        {
            var jobs = J.Arr(await Calls.ReadAsync("jobs"));
            var pending = jobs.Where(j => (J.S(j, "state") == "camera_action_required" || J.B(j, "sony_removal_recorded"))
                    && Jobs.CleanupProfile(j) == "sony_clips_then_format")
                .Select(j => J.S(j, "source_volume_uuid")).Where(u => u.Length > 0).ToHashSet();
            foreach (var card in Cards.Where(c => c.Identity is not null && pending.Contains(J.S(c.Identity, "volume_uuid"))))
            {
                try
                {
                    var result = await Calls.WriteAsync("reconcile_sony_cleanup", new JsonObject
                    {
                        ["source"] = card.Path, ["identity"] = card.Identity!.DeepClone(),
                    });
                    if (LastResult is JsonObject last && J.At(result, "checked", J.S(last, "id")) is { } observation)
                    {
                        var updated = (JsonObject)last.DeepClone();
                        updated["sony_card_check"] = observation.DeepClone();
                        if (J.S(observation) == "ready") updated["state"] = "completed";
                        LastResult = updated;
                        Message = Jobs.Label(updated);
                        IngestChange();
                    }
                }
                catch (EngineFailure) { } // Unplugged or busy: the job keeps its state.
            }
        }
        catch (EngineFailure) { }
    }

    /// <summary>
    /// A card was connected or removed (<see cref="CardWatcher"/>): read the cards again and, with a registered
    /// destination online and Ajustes → Ingreso asking for it, open the compact importer on the new card (Mac
    /// `mountChanged`). Nothing is copied or cleaned; the engine revalidates the card before any plan.
    /// </summary>
    public async Task MountChangedAsync(string? arrival)
    {
        var before = Cards.Select(c => c.Path).ToHashSet(StringComparer.OrdinalIgnoreCase);
        await RefreshAsync();
        if (Maqueta) return;
        // No registered destination online: mounts stay silent (no importer, no content read).
        if (!AnyDestinationOnline) return;
        var card = Cards.FirstOrDefault(c => arrival is not null && string.Equals(c.Path.TrimEnd('\\'), arrival.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
            ?? Cards.FirstOrDefault(c => !before.Contains(c.Path));
        if (card is not null && notified.Add(card.Path))
        {
            Notifier.Show(card.HasHint ? $"{IngestText.CardKind(card.Hint)} · {card.Name}" : "Tarjeta detectada",
                card.HasHint ? IngestText.CardRecommendation(card.Hint) : "Abre nüün para revisar el plan", "ingest:source");
            if (CanSwitchQuickImporter && AppPreferences.ShowQuickImporter)
            {
                UseSource(card, "card");
                // A DJI card is read to surface its missions; others only with «Inspeccionar automáticamente».
                if (card.HasHint && (card.Family == "dji" || AppPreferences.AutoInspect))
                {
                    focusAfterInspection = card.Path;
                    GoTo(IngestStage.Content);
                }
                if (CardWatcher.Shell is { } shell)
                {
                    shell.SetMode(WindowMode.Compact);
                    shell.Navigate("ingest");
                    shell.BringToFront();
                    Sounds.Play(SoundCue.WindowOpen);
                }
            }
        }
        notified.IntersectWith(Cards.Select(c => c.Path));
        await ReconcileSonyAsync();
    }

    readonly HashSet<string> notified = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>The importer may take a new card: nothing running and nothing half prepared (Mac `canSwitchQuickImporter`).</summary>
    bool CanSwitchQuickImporter => !Busy && (Source is null || LastResult is not null
        || (Plan is null && Draft.Units.Count == 0 && !DiscoveryLoading && Draft.Project.Trim().Length == 0));

    // ----- Projects: suggestions, pins and the engine's name -----

    /// <summary>
    /// The same ranking in every project field (`project_picks`, kept by the reader). Without it (the maqueta, an
    /// older engine) a plain filter over the snapshot's projects keeps the field usable.
    /// </summary>
    public async Task<ProjectPicks> ProjectPicksAsync(string query, IReadOnlyList<string> prefer, int limit, CancellationToken cancellation = default)
    {
        if (Calls.IsLive)
        {
            try { return ProjectPicks.Parse(await Calls.ReadAsync("project_picks", ProjectPicks.Parameters(query, prefer, limit), cancellation)); }
            catch (EngineFailure) { }
        }
        var wanted = ProjectPicks.Fold(query);
        var open = Snapshot.Projects.Where(p => p.Stage != "finished").Select(p => p.Name).Where(n => n.Length > 0);
        var found = prefer.Concat(open).Where(n => n.Length > 0).Distinct()
            .Where(n => wanted.Length == 0 || ProjectPicks.Fold(n).Contains(wanted, StringComparison.Ordinal))
            .Take(limit).Select(n => new ProjectPick("draft:" + n, n, false, "", !open.Contains(n), false, [], false)).ToList();
        return new(found, wanted.Length > 0 && found.Any(p => ProjectPicks.Fold(p.Project) == wanted));
    }

    /// <summary>Pinned projects stay first in every project field (`pin_project`, a catalog write).</summary>
    public async Task<bool> PinProjectAsync(string key, bool pinned)
    {
        if (key.Length == 0 || !Calls.IsLive) return false;
        try
        {
            await Calls.WriteAsync("pin_project", new JsonObject { ["key"] = key, ["pinned"] = pinned });
            ProjectPicksRevision++;
            Notify(pinned ? "Fijado: aparecerá primero al escribir un proyecto" : "Ya no está fijado");
            return true;
        }
        catch (EngineFailure failure) { Report(EngineWrites.Explain(failure)); return false; }
    }

    /// <summary>«Se guardará como: …»: the engine's own normalization (`project_preview`), never a second one here.</summary>
    public async Task<string?> ProjectPreviewAsync(string name, CancellationToken cancellation = default)
    {
        if (!Calls.IsLive || name.Trim().Length == 0) return null;
        try { return J.S(await Calls.ReadAsync("project_preview", new JsonObject { ["name"] = name }, cancellation), "name") is { Length: > 0 } saved ? saved : null; }
        catch (EngineFailure) { return null; }
    }
}
