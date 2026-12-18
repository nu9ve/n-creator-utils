using System.Text.Json;
using System.Text.Json.Nodes;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.Disks;

/// <summary>
/// «Copiar al otro disco» (docs/contracts/suite-work-copy-v1.md, SuiteFlowsView.swift `WorkCopySheet`): what the source
/// disk's indexes (`volume_apps`) offer to copy. nüün's own index lists its projects and their folders, so another
/// machine can copy a project in progress without that catalog; other apps declare their roots.
/// </summary>
public static class WorkCopy
{
    public sealed record Project(string Key, string Title, IReadOnlyList<string> Paths, double Bytes, string Indexed, bool IncludesMissionMetadata);

    public sealed record Root(string Path, string Note);

    static JsonNode? NuunIndex(JsonNode? apps) => J.Arr(apps, "apps").FirstOrDefault(a => J.S(a, "app") == "nuun" && J.S(a, "index") == "ok");

    public static IReadOnlyList<Project> Projects(JsonNode? apps)
    {
        if (NuunIndex(apps) is not { } nuun) return [];
        var titles = new Dictionary<string, string>();
        foreach (var project in J.Arr(nuun, "projects"))
            titles.TryAdd(J.S(project, "project_key"), J.S(project, "title"));
        var folders = new Dictionary<string, Dictionary<string, double>>();
        foreach (var dataset in J.Arr(nuun, "datasets"))
            foreach (var key in J.Strings(dataset, "projects"))
            {
                if (!folders.TryGetValue(key, out var found)) folders[key] = found = [];
                var path = J.S(dataset, "path");
                found[path] = found.GetValueOrDefault(path) + J.D(dataset, "size", "bytes");
            }
        var generated = J.S(nuun, "generated_at");
        var indexed = generated.Length > 10 ? generated[..10] : generated;
        return folders.Select(pair =>
        {
            var paths = Outermost(pair.Value.Keys);
            return new Project(pair.Key, titles.TryGetValue(pair.Key, out var title) && title.Length > 0 ? title : pair.Key, paths,
                pair.Value.Values.Sum(), indexed, MissionMetadata(apps, paths).Count > 0);
        }).OrderBy(p => p.Title, StringComparer.CurrentCultureIgnoreCase).ToList();
    }

    /// <summary>The mission history and photo map that travel with a project's folders (`work_copy_companions`).</summary>
    public static IReadOnlyList<string> MissionMetadata(JsonNode? apps, IEnumerable<string> paths)
    {
        var chosen = paths.ToList();
        if (NuunIndex(apps) is not { } nuun) return [];
        return J.Arr(nuun, "datasets").Where(dataset =>
        {
            var path = J.S(dataset, "path");
            return chosen.Any(p => path == p || path.StartsWith(p + "/", StringComparison.Ordinal));
        }).SelectMany(dataset => J.Strings(dataset, "work_copy_companions")).ToList();
    }

    /// <summary>The roots the other apps declare in their indexes, with who owns them.</summary>
    public static IReadOnlyList<Root> Roots(JsonNode? apps) =>
        J.Arr(apps, "apps").Where(a => J.S(a, "index") == "ok" && J.S(a, "app") != "nuun").SelectMany(app =>
        {
            var generated = J.S(app, "generated_at");
            var day = generated.Length > 10 ? generated[..10] : generated;
            return J.Arr(app, "roots").Select(root => J.S(root, "volume_path")).Where(path => path.Length > 0).Select(path =>
            {
                var projects = string.Join(", ", J.Strings(J.At(app, "root_projects"), path));
                return new Root(path, J.S(app, "app") + (projects.Length == 0 ? "" : " · " + projects) + " · " + Loc.F("índice del {0}", day));
            });
        }).ToList();

    /// <summary>The paths not inside another one of them (a plan refuses overlapping paths).</summary>
    public static IReadOnlyList<string> Outermost(IEnumerable<string> paths)
    {
        var all = paths.Where(p => p.Length > 0).ToHashSet(StringComparer.Ordinal);
        return all.Where(path => !all.Any(other => other != path && path.StartsWith(other + "/", StringComparison.Ordinal)))
            .Order(StringComparer.Ordinal).ToList();
    }

