using System.Text.Json.Nodes;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.Disks;

/// <summary>
/// Acumulados (docs/features/storage-map.md#acumulados, AccumulationPick.swift): the folders marked by hand in the table.
/// A group of `plan.selections` marks its findings; the person unmarks what they still use or marks others. The review
/// asks the engine for the whole group when the marks are exactly that group, else for `everything` narrowed to the
/// marks (`storage_accumulations_release_plan {selection, ids}`: every id must belong to the selection).
/// </summary>
public static class AccumulationPick
{
    public sealed record Request(string Selection, IReadOnlyList<string>? Ids);

    /// <summary>Only findings the engine sends to the Trash can be marked; `manual` ones are freed from their own tool.</summary>
    public static bool Markable(JsonNode? finding) => J.S(finding, "action") == "trash";

    /// <summary>The ids a group marks: those of `plan.selections` with that id.</summary>
    public static IReadOnlyList<string> GroupIds(JsonNode? plan, string group) =>
        J.Strings(J.Arr(plan, "selections").FirstOrDefault(s => J.S(s, "id") == group), "ids");

    public static Request? For(IReadOnlySet<string> marked, string group, JsonNode? plan)
    {
        if (marked.Count == 0) return null;
        if (group.Length > 0 && GroupIds(plan, group).ToHashSet().SetEquals(marked)) return new(group, null);
        return new("everything", marked.Order(StringComparer.Ordinal).ToList());
    }

    /// <summary>The marks that still name a markable finding of this scan (after a new scan or a release).</summary>
    public static HashSet<string> Kept(IEnumerable<string> marked, IEnumerable<JsonNode?> findings)
    {
        var markable = findings.Where(Markable).Select(f => J.S(f, "id")).ToHashSet();
        return marked.Where(markable.Contains).ToHashSet();
    }

    /// <summary>The engine's «en uso»: the folder, its repo or its project's agents moved in the last <paramref name="days"/> days.</summary>
    public static bool InUse(JsonNode? finding, int days, DateTimeOffset? now = null)
    {
        var cutoff = (now ?? DateTimeOffset.UtcNow).AddDays(-days);
        return new[] { "last_used_at", "repo_activity_at", "agent_activity_at" }
            .Any(key => Timestamps.Parse(J.S(finding, key)) is { } at && at >= cutoff);
    }

    /// <summary>The kind of an accumulation rule (rules.json), for choosing the analysis.</summary>
    public static string KindTitle(string kind) => kind switch
    {
        "rust" => "Rust target/",
        "js-build" => Loc.T("Builds de JS (Next, Turbo)"),
        "node-modules" => "node_modules/",
        "python" => Loc.T("Entornos y cachés de Python"),
        "xcode" => Loc.T("Xcode y SwiftPM"),
        "packaging" => Loc.T("Empaquetado (dist/, build/)"),
        "git" => Loc.T("Objetos de git"),
        "model-cache" => Loc.T("Modelos de ML"),
        "caches" => Loc.T("Cachés de apps"),
        "docker" => "Docker",
        "app-backups" => Loc.T("Respaldos de apps"),
        _ => kind,
    };

    /// <summary>U2: the groups the engine offers to pick at once (`plan.selections`).</summary>
    public static string SelectionTitle(string id) => id switch
    {
        "previous_builds" => Loc.T("Builds anteriores, menos la última"),
        "regenerable_caches" => Loc.T("Cachés que se regeneran"),
        "hidden_downloads" => Loc.T("Descargas grandes en carpetas ocultas"),
        "everything" => Loc.T("Limpiar todo"),
        _ => id,
    };

