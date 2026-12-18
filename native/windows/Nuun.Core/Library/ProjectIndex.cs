using System.Text.Json.Nodes;
using Nuun.Core.Localization;

namespace Nuun.Core.Library;

/// <summary>
/// Biblioteca → Proyectos → Medios: the projects of `capture_overview` filtered by state and kind, ordered pinned
/// first, with the words of their badges. A port of ProjectsView.swift's filters and NuunCore/ProjectFacets.swift;
/// the project is the engine's JSON. The stage comes from receipts; finishing or pausing is the person's word.
/// </summary>
public static class ProjectIndex
{
    public static readonly string[] FilterKeys = ["progress", "backed_up", "awaiting", "finished", "all"];

    public static string FilterTitle(string key) => key switch
    {
        "progress" => Loc.T("En progreso"),
        "backed_up" => Loc.T("Respaldados"),
        "awaiting" => Loc.T("Por publicar"),
        "finished" => Loc.T("Terminados"),
        _ => Loc.T("Todos"),
    };

    public static string Title(JsonNode? item) => J.S(item, "project");
    public static string Key(JsonNode? item) => J.S(item, "key");
    public static string ProjectId(JsonNode? item) => J.S(item, "project_id");
    public static string Stage(JsonNode? item) => J.S(item, "stage");
    public static string State(JsonNode? item) => J.S(item, "state");
    public static bool Pinned(JsonNode? item) => J.B(item, "pinned");
    /// <summary>«finales» collects deliveries: it is never completed, linked or released as a project.</summary>
    public static bool IsFinals(JsonNode? item) => Title(item) == "finales";
    public static bool HasId(JsonNode? item) => ProjectId(item).Length > 0;

    /// <summary>Deliveries still on the editing disk: unpublished, or published and waiting to be backed up.</summary>
    public static int Waiting(JsonNode? item) => J.I(item, "deliveries", "awaiting") + J.I(item, "deliveries", "published");

    public static bool Matches(JsonNode? item, string key) => key switch
    {
        "progress" => Stage(item) is "draft" or "in_progress" && State(item) != "paused",
        "backed_up" => Stage(item) == "backed_up",
        // Released but with deliveries still on the editing disk: computed by the engine, not here.
        "awaiting" => Stage(item) == "finished" && Waiting(item) > 0,
        "finished" => Stage(item) == "finished" && Waiting(item) == 0,
        _ => true,
    };

    public static int Count(IEnumerable<JsonNode?> items, string key, string facet) =>
        items.Count(item => Matches(item, key) && MatchesFacet(item, facet));

    /// <summary>A state with no project is not offered (U10); the chosen one and «Todos» stay.</summary>
    public static IReadOnlyList<(string Key, int Count)> ShownFilters(IReadOnlyList<JsonNode?> items, string chosen, string facet) =>
        FilterKeys.Select(key => (key, Count(items, key, facet)))
            .Where(entry => entry.key == "all" || entry.key == chosen || entry.Item2 > 0)
            .Select(entry => (entry.key, entry.Item2)).ToList();

    /// <summary>Its name, profile (id and name) and earlier names hold the query.</summary>
    public static bool MatchesQuery(JsonNode? item, string query, Func<string, string> profileName)
    {
        if (string.IsNullOrWhiteSpace(query)) return true;
        var wanted = query.Trim();
        var profile = J.S(item, "profile");
        return new[] { Title(item), profile, profileName(profile) }.Concat(J.Strings(item, "aliases"))
            .Any(text => text.Contains(wanted, StringComparison.CurrentCultureIgnoreCase));
    }

    /// <summary>Pinned ones first, as in every project field; otherwise the index order (newest first).</summary>
    public static List<JsonNode?> Rows(IReadOnlyList<JsonNode?> items, string filter, string facet, string query, Func<string, string> profileName)
    {
        var found = items.Where(item => Matches(item, filter) && MatchesFacet(item, facet) && MatchesQuery(item, query, profileName)).ToList();
        return found.Where(Pinned).Concat(found.Where(item => !Pinned(item))).ToList();
    }

    // ----- Facets: profiles, kinds of material and cameras that some project has -----

    public enum FacetGroup { Profile, Kind, Camera }

    public sealed record Facet(FacetGroup Group, string Value, int Count)
    {
        /// <summary>`profile:canal-a`, `kind:stalker_session`, `camera:sony`.</summary>
        public string Id => $"{GroupKey(Group)}:{Value}";
    }