    /// <summary>A folder chosen by hand, relative to the source disk with «/»; null when it is not on that disk.</summary>
    public static string? Relative(string source, string folder)
    {
        var root = Path.GetFullPath(source).TrimEnd('\\', '/');
        var full = Path.GetFullPath(folder).TrimEnd('\\', '/');
        if (!full.StartsWith(root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) return null;
        return full[(root.Length + 1)..].Replace('\\', '/');
    }
}

/// <summary>What Discos remembers (the Mac's `@AppStorage("diskLens")`), in `disks.json` next to the window's.</summary>
public sealed class DisksPreferences
{
    public const string FileName = "disks.json";

    public string Lens { get; set; } = DiskClasses.Safety;

    public static DisksPreferences Parse(string? text)
    {
        var preferences = new DisksPreferences();
        if (string.IsNullOrWhiteSpace(text)) return preferences;
        try
        {
            var node = JsonNode.Parse(text);
            if (J.S(node, "lens") == DiskClasses.Content) preferences.Lens = DiskClasses.Content;
        }
        catch (JsonException) { }
        return preferences;
    }

    public string Serialize() => new JsonObject { ["lens"] = Lens }.ToJsonString();
}

/// <summary>
/// «Destinos de música» (HomeCatchup.swift `MusicDestinationsForm`): the SSD the batches go to and the backup of its
/// working folder, each with its folder. The Mac keeps them in `nuun.dj.*`; here in `music.json`.
/// </summary>
public sealed class MusicDestinations
{
    public const string FileName = "music.json";

    /// <summary>The work disk's catalog id.</summary>
    public string Work { get; set; } = "";
    public string WorkFolder { get; set; } = "mix";
    /// <summary>The backup disk's catalog id.</summary>
    public string Archive { get; set; } = "";
    public string ArchiveFolder { get; set; } = "003_curado/mix";

    public static MusicDestinations Parse(string? text)
    {
        var destinations = new MusicDestinations();
        if (string.IsNullOrWhiteSpace(text)) return destinations;
        try
        {
            var node = JsonNode.Parse(text);
            destinations.Work = J.S(node, "work");
            destinations.Archive = J.S(node, "archive");
            if (J.S(node, "work_folder") is { Length: > 0 } work) destinations.WorkFolder = work;
            if (J.S(node, "archive_folder") is { Length: > 0 } archive) destinations.ArchiveFolder = archive;
        }
        catch (JsonException) { }
        return destinations;
    }

    public string Serialize() => new JsonObject
    {
        ["work"] = Work, ["work_folder"] = WorkFolder, ["archive"] = Archive, ["archive_folder"] = ArchiveFolder,
    }.ToJsonString();

    /// <summary>`download_batch_archive_plan` parameters: the working folder and its backup.</summary>
    public JsonObject BackupParameters() => new()
    {
        ["work"] = Work, ["work_folder"] = WorkFolder, ["archive"] = Archive, ["folder"] = ArchiveFolder,
    };

    /// <summary>A transfer left unfinished that no later one of the same batch completed.</summary>
    public static IReadOnlyList<JsonNode?> Unfinished(IReadOnlyList<JsonNode?> history)
    {
        var finished = history.Where(h => J.S(h, "state") == "completed").Select(h => J.S(h, "batch")).ToHashSet(StringComparer.Ordinal);
        return history.Where(h => J.S(h, "state") != "completed" && !finished.Contains(J.S(h, "batch"))).ToList();
    }

    /// <summary>Tracks of finished batches that are only on the music SSD: what the backup still owes.</summary>
    public static (int Batches, int Tracks) OnlyOnWork(IReadOnlyList<JsonNode?> history)
    {
        var owed = history.Where(h => J.S(h, "state") == "completed" && !J.B(h, "archived")).ToList();
        return (owed.Count, owed.Sum(h => J.I(h, "tracks")));
    }
}
