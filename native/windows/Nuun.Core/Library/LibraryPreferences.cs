using System.Text.Json;
using System.Text.Json.Nodes;

namespace Nuun.Core.Library;

/// <summary>
/// The spacing tokens of Nu9ve.WinUI (Themes/Nu9ve.xaml `Space4…Space32`), for pages built in code. The same
/// values as the XAML resources; a page uses these names, never loose numbers.
/// </summary>
public static class Space
{
    public const double S2 = 2;
    public const double S4 = 4;
    public const double S8 = 8;
    public const double S12 = 12;
    public const double S16 = 16;
    public const double S24 = 24;
    public const double S32 = 32;
}

/// <summary>
/// What Biblioteca remembers between launches, as the Mac app's `@AppStorage` keys (`projectsKind`,
/// `projectFilter`, `projectFacet`, `projectLayout`, `codeProjectFilter`, `codeProjectOrder`). Pure: the page reads
/// and writes the text through the shell's storage (`library.json`).
/// </summary>
public sealed class LibraryPreferences
{
    public const string FileName = "library.json";

    /// <summary>«media» or «code».</summary>
    public string ProjectsKind { get; set; } = "media";
    public string ProjectFilter { get; set; } = "progress";
    public string ProjectFacet { get; set; } = "";
    /// <summary>«list» or «grid».</summary>
    public string ProjectLayout { get; set; } = "list";
    public string CodeFilter { get; set; } = "all";
    public string CodeOrder { get; set; } = "recent";
    /// <summary>The editor a repo opens with (an .exe the person chose); empty until chosen.</summary>
    public string CodeEditor { get; set; } = "";

    public static LibraryPreferences Parse(string? text)
    {
        var preferences = new LibraryPreferences();
        if (string.IsNullOrWhiteSpace(text)) return preferences;
        JsonNode? node;
        try { node = JsonNode.Parse(text); }
        catch (JsonException) { return preferences; }
        string Pick(string key, string fallback, params string[] allowed)
        {
            var value = J.S(node, key);
            return value.Length > 0 && (allowed.Length == 0 || allowed.Contains(value)) ? value : fallback;
        }
        preferences.ProjectsKind = Pick("projects_kind", "media", "media", "code");
        preferences.ProjectFilter = Pick("project_filter", "progress", ProjectIndex.FilterKeys);
        preferences.ProjectFacet = J.S(node, "project_facet");
        preferences.ProjectLayout = Pick("project_layout", "list", "list", "grid");
        preferences.CodeFilter = Pick("code_filter", "all", CodeProjects.FilterKeys);
        preferences.CodeOrder = Pick("code_order", "recent", "recent", "pending", "name");
        preferences.CodeEditor = J.S(node, "code_editor");
        return preferences;
    }

    public string Serialize() => new JsonObject
    {
        ["projects_kind"] = ProjectsKind,
        ["project_filter"] = ProjectFilter,
        ["project_facet"] = ProjectFacet,
        ["project_layout"] = ProjectLayout,
        ["code_filter"] = CodeFilter,
        ["code_order"] = CodeOrder,
        ["code_editor"] = CodeEditor,
    }.ToJsonString();
}
