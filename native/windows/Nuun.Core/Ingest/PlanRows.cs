using System.Text.Json.Nodes;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.Ingest;

/// <summary>What a unit gets on the editing disk (PlanTable.swift `WorkMark`).</summary>
public enum WorkMark { Copy, Existing, Pending, None }

/// <summary>
/// What happens to the unit on the source. Declared in the Mac's order (its raw names sorted), so a group shows the
/// greatest one as there: release, then keep, then format, then discard.
/// </summary>
public enum SourceMark { Discard, Format, Keep, Release }

public sealed record PlanUnitRow(string Id, string Name, string Project, string Group, string Detail, long Bytes, int Files,
    bool Archived, WorkMark Work, SourceMark Source);

public sealed record PlanGroupRow(string Id, int Units, long Bytes, int Archived, int Copies, int Existing, int Pending, SourceMark Source);

/// <summary>
/// The reviewed plan read one row per unit and grouped by destination folder, as the Mac's `PlanRows.make`: built
/// once per plan from the engine's document. The client only presents: every mark comes from the planner.
/// </summary>
public static class PlanRows
{
    public static (IReadOnlyList<PlanUnitRow> Units, IReadOnlyList<PlanGroupRow> Groups) Make(JsonNode? plan)
    {
        var preview = new Dictionary<string, JsonNode?>();
        foreach (var row in J.Arr(plan, "preview"))
        {
            var source = J.S(row, "source");
            preview.TryAdd(source, row);
        }
        var archiveId = J.S(plan, "archive_id");
        var root = J.S(plan, "destinations", archiveId, "root");
        var prefix = J.S(plan, "destinations", archiveId, "prefix");
        var cleanup = J.B(plan, "cleanup");
        var rows = new List<PlanUnitRow>();
        foreach (var unit in J.Arr(plan, "units"))
        {
            var paths = J.Strings(unit, "paths");
            var previews = paths.Where(preview.ContainsKey).Select(p => preview[p]).ToList();
            if (previews.Count == 0) continue;
            var first = previews[0];
            var support = J.B(unit, "support");
            var existing = J.Obj(unit, "work_existing");
            var mission = J.At(unit, "mission");
            var work = previews.Any(p => !J.IsNull(p, "work_path")) ? WorkMark.Copy
                : existing.Count > 0 ? WorkMark.Existing
                : J.S(mission, "state") == "pending_export" || (J.S(plan, "work_delivery_status") == "pending" && !support) ? WorkMark.Pending
                : WorkMark.None;
            var actions = previews.Select(p => J.S(p, "source_action")).ToHashSet();
            var source = actions.Contains("camera_format") ? SourceMark.Format
                : actions.Contains("release_verified") || actions.Contains("release_clipper") ? SourceMark.Release
                : SourceMark.Keep;
            rows.Add(new(J.S(unit, "id"), UnitName(unit, paths), support ? Loc.T("Datos de cámara") : J.S(unit, "project"),
                support ? Loc.T("Datos de cámara") : Folder(J.S(first, "archive_path"), root, prefix),
                previews.Any(p => J.B(p, "conversion")) ? Loc.T("Convertir a MP4") : MissionLabel(mission),
                (long)previews.Sum(p => J.D(p, "bytes")), paths.Count, true, work, source));
        }
        foreach (var item in J.Arr(plan, "discarded"))
        {
            var paths = J.Strings(item, "paths");
            rows.Add(new("discard:" + paths.FirstOrDefault(), UnitName(null, paths), "—",
                cleanup ? Loc.T("Descartadas · se borran sin copia") : Loc.T("Descartadas · se quedan en el origen"), "",
                (long)J.D(item, "bytes"), paths.Count, false, WorkMark.None, cleanup ? SourceMark.Discard : SourceMark.Keep));
        }
        foreach (var (path, bytes) in J.Obj(plan, "retained").OrderBy(p => p.Key, StringComparer.Ordinal))
            rows.Add(new("retained:" + path, path, "—", Loc.T("Se quedan en la SD"), "", (long)J.D(bytes), 1, false, WorkMark.None, SourceMark.Keep));
        if (J.S(plan, "handycam") == "history")
            foreach (var path in J.Strings(plan, "already_archived"))
                rows.Add(new("duplicate:" + path, path, "—", Loc.T("Duplicados exactos"), "", 0, 1, false, WorkMark.None, SourceMark.Keep));

        var groups = rows.GroupBy(r => r.Group).Select(g => new PlanGroupRow(g.Key, g.Count(), g.Sum(r => r.Bytes),
            g.Count(r => r.Archived), g.Count(r => r.Work == WorkMark.Copy), g.Count(r => r.Work == WorkMark.Existing),
            g.Count(r => r.Work == WorkMark.Pending), g.Select(r => r.Source).DefaultIfEmpty(SourceMark.Keep).Max()))
            .OrderBy(g => g.Id, StringComparer.Ordinal).ToList();
        return (rows.OrderBy(r => r.Group, StringComparer.Ordinal).ThenBy(r => r.Name, StringComparer.Ordinal).ToList(), groups);
    }

    /// <summary>A Stalker bundle by its name; a clip with sidecars as «stem · MP4+XML»; else the first file.</summary>
    public static string UnitName(JsonNode? unit, IReadOnlyList<string> paths)
    {
        if (J.S(unit, "kind") == "stalker_session") return IngestUnit.FileName(J.S(unit, "bundle").TrimEnd('/', '\\'));
        if (paths.Count == 0) return "";
        var stems = paths.Select(IngestUnit.Stem).Distinct().ToList();
        if (stems.Count != 1) return IngestUnit.FileName(paths[0]);
        var extensions = paths.Select(p => IngestUnit.FileName(p) is var name && name.LastIndexOf('.') is var dot and > 0 ? name[(dot + 1)..].ToUpperInvariant() : "")
            .OrderBy(e => e, StringComparer.Ordinal);
        return stems[0] + " · " + string.Join("+", extensions);
    }

    /// <summary>The destination folder below the archive's prefix, e.g. `dron/misiones/2026/11/26NOV07-…`.</summary>
    public static string Folder(string path, string root, string prefix)
    {
        var normalized = path.Replace('\\', '/');
        var cut = normalized.LastIndexOf('/');
        var folder = cut < 0 ? "" : normalized[..cut];
        var head = root.Replace('\\', '/').TrimEnd('/');
        foreach (var candidate in new[] { head + "/" + prefix.Trim('/') + "/", head + "/" })
        {
            if (folder.StartsWith(candidate, StringComparison.OrdinalIgnoreCase)) return folder[candidate.Length..];
        }
        return folder;
    }

    public static string MissionLabel(JsonNode? mission) => J.S(mission, "state") switch
    {
        "matched" => J.S(mission, "plan_name"),
        "pending_export" => J.B(mission, "likely_mission") ? Loc.T("Falta el export · parece de misión") : Loc.T("Falta el export"),
        "none" => J.B(mission, "likely_mission") ? Loc.T("Sin registro · parece de misión") : Loc.T("Sin misión"),
        _ => "",
    };
}
