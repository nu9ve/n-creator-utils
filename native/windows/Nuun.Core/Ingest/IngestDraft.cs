using System.Text.Json.Nodes;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.Ingest;

/// <summary>
/// The five steps of the Mac's ingest (`IngestStep`): Fuente y proyecto → Contenido → Destinos → Revisar → Copiar,
/// grouped on the step bar as Entrada (source, content) → Flujo (destinations, review) → Resultado (run).
/// </summary>
public enum IngestStage { Source, Content, Destinations, Review, Run }

/// <summary>
/// What the person is preparing for one source: the source, the batch's project and profile, the destinations and
/// policy, and the units with their choices (Model.swift ingest state). Pure: it never calls the engine; the window
/// sends <see cref="Assignments"/> with `plan_document` and the planner decides.
/// </summary>
public sealed class IngestDraft
{
    /// <summary>The chosen source folder (a card root, a folder or a Stalker library); empty before choosing.</summary>
    public string Source { get; set; } = "";
    /// <summary>card | stalker (the engine's `source_kind`).</summary>
    public string SourceKind { get; set; } = "card";
    public string Project { get; set; } = "";
    public string Profile { get; set; } = "";
    public string Country { get; set; } = "";
    public string City { get; set; } = "";
    public bool Cleanup { get; set; } = true;
    /// <summary>Without the SSD online, leave the editing copy pending (delivered later from the archive).</summary>
    public bool DeferWork { get; set; } = true;
    /// <summary>«Esta vez, continuar sin el SSD»: confirmed for this operation only, never a default.</summary>
    public bool ArchiveExceptionConfirmed { get; set; }
    /// <summary>The engine said the source is a Handycam HDD: the MPGs convert and the card is never cleaned.</summary>
    public bool HandycamHdd { get; set; }
    public List<IngestUnit> Units { get; set; } = [];
    /// <summary>The source key the units were read for; Contenido is loaded while it equals <see cref="SourceKey"/>.</summary>
    public string LoadedKey { get; set; } = "";
    public string TypeFilter { get; set; } = "";
    public string DayFilter { get; set; } = "";
    public string SessionFilter { get; set; } = "";
    public HashSet<string> Selection { get; } = [];
    public string? Anchor { get; set; }
    string? copyChoiceOverride;

    public string SourceKey(string? archive) => $"{Source}|{SourceKind}|{archive}";
    public bool ContentLoaded(string? archive) => Source.Length > 0 && LoadedKey == SourceKey(archive);

    /// <summary>
    /// none · all · some (Mac `copyChoice`): a new source starts with the whole batch, except Insta360, which the
    /// recipe proposes as backup only.
    /// </summary>
    public string CopyChoice => copyChoiceOverride ?? (Units.Any(u => u.IsInsta360) ? "none" : "all");

    /// <summary>Changes the choice; returns true when it changed (the plan is then out of date).</summary>
    public bool SetCopyChoice(string value)
    {
        var previous = CopyChoice;
        copyChoiceOverride = value;
        if (previous == value) return false;
        ArchiveExceptionConfirmed = false;
        return true;
    }

    public void ForgetCopyChoice() => copyChoiceOverride = null;

    public bool HandycamArchiveOnly => HandycamHdd;

    public bool NoWork => CopyChoice == "none" || (CopyChoice == "some" && !Units.Any(u => u.CopyForEditing))
        || (HandycamArchiveOnly && CopyChoice != "some");

    public bool ProposesBackupOnly => HandycamArchiveOnly || Units.Any(u => u.IsInsta360);

    /// <summary>A unit can be marked «+ Edición» unless the whole batch already goes there or the folder lives on it.</summary>
    public bool MarksEditingPerUnit(bool sourceOnWorkDisk) => CopyChoice != "all" && !sourceOnWorkDisk;

