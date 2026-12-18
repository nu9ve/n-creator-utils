using System.Text.Json.Nodes;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.Disks;

/// <summary>
/// Biblioteca → Discos «Ver por» (DisksView.swift `DiskLens`): Seguridad says what already has a copy, Contenido what the
/// bytes are. The classes, their order, titles and colors are the Mac's; a folder only takes a class when nearly all of
/// it is that class, so half a folder without a copy never looks safe.
/// </summary>
public static class DiskClasses
{
    public const string Safety = "safety";
    public const string Content = "content";

    public static readonly string[] SafetyOrder = ["only_here", "probable", "unknown", "verified", "derived", "backup"];
    public static readonly string[] KindOrder = ["video", "raw_image", "image", "audio", "capture", "editable", "derived", "other"];

    public static string LensTitle(string lens) => lens == Content ? Loc.T("Contenido") : Loc.T("Seguridad");

    public static string Title(string key) => key switch
    {
        "only_here" => Loc.T("Sólo aquí"),
        "probable" => Loc.T("Probable"),
        "unknown" => Loc.T("Sin revisar"),
        "verified" => Loc.T("En respaldo"),
        "derived" => Loc.T("Regenerable (sugerido)"),
        "backup" => Loc.T("Respaldo"),
        "mixed" => Loc.T("Mixto"),
        "video" => Loc.T("Video"),
        "raw_image" => "RAW",
        "image" => Loc.T("Fotos"),
        "audio" => Loc.T("Audio"),
        "capture" => Loc.T("Capturas"),
        "editable" => Loc.T("Proyectos de edición"),
        _ => Loc.T("Otros"),
    };

    /// <summary>The Mac's system colors for each class (`diskClassColor`), as #RRGGBB.</summary>
    public static string Color(string key) => key switch
    {
        "only_here" => "#FF9500",
        "probable" => "#FFCC00",
        "verified" => "#34C759",
        "backup" or "video" => "#007AFF",
        "raw_image" => "#5856D6",
        "image" => "#30B0C7",
        "audio" => "#FF2D55",
        "capture" => "#AF52DE",
        "editable" => "#00C7BE",
        _ => "#8E8E93",
    };

    /// <summary>How strong a tile's fill is: what nobody reviewed, or nothing in particular, stays faint.</summary>
    public static double TileOpacity(string key) => key is "unknown" or "other" ? 0.14 : 0.28;

    /// <summary>Segoe Fluent Icons for each class (the Mac's SF Symbols in `diskClassSymbol`).</summary>
    public static string Glyph(string key) => key switch
    {
        "only_here" => "\uE7BA",   // exclamationmark.triangle
        "probable" => "\uE9CE",    // questionmark.circle
        "unknown" => "\uE91F",     // circle.dashed
        "verified" => "\uE930",    // checkmark.circle
        "derived" => "\uE895",     // arrow.triangle.2.circlepath
        "backup" => "\uEDA2",      // externaldrive
        "mixed" => "\uE762",       // circle.lefthalf.filled
        "video" => "\uE714",       // film
        "raw_image" => "\uE722",   // camera.aperture
        "image" => "\uE91B",       // photo
        "audio" => "\uE8D6",       // waveform
        "capture" => "\uE7C8",     // record.circle
        "editable" => "\uE8C6",    // scissors
        _ => "\uE7C3",             // doc
    };

    /// <summary>The non-empty classes of a `safety` or `kinds` object, in the lens's order.</summary>
    public static IReadOnlyList<(string Key, double Bytes)> Amounts(JsonNode? value, IReadOnlyList<string> order) =>
        order.Select(key => (Key: key, Bytes: J.D(value, key))).Where(part => part.Bytes > 0).ToList();

    /// <summary>The class that holds at least 90 % of the bytes, «mixed» otherwise, «unknown» when there is nothing.</summary>
    public static string Dominant(JsonNode? value, IReadOnlyList<string> order)
    {
        var parts = Amounts(value, order);
        if (parts.Count == 0) return "unknown";
        var total = parts.Sum(p => p.Bytes);
        var top = parts.MaxBy(p => p.Bytes);
        return top.Bytes >= total * 0.9 ? top.Key : "mixed";
    }

    public static IReadOnlyList<string> Order(string lens) => lens == Content ? KindOrder : SafetyOrder;
}