    static string GroupKey(FacetGroup group) => group switch
    {
        FacetGroup.Profile => "profile",
        FacetGroup.Kind => "kind",
        _ => "camera",
    };

    public static string GroupTitle(FacetGroup group) => group switch
    {
        FacetGroup.Profile => Loc.T("Perfil"),
        FacetGroup.Kind => Loc.T("Material"),
        _ => Loc.T("Cámara"),
    };

    static IEnumerable<string> Values(JsonNode? item, FacetGroup group)
    {
        switch (group)
        {
            case FacetGroup.Profile:
                return J.S(item, "profile") is { Length: > 0 } profile ? [profile] : [];
            case FacetGroup.Kind:
                var kinds = J.Obj(item, "kinds").Where(pair => J.D(pair.Value) > 0).Select(pair => pair.Key).ToHashSet();
                // A draft has only its sessions, before anything is backed up.
                if (J.D(item, "pending_sessions") > 0) kinds.Add("stalker_session");
                return kinds;
            default:
                return J.Strings(item, "cameras").Distinct();
        }
    }

    /// <summary>The facets present in <paramref name="items"/>, by group, most used first and then by name.</summary>
    public static List<Facet> Facets(IEnumerable<JsonNode?> items)
    {
        var list = items.ToList();
        var facets = new List<Facet>();
        foreach (var group in Enum.GetValues<FacetGroup>())
        {
            var counts = new Dictionary<string, int>();
            foreach (var item in list)
                foreach (var value in Values(item, group)) counts[value] = counts.GetValueOrDefault(value) + 1;
            facets.AddRange(counts.Select(pair => new Facet(group, pair.Key, pair.Value))
                .OrderByDescending(f => f.Count).ThenBy(f => f.Value, StringComparer.Ordinal));
        }
        return facets;
    }

    /// <summary>Whether <paramref name="item"/> has the facet <paramref name="id"/>; an empty id matches everything.</summary>
    public static bool MatchesFacet(JsonNode? item, string id)
    {
        if (string.IsNullOrEmpty(id)) return true;
        var parts = id.Split(':', 2);
        if (parts.Length != 2) return true;
        FacetGroup? group = parts[0] switch
        {
            "profile" => FacetGroup.Profile,
            "kind" => FacetGroup.Kind,
            "camera" => FacetGroup.Camera,
            _ => null,
        };
        return group is not { } chosen || Values(item, chosen).Contains(parts[1]);
    }

    /// <summary>The name of a kind of material in a project.</summary>
    public static string KindLabel(string kind) => kind switch
    {
        "stalker_session" => Loc.T("Sesiones Stalker"),
        "camera_bundle" => Loc.T("Capturas"),
        "file" => Loc.T("Archivos"),
        "delivery" => Loc.T("Entregas"),
        _ => kind,
    };

    /// <summary>The kinds a project has, as the row lists them (Segoe Fluent glyph, label, count).</summary>
    public static IReadOnlyList<(string Glyph, string Label, int Count)> Kinds(JsonNode? item)
    {
        (string Key, string Glyph, string Label)[] all =
            [("stalker_session", "\uE7C8", "Stalker"), ("camera_bundle", "\uE722", Loc.T("Capturas")), ("file", "\uE8A5", Loc.T("Archivos")), ("delivery", "\uE8B2", Loc.T("Entregas"))];
        return all.Select(k => (k.Glyph, k.Label, J.I(item, "kinds", k.Key))).Where(k => k.Item3 > 0).ToList();
    }

    /// <summary>The biggest kind stands for the project; a draft only has its sessions.</summary>
    public static string Glyph(JsonNode? item) => Kinds(item).OrderByDescending(k => k.Count).Select(k => k.Glyph).FirstOrDefault() ?? "\uE7C8";