    /// <summary>One mark on a thumbnail. Returns true when something changed.</summary>
    public bool ToggleEditingCopy(string id, bool sourceOnWorkDisk)
    {
        var unit = Units.FirstOrDefault(u => u.Id == id);
        if (!MarksEditingPerUnit(sourceOnWorkDisk) || unit is null || !unit.CanCopyForEditing) return false;
        unit.CopyForEditing = !unit.CopyForEditing;
        if (unit.CopyForEditing) { if (CopyChoice == "none") SetCopyChoice("some"); }
        else if (CopyChoice == "some" && ProposesBackupOnly && !Units.Any(u => u.CopyForEditing)) SetCopyChoice("none");
        return true;
    }

    public bool ProjectIsReady
    {
        get
        {
            if (Project.Trim().Length > 0) return true;
            var media = Units.Where(u => !u.IsSupport && !u.IsOther && !u.Discard).ToList();
            return Units.Count > 0 && media.All(u => u.Project.Trim().Length > 0);
        }
    }

    /// <summary>A source that already sits on a registered work disk is its own editing copy.</summary>
    public static bool OnDisk(string source, string root)
    {
        if (source.Length == 0 || root.Length == 0) return false;
        static string Folder(string path) => path.Replace('/', '\\').TrimEnd('\\') + "\\";
        return Folder(source).StartsWith(Folder(root), StringComparison.OrdinalIgnoreCase);
    }

    // ----- Contenido: filters, selection and bulk assignment -----

    /// <summary>The filter chips in the Mac's order: mission chips first, then types.</summary>
    public static IReadOnlyList<(string Key, string Label, string Glyph)> Filters =>
    [
        ("", Loc.T("Principal"), "\uE80A"), ("mission", Loc.T("De misión"), "\uE707"), ("pending_export", Loc.T("Esperan export"), "\uE823"),
        ("no_mission", Loc.T("Sin misión"), "\uE91B"), ("likely_unregistered", Loc.T("Parecen de misión"), "\uE1D3"), ("discarded", Loc.T("Descartadas"), "\uE74D"),
        ("video", Loc.T("Videos"), "\uE714"), ("image", Loc.T("Fotos"), "\uE91B"), ("raw_image", "RAW", "\uE722"), ("audio", Loc.T("Audio"), "\uE8D6"),
        ("drone", Loc.T("Dron"), "\uE709"), ("360", "360°", "\uE7B3"), ("stalker", "Stalker", "\uE7C8"), ("support", Loc.T("Auxiliares"), "\uE8A5"),
        ("other", Loc.T("Otros archivos"), "\uE9CE"), ("dji", Loc.T("DJI sin clasificar"), "\uE897"),
    ];

    static readonly HashSet<string> MissionFilters = ["mission", "no_mission", "pending_export", "likely_unregistered", "discarded", "dji"];

    public int Count(string key) => key switch
    {
        "" => Units.Count(u => !u.IsSupport),
        "all" => Units.Count,
        "dji" => Units.Count(u => u.NeedsCameraReview),
        "mission" => Units.Count(u => u.MissionState == "matched"),
        "no_mission" => Units.Count(u => u.MissionState == "none"),
        "pending_export" => Units.Count(u => u.MissionState == "pending_export"),
        "likely_unregistered" => Units.Count(u => u.MissionState == "none" && u.MissionLikely),
        "discarded" => Units.Count(u => u.Discard),
        _ => Units.Count(u => u.DisplayCategory == key),
    };

    /// <summary>A chip shows when it has units and says something «Principal» does not (or it is the one chosen).</summary>
    public bool ShowsFilter(string key)
    {
        if (key.Length == 0 || TypeFilter == key) return true;
        var total = Count(key);
        return total > 0 && (MissionFilters.Contains(key) || total != Count(""));
    }