    public static string SelectionNote(string id, int days) => id switch
    {
        "previous_builds" => Loc.T("En cada carpeta con builds o respaldos, todas menos la más reciente."),
        "regenerable_caches" => Loc.F("Turbo, .next, node_modules, entornos, cachés de compilación… Deja fuera lo que se usó en los últimos {0} días.", days),
        "hidden_downloads" => Loc.F("Modelos y descargas de 1 GiB o más en carpetas ocultas, sin uso en {0} días.", days),
        "everything" => Loc.T("Todo lo que puede ir a la Papelera de reciclaje, también lo que usa el próximo build."),
        _ => "",
    };

    public static string RegenTitle(string value) => value switch
    {
        "yes" => Loc.T("Se regenera"),
        "depends" => Loc.T("Depende"),
        "partial" => Loc.T("Parcial"),
        _ => Loc.T("No se regenera"),
    };

    /// <summary>A finding's owner: the app that keeps it, or its repo's folder name.</summary>
    public static string Owner(JsonNode? finding)
    {
        var app = J.S(finding, "owner_app");
        if (app.Length > 0) return app;
        var repo = J.S(finding, "repo");
        return repo.Length == 0 ? "" : DiskTargets.LastPart(repo);
    }

    /// <summary>The newest of the repo's last commit and the project's last agent conversation.</summary>
    public static string Activity(JsonNode? finding)
    {
        var repo = J.S(finding, "repo_activity_at");
        var agent = J.S(finding, "agent_activity_at");
        return string.CompareOrdinal(repo, agent) >= 0 ? repo : agent;
    }

    /// <summary>The scan's total against the previous one of the same kinds; null when there is none to compare.</summary>
    public static double? Previous(JsonNode? data)
    {
        var history = J.Arr(data, "history");
        if (history.Count < 2) return null;
        var previous = history[^2];
        var kinds = J.At(data, "kinds")?.ToJsonString() ?? "null";
        var before = J.At(previous, "kinds")?.ToJsonString() ?? "null";
        return kinds == before ? J.D(previous, "summary", "bytes") : null;
    }
}

/// <summary>
/// Código, fase 2 de la revisión del 18 dic (CodeProjects.swift `CodeRepoPiles`): what piles up in a repo, from the last
/// Acumulados scan (`code_projects_accumulations`) and from git (`local_branches`, `worktrees` in `code_projects`). Old
/// builds are the one thing with an action; the rest is only named.
/// </summary>
public sealed record CodeRepoPiles(IReadOnlyList<string> OldBuildIds, double OldBuildBytes, int KeptBuilds,
    IReadOnlyList<CodeRepoPiles.Other> Others, IReadOnlyList<string> LocalBranches, int ExtraWorktrees, int PrunableWorktrees)
{
    public sealed record Other(string Kind, string Label, double Bytes, bool InUse);

    public double OtherBytes => Others.Sum(o => o.Bytes);
    public bool IsEmpty => OldBuildIds.Count == 0 && Others.Count == 0 && LocalBranches.Count == 0 && ExtraWorktrees == 0;

    public static CodeRepoPiles Of(JsonNode? repo, JsonNode? accumulations)
    {
        var path = J.S(repo, "path");
        // The repos are keyed by path; Windows paths compare without case.
        var mine = J.Obj(accumulations, "repos").FirstOrDefault(p => string.Equals(p.Key, path, StringComparison.OrdinalIgnoreCase)).Value;
        var others = J.Obj(mine, "other").Select(p => new Other(J.S(p.Value, "kind"), J.S(p.Value, "label"), J.D(p.Value, "bytes"), J.B(p.Value, "in_use")))
            .OrderByDescending(o => o.Bytes).ThenBy(o => o.Kind, StringComparer.Ordinal).ToList();
        return new(J.Strings(mine, "old_builds", "ids"), J.D(mine, "old_builds", "bytes"), J.I(mine, "old_builds", "kept"), others,
            J.Arr(repo, "local_branches").Select(b => J.S(b, "name")).Where(n => n.Length > 0).ToList(),
            J.I(repo, "worktrees", "extra"), J.I(repo, "worktrees", "prunable"));
    }
}