    /// <summary>The stage badge (ProjectStageBadge) and whether it reads in the info color.</summary>
    public static (string Text, bool Info) StageBadge(JsonNode? item)
    {
        var waiting = Waiting(item);
        var info = Stage(item) == "finished" && waiting > 0;
        if (State(item) == "paused") return (Loc.T("Pausado"), info);
        return Stage(item) switch
        {
            "draft" => (Loc.T("Sin respaldar"), info),
            "in_progress" => (Loc.T("En progreso"), info),
            "finished" when J.I(item, "deliveries", "awaiting") > 0 => (Loc.F("Terminado · {0} por publicar", J.I(item, "deliveries", "awaiting")), info),
            "finished" when waiting > 0 => (Loc.F("Terminado · {0} por respaldar", waiting), info),
            "finished" => (Loc.T("Terminado"), info),
            _ => (Loc.T("Respaldado"), info),
        };
    }

    /// <summary>The row's second line: profile, what is backed up, what is pending, what it is linked to.</summary>
    public static string Summary(JsonNode? item, Func<string, string> profileName)
    {
        var parts = new List<string>();
        if (J.S(item, "profile") is { Length: > 0 } profile) parts.Add(profileName(profile));
        if (J.D(item, "assets") > 0) parts.Add(Loc.F("Respaldados: {0}", J.I(item, "assets")));
        if (J.I(item, "pending_sessions") > 0) parts.Add(Loc.F("Sesiones por respaldar: {0}", J.I(item, "pending_sessions")));
        if (J.I(item, "work_pending") > 0) parts.Add(Loc.F("Copias pendientes: {0}", J.I(item, "work_pending")));
        if (J.I(item, "open_jobs") > 0) parts.Add(Loc.F("Operaciones abiertas: {0}", J.I(item, "open_jobs")));
        if (J.I(item, "deliveries", "published") > 0) parts.Add(Loc.F("Publicadas por respaldar: {0}", J.I(item, "deliveries", "published")));
        if (J.I(item, "deliveries", "missing") > 0) parts.Add(Loc.F("Entregas no encontradas: {0}", J.I(item, "deliveries", "missing")));
        var related = J.Arr(item, "related").Select(r => J.S(r, "title")).Where(t => t.Length > 0).ToList();
        if (related.Count > 0) parts.Add(Loc.F("Vinculado con {0}", string.Join(", ", related)));
        return string.Join(" · ", parts);
    }

    /// <summary>
    /// Projects it can be linked with as a re-recording of the same work: same profile, not «finales», not linked
    /// yet; the engine's suggestions first, then by name. Choosing one is the confirmation.
    /// </summary>
    public static List<(JsonNode? Item, bool Suggested)> LinkCandidates(JsonNode? item, IEnumerable<JsonNode?> all)
    {
        var linked = J.Arr(item, "related").Select(r => J.S(r, "id")).ToHashSet();
        var suggested = J.Strings(item, "link_suggestions").ToHashSet();
        return all.Where(other => HasId(other) && ProjectId(other) != ProjectId(item) && J.S(other, "profile") == J.S(item, "profile")
                && !IsFinals(other) && !linked.Contains(ProjectId(other)))
            .Select(other => (other, suggested.Contains(ProjectId(other))))
            .OrderBy(entry => entry.Item2 ? 0 : 1).ThenBy(entry => Title(entry.other), StringComparer.CurrentCultureIgnoreCase)
            .Select(entry => (entry.other, entry.Item2)).ToList();
    }

    /// <summary>nu9ve-data-v1 §2: lowercase letters, digits and hyphens, 1 to 64.</summary>
    public static bool ValidKey(string key) =>
        key.Length is >= 1 and <= 64 && key.All(c => c is >= 'a' and <= 'z' or >= '0' and <= '9' or '-');

    /// <summary>The engine's words for the project actions.</summary>
    public static string Explain(string code, string message) => code switch
    {
        "unknown_project" => Loc.T("Ese proyecto ya no está en el catálogo: se volvió a leer la lista."),
        "project_conflict" => Loc.T("Ya hay un proyecto con ese nombre."),
        "invalid_tag" => Loc.T("El nombre necesita al menos una letra o un número, hasta 160."),
        "project_key_taken" => Loc.T("Esa clave ya la usa otro proyecto: una clave usada no vuelve a servir."),
        "invalid_project_key" => Loc.T("La clave lleva minúsculas, números y guiones, hasta 64."),
        "invalid_project" => Loc.T("«finales» reúne entregas: no se vincula con otro proyecto."),
        "job_busy" => Loc.T("Otra operación de media está en curso. Intenta de nuevo al terminar."),
        "not_ported" => Loc.T("Esta versión del motor todavía no hace esto en este sistema."),
        _ => message,
    };
}