    IEnumerable<IngestUnit> Typed() => TypeFilter switch
    {
        "" => Units.Where(u => !u.IsSupport),
        "all" => Units,
        "dji" => Units.Where(u => u.DetectedCamera.StartsWith("dji", StringComparison.OrdinalIgnoreCase)),
        "mission" => Units.Where(u => u.MissionState == "matched"),
        "no_mission" => Units.Where(u => u.MissionState == "none"),
        "pending_export" => Units.Where(u => u.MissionState == "pending_export"),
        "likely_unregistered" => Units.Where(u => u.MissionState == "none" && u.MissionLikely),
        "discarded" => Units.Where(u => u.Discard),
        var key => Units.Where(u => u.DisplayCategory == key),
    };

    public IReadOnlyList<IngestUnit> VisibleUnits => Typed()
        .Where(u => (DayFilter.Length == 0 || u.CreatedAt.StartsWith(DayFilter, StringComparison.Ordinal))
            && (SessionFilter.Length == 0 || u.MissionPlan == SessionFilter))
        .ToList();

    /// <summary>Capture days present in the source, newest first, with counts.</summary>
    public IReadOnlyList<(string Day, int Count)> UnitDays => Units.Where(u => !u.IsSupport && u.CreatedAt.Length >= 10)
        .GroupBy(u => u.CreatedAt[..10]).Select(g => (g.Key, g.Count())).OrderByDescending(g => g.Key, StringComparer.Ordinal).ToList();

    /// <summary>Mission sessions present in the source, with counts.</summary>
    public IReadOnlyList<(string Session, int Count)> UnitSessions => Units.Where(u => u.MissionPlan.Length > 0)
        .GroupBy(u => u.MissionPlan).Select(g => (g.Key, g.Count())).OrderByDescending(g => g.Key, StringComparer.Ordinal).ToList();

    /// <summary>The selection, or every visible unit when nothing is selected.</summary>
    public HashSet<string> TargetIds => Selection.Count == 0 ? VisibleUnits.Select(u => u.Id).ToHashSet() : [.. Selection];

    public void UpdateTargets(Action<IngestUnit> change)
    {
        var ids = TargetIds;
        foreach (var unit in Units.Where(u => ids.Contains(u.Id))) change(unit);
    }

    /// <summary>Click selects one (again: none); Ctrl adds or removes; Shift extends from the last click.</summary>
    public void Select(string id, bool extend, bool range)
    {
        var visible = VisibleUnits.ToList();
        var first = Anchor is { } anchor ? visible.FindIndex(u => u.Id == anchor) : -1;
        var last = visible.FindIndex(u => u.Id == id);
        if (range && first >= 0 && last >= 0)
        {
            foreach (var unit in visible.Skip(Math.Min(first, last)).Take(Math.Abs(last - first) + 1)) Selection.Add(unit.Id);
            return;
        }
        if (extend) { if (!Selection.Remove(id)) Selection.Add(id); }
        else
        {
            var only = Selection.Count == 1 && Selection.Contains(id);
            Selection.Clear();
            if (!only) Selection.Add(id);
        }
        Anchor = id;
    }

    public void ClearFilters()
    {
        TypeFilter = ""; DayFilter = ""; SessionFilter = "";
        Selection.Clear(); Anchor = null;
    }

    /// <summary>Full path of a unit's file inside the source.</summary>
    public string FullPath(string relative) =>
        Path.IsPathRooted(relative) ? relative : Path.Combine(Source, relative.Replace('/', Path.DirectorySeparatorChar));

    public string? PreviewFile(IngestUnit unit) => unit.PreviewPath is { } path ? FullPath(path) : null;

    // ----- The plan -----