/// <summary>
/// One row of the folder on screen (`storage_tree`): a folder with its classes, or a file with its copy state. Opaque
/// folders (an app bundle, a library) open as a selection, not as a folder.
/// </summary>
public sealed record DiskRow(string Id, string Name, bool IsFolder, bool Opaque, double Allocated, int Files, JsonNode? Value,
    string SafetyKey, string ContentKey)
{
    public static DiskRow Folder(JsonNode? folder)
    {
        var kind = J.S(folder, "kind");
        return new(J.S(folder, "path"), J.S(folder, "name"), true, J.B(folder, "opaque"), J.D(folder, "allocated"), J.I(folder, "files"),
            folder, DiskClasses.Dominant(J.At(folder, "safety"), DiskClasses.SafetyOrder),
            kind.Length > 0 ? kind : DiskClasses.Dominant(J.At(folder, "kinds"), DiskClasses.KindOrder));
    }

    public static DiskRow File(JsonNode? file) => new(J.S(file, "path"), J.S(file, "name"), false, false, J.D(file, "allocated"), 1, file,
        J.S(file, "state"), J.S(file, "kind"));

    /// <summary>Folders and files of a tree, largest first; system leftovers with nothing in them only add noise.</summary>
    public static IReadOnlyList<DiskRow> Of(JsonNode? tree) =>
        J.Arr(tree, "folders").Select(Folder).Concat(J.Arr(tree, "files").Select(File))
            .Where(row => row.Allocated > 0 || !row.Name.StartsWith('.'))
            .OrderByDescending(row => row.Allocated).ThenBy(row => row.Name, StringComparer.OrdinalIgnoreCase).ToList();

    public string Key(string lens) => lens == DiskClasses.Content ? ContentKey : SafetyKey;

    public string StateTitle => DiskClasses.Title(SafetyKey);

    public IReadOnlyList<(string Key, double Bytes)> Parts(string lens) => !IsFolder ? []
        : lens == DiskClasses.Content ? DiskClasses.Amounts(J.At(Value, "kinds"), DiskClasses.KindOrder)
        : DiskClasses.Amounts(J.At(Value, "safety"), DiskClasses.SafetyOrder);

    /// <summary>Plain words for a file in focus. Never «safe to delete»: only a release plan decides that.</summary>
    public string FileExplanation() => SafetyKey switch
    {
        "verified" => J.S(Value, "copy", "origin") == "receipt"
            ? Loc.F("Copia en {0} › {1}, según su recibo", J.S(Value, "copy", "volume"), J.S(Value, "copy", "path"))
            : Loc.F("Copia idéntica en {0} › {1}", J.S(Value, "copy", "volume"), J.S(Value, "copy", "path")),
        "probable" => Loc.T("Hay un archivo del mismo tamaño en el respaldo. Usa Comprobar para saber si es el mismo."),
        "only_here" => Loc.T("Sin copia conocida en el respaldo."),
        "derived" => Loc.T("Por su carpeta parece regenerable. Es sólo una sugerencia."),
        "backup" => Loc.T("Este disco es el respaldo."),
        _ => Loc.T("Analiza el disco de respaldo para comparar."),
    };
}

/// <summary>What the page reads about one disk or folder of `storage_overview`, in the Mac's words.</summary>
public static class DiskTargets
{
    public static string Id(JsonNode? target) => J.S(target, "id");
    public static bool Online(JsonNode? target) => J.B(target, "online");
    public static bool Indexed(JsonNode? target) => J.B(target, "indexed");
    public static string Role(JsonNode? target) => J.S(target, "role");

    /// <summary>The built-in disk is «Este PC» (the Mac's «Esta Mac»); any other keeps its registered name.</summary>
    public static string Name(JsonNode? target) => J.B(target, "builtin") ? Loc.T("Este PC") : J.S(target, "name");

    /// <summary>The chip's line: free space, or why there is none.</summary>
    public static string Usage(JsonNode? target)
    {
        if (J.At(target, "fs_total") is not JsonValue) return Loc.T("desconectado");
        var free = Loc.F("{0} libres", Bytes(J.D(target, "fs_free")));
        return Online(target) ? free : Loc.F("desconectado · {0}", free);
    }

    /// <summary>A chip's glyph: this PC, an observed folder, a disk here or away.</summary>
    public static string Glyph(JsonNode? target) =>
        J.B(target, "builtin") ? "\uE7F8" : J.B(target, "observed") ? "\uE8B7" : Online(target) ? "\uEDA2" : "\uE8D8";

