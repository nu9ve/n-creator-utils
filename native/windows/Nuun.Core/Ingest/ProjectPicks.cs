using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.Ingest;

/// <summary>One project the engine offers for a field (`project_picks` → `projects[]`).</summary>
public sealed record ProjectPick(string Key, string Project, bool Pinned, string State, bool Draft, bool MatchedAlias,
    IReadOnlyList<string> Aliases, bool SuggestPin)
{
    public static ProjectPick Parse(JsonNode? node) => new(J.S(node, "key"), J.S(node, "project"), J.B(node, "pinned"),
        J.S(node, "state"), J.B(node, "draft"), J.B(node, "matched_alias"), J.Strings(node, "aliases"), J.B(node, "suggest_pin"));

    public bool Finished => State == "finished";

    /// <summary>Why it is there, after the name: «terminado», «en pausa», «sin respaldo aún».</summary>
    public string? Note => State switch
    {
        "finished" => Loc.T("terminado"),
        "paused" => Loc.T("en pausa"),
        _ => Draft ? Loc.T("sin respaldo aún") : null,
    };

    /// <summary>«antes «X»» when the typed text matched an old name.</summary>
    public string? Alias(string typed)
    {
        if (!MatchedAlias) return null;
        var wanted = ProjectPicks.Fold(typed);
        return Aliases.FirstOrDefault(a => ProjectPicks.Fold(a).Contains(wanted, StringComparison.Ordinal)) ?? Aliases.FirstOrDefault();
    }
}

/// <summary>What `project_picks` answered for one field: the projects in order and whether the typed name is one.</summary>
public sealed record ProjectPicks(IReadOnlyList<ProjectPick> Projects, bool Exact)
{
    public static readonly ProjectPicks Empty = new([], false);

    public static ProjectPicks Parse(JsonNode? node) => new(J.Arr(node, "projects").Select(ProjectPick.Parse).ToList(), J.B(node, "exact"));

    /// <summary>The engine's parameters: the typed text, the names to put first after the pinned ones, a limit.</summary>
    public static JsonObject Parameters(string query, IEnumerable<string> prefer, int limit) => new()
    {
        ["query"] = query.Trim(),
        ["prefer"] = new JsonArray(prefer.Where(p => p.Length > 0).Distinct().Select(p => (JsonNode?)JsonValue.Create(p)).ToArray()),
        ["limit"] = limit,
    };

    /// <summary>As the engine folds names: lowercase, without accents, separators as one «-».</summary>
    public static string Fold(string text)
    {
        var decomposed = text.ToLowerInvariant().Normalize(NormalizationForm.FormD);
        var plain = new StringBuilder(decomposed.Length);
        foreach (var c in decomposed)
            if (CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark) plain.Append(c);
        return Separators().Replace(plain.ToString().Normalize(NormalizationForm.FormC), "-").Trim('-');
    }

    static Regex? separators;
    static Regex Separators() => separators ??= new Regex(@"[\s_./-]+", RegexOptions.CultureInvariant);
}