    /// <summary>What still blocks «Preparar plan», in the Mac's words; empty when the planner may be asked.</summary>
    public IReadOnlyList<string> PlanBlockers(string? archive, bool waitsForMissionExport)
    {
        if (Source.Length == 0) return [Loc.T("Elige una fuente")];
        if (!ContentLoaded(archive)) return [Loc.T("Inspeccionar")];
        var reasons = new List<string>();
        if (!ProjectIsReady) reasons.Add(SourceKind == "stalker" ? Loc.T("Nombra el proyecto del lote o de cada sesión") : Loc.T("Nombra el proyecto"));
        if (string.IsNullOrEmpty(archive)) reasons.Add(Loc.T("Elige un disco de respaldo"));
        if (CopyChoice == "some" && !Units.Any(u => u.CopyForEditing)) reasons.Add(Loc.T("Marca qué copiar al SSD o elige «Ninguno»"));
        if (Units.Any(u => u.NeedsCameraReview)) reasons.Add(Loc.T("Clasifica los archivos DJI"));
        if (waitsForMissionExport) reasons.Add(Loc.T("Hay fotos que esperan el export de misión"));
        return reasons;
    }

    public bool WaitsForMissionExport(string? archive) =>
        Cleanup && ContentLoaded(archive) && Units.Any(u => !u.Discard && u.MissionState == "pending_export");

    public bool CanEnterFlow(string? archive) =>
        Source.Length > 0 && ContentLoaded(archive) && ProjectIsReady && !Units.Any(u => u.NeedsCameraReview);

    /// <summary>Per-path choices for `plan_document` (planner.rs `assignments`).</summary>
    public JsonObject Assignments()
    {
        var assignments = new JsonObject();
        var choice = CopyChoice;
        foreach (var unit in Units)
        {
            if (unit.Assignment(choice) is not { } values) continue;
            foreach (var path in unit.Paths) assignments[path] = values.DeepClone();
        }
        return assignments;
    }

    /// <summary>
    /// The Stalker sessions to tag before planning (`save_capture_tags`), grouped by project and country as the Mac
    /// does: each session keeps its own project; the batch's fills the rest.
    /// </summary>
    public IReadOnlyList<(string Project, string Country, IReadOnlyList<string> Sessions)> CaptureTags()
    {
        var tags = new Dictionary<string, (string Project, string Country, List<string> Sessions)>();
        foreach (var unit in Units.Where(u => u.SessionId.Length > 0))
        {
            var title = unit.Project.Length == 0 ? Project : unit.Project;
            var country = unit.Country.Length == 0 ? Country : unit.Country;
            if (title.Trim().Length == 0) continue;
            var key = title + "|" + country;
            if (!tags.TryGetValue(key, out var tag)) tags[key] = tag = (title, country, []);
            tag.Sessions.Add(unit.SessionId);
        }
        return tags.Values.Select(t => (t.Project, t.Country, (IReadOnlyList<string>)t.Sessions)).ToList();
    }

    /// <summary>What changes a plan: a different key means the reviewed plan no longer describes this draft.</summary>
    public string ReviewKey(string? archive, string? work) => string.Join("\n",
        SourceKey(archive), LoadedKey, Project, Profile, Country, City, work ?? "", CopyChoice, Cleanup, DeferWork,
        ArchiveExceptionConfirmed, string.Join(";", Units.Select(u => u.Key)));

    /// <summary>Reads a `discover` answer, keeping the choices already made for the same units.</summary>
    public string Load(JsonNode? data, string? archive, string? cardLabel)
    {
        var existing = Units.GroupBy(u => u.Id).ToDictionary(g => g.Key, g => g.First());
        var handycam = J.B(data, "handycam_hdd");
        if (handycam && !ContentLoaded(archive))
        {
            Cleanup = false;
            SetCopyChoice("none");
        }
        HandycamHdd = handycam;
        Units = J.Arr(data, "units").Select(value => IngestUnit.FromDiscover(value, existing.GetValueOrDefault(J.S(value, "id")), handycam, cardLabel)).ToList();
        var ids = Units.Select(u => u.Id).ToHashSet();
        Selection.IntersectWith(ids);
        LoadedKey = SourceKey(archive);
        return Loc.F("{0} unidades · {1} capturas activas omitidas", Units.Count, J.Arr(data, "skipped").Count);
    }
}