    /// <summary>An observed folder (not the system disk) leaves a «resto del disco»; elsewhere it is what was not counted.</summary>
    public static string UncountedTitle(JsonNode? target) => J.B(target, "observed") && !J.B(target, "builtin") ? Loc.T("Resto del disco") : Loc.T("Sin contar");

    /// <summary>The first disk to show: a work disk in line, then any.</summary>
    public static string? Preferred(IReadOnlyList<JsonNode?> targets) =>
        Id(targets.FirstOrDefault(t => Role(t) == "work" && Online(t)) ?? targets.FirstOrDefault()) is { Length: > 0 } id ? id : null;

    /// <summary>Whether a backup disk is in line and analyzed, which «Comprobar» needs.</summary>
    public static bool ArchiveReady(IReadOnlyList<JsonNode?> targets) =>
        targets.Any(t => Role(t) == "archive" && Online(t) && Indexed(t));

    /// <summary>The bar while a scan or a comparison runs (`storage_progress.running`).</summary>
    public static string RunLabel(JsonNode? run, IReadOnlyList<JsonNode?> targets)
    {
        var target = targets.FirstOrDefault(t => Id(t) == J.S(run, "target_id"));
        var name = target is null ? "" : Name(target);
        if (J.S(run, "kind") == "compare")
            return Loc.F("Comparando con el respaldo · {0} de {1} archivos · {2} leídos", J.I(run, "files"), J.I(run, "total_files"), Bytes(J.D(run, "allocated")));
        return Loc.F("Analizando {0} · {1} archivos · {2}", name, J.I(run, "files"), Bytes(J.D(run, "allocated")));
    }

    /// <summary>
    /// U2: what the last Acumulados scan found inside a folder of the disk (<paramref name="relative"/> to its root; ""
    /// is the whole disk). Windows paths compare without case and with either slash.
    /// </summary>
    public static (double Bytes, int Count) Accumulated(JsonNode? target, JsonNode? accumulations, string relative)
    {
        var findings = J.Arr(accumulations, "findings");
        if (target is null || findings.Count == 0) return (0, 0);
        var root = Normalize(J.S(target, "root")).TrimEnd('/');
        var tail = relative.Length == 0 ? "" : "/" + Normalize(relative).Trim('/');
        var basePath = root + tail;
        var inside = findings.Where(f =>
        {
            var path = Normalize(J.S(f, "path"));
            return basePath.Length == 0 || path.Equals(basePath, StringComparison.OrdinalIgnoreCase)
                || path.StartsWith(basePath + "/", StringComparison.OrdinalIgnoreCase);
        }).ToList();
        return (inside.Sum(f => J.D(f, "bytes_on_disk")), inside.Count);
    }

    /// <summary>The full path of something on the disk: its root and the tree's relative path, with Windows slashes.</summary>
    public static string FullPath(JsonNode? target, string relative)
    {
        var root = J.S(target, "root");
        if (relative.Length == 0) return root;
        return Path.Combine(root, relative.Replace('/', Path.DirectorySeparatorChar).TrimStart(Path.DirectorySeparatorChar));
    }

    /// <summary>The last part of a relative path (a project's folder name).</summary>
    public static string LastPart(string relative)
    {
        var parts = relative.Replace('\\', '/').Split('/', StringSplitOptions.RemoveEmptyEntries);
        return parts.Length == 0 ? "" : parts[^1];
    }

    /// <summary>The steps of a relative path, each with the path up to it, for the crumbs.</summary>
    public static IReadOnlyList<(string Name, string Path)> Crumbs(string relative)
    {
        var parts = relative.Replace('\\', '/').Split('/', StringSplitOptions.RemoveEmptyEntries);
        return parts.Select((name, index) => (name, string.Join("/", parts.Take(index + 1)))).ToList();
    }

    static string Normalize(string path) => path.Replace('\\', '/');

    public static string Bytes(double bytes) => Nuun.Core.Shell.Presentation.Bytes((long)Math.Max(0, bytes));

    /// <summary>«hace 3 h» for an ISO time; the text as it came when it cannot be read.</summary>
    public static string Ago(string iso)
    {
        if (Timestamps.Parse(iso) is not { } at) return iso.Length == 0 ? "—" : iso;
        var text = Timestamps.Ago(at.ToUnixTimeSeconds());
        return text.Length == 0 ? "—" : text;
    }
}
