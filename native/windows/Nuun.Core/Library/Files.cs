using System.Text.Json.Nodes;

namespace Nuun.Core.Library;

/// <summary>
/// Biblioteca → Archivos: one row of `library` (the Mac's LibraryRow), with the profile's name resolved. Values
/// only; the engine decides what is backed up and where.
/// </summary>
public sealed record LibraryRow(string Id, string Project, string Profile, string ProfileId, string Kind, string Camera,
    string Place, int Files, string WorkState, string Work)
{
    public static LibraryRow From(JsonNode? asset, Func<string, string> profileName)
    {
        var project = J.S(asset, "project");
        if (project.Length == 0) project = J.Arr(asset, "projects").Select(p => J.S(p, "title")).FirstOrDefault() ?? "";
        var place = string.Join(" · ", new[] { J.S(asset, "country").ToUpperInvariant(), J.S(asset, "city") }.Where(p => p.Length > 0));
        var work = J.S(asset, "work_delivery_status");
        return new LibraryRow(J.S(asset, "id"), project, profileName(J.S(asset, "profile")), J.S(asset, "profile"),
            LibraryText.Kind(J.S(asset, "kind")), J.S(asset, "camera"), place, J.Arr(asset, "paths").Count, work, LibraryText.Work(work));
    }

    public bool Matches(string query) =>
        string.IsNullOrWhiteSpace(query)
        || new[] { Project, Profile, ProfileId, Camera, Place }.Any(text => text.Contains(query.Trim(), StringComparison.CurrentCultureIgnoreCase));
}

public static class LibraryText
{
    /// <summary>«Copias para editar»: Todas / Pendientes / Listas / Omitidas, as the Mac's picker.</summary>
    public static readonly (string Key, string Title)[] WorkFilters =
        [("", "Todas"), ("pending", "Pendientes"), ("ready", "Listas"), ("skipped", "Omitidas")];

    /// <summary>The table's columns, in the Mac's order, with the key each one sorts by.</summary>
    public static readonly (string Key, string Title)[] Columns =
        [("project", "Proyecto"), ("profile", "Perfil"), ("kind", "Tipo"), ("camera", "Cámara"), ("place", "Lugar"), ("files", "Archivos"), ("work", "Copia para editar")];

    public static string Kind(string raw) => raw switch
    {
        "file" => "Archivo",
        "camera_bundle" => "Captura",
        "stalker_session" => "Stalker",
        "delivery" => "Entrega",
        _ => raw,
    };

    public static string Work(string raw) => raw switch
    {
        "pending" => "Copia para editar pendiente",
        "ready" => "Copias para editar listas",
        "skipped" => "Sólo respaldo · sin copias para editar",
        _ => raw,
    };

    public static IEnumerable<LibraryRow> Sort(IEnumerable<LibraryRow> rows, string column, bool descending)
    {
        IOrderedEnumerable<LibraryRow> ordered = column switch
        {
            "files" => rows.OrderBy(r => r.Files),
            "profile" => rows.OrderBy(r => r.Profile, StringComparer.CurrentCultureIgnoreCase),
            "kind" => rows.OrderBy(r => r.Kind, StringComparer.CurrentCultureIgnoreCase),
            "camera" => rows.OrderBy(r => r.Camera, StringComparer.CurrentCultureIgnoreCase),
            "place" => rows.OrderBy(r => r.Place, StringComparer.CurrentCultureIgnoreCase),
            "work" => rows.OrderBy(r => r.Work, StringComparer.CurrentCultureIgnoreCase),
            _ => rows.OrderBy(r => r.Project, StringComparer.CurrentCultureIgnoreCase),
        };
        var list = ordered.ThenBy(r => r.Id, StringComparer.Ordinal).ToList();
        if (descending) list.Reverse();
        return list;
    }

    /// <summary>The engine's words for the Archivos actions.</summary>
    public static string Explain(string code, string message) => code switch
    {
        "job_busy" => "Otra operación de media está en curso. Intenta de nuevo al terminar.",
        "volume_offline" => "Ese disco no está conectado.",
        "insufficient_space" => "No hay espacio suficiente en el disco de edición.",
        "destination_conflict" => "En el destino hay un archivo distinto con el mismo nombre; nada se reemplaza.",
        "cancelled" => "En pausa: lo verificado se conserva y se adopta al reintentar.",
        "not_ported" => "Esta versión del motor todavía no hace esto en este sistema.",
        _ => message,
    };
}
