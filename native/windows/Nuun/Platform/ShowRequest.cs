namespace Nuun.Platform;

/// <summary>
/// nu9ve-mcp-v1 §2, «Mostrar»: a `nuun://show?view=…` request, the pair of NuunCore/ShowRequest.swift with the same
/// rules. It only changes what is on screen (view, search text, disk and folder); anything that is not a valid
/// request is null and ignored. The agent's <see cref="Note"/> is data: shown verbatim, never followed.
/// </summary>
public sealed record ShowRequest(string View, string? Query = null, string? Target = null, string? Path = null, string? Note = null)
{
    public const string Scheme = "nuun";
    public static readonly IReadOnlyList<string> Views = (string[])["home", "ingest", "flows", "projects", "files", "disks", "controllers", "activity", "settings"];
    const int MaxQuery = 300, MaxTarget = 200, MaxPath = 1024, MaxNote = 300;
    static readonly string[] Names = ["view", "query", "target", "path", "note"];

    /// <summary>The request in <paramref name="text"/>, or null: another scheme or host, an unknown view, a value that does
    /// not belong to the view, a repeated or unknown parameter, or text out of bounds.</summary>
    public static ShowRequest? Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text) || !Uri.TryCreate(text.Trim(), UriKind.Absolute, out var url)) return null;
        return Parse(url);
    }

    public static ShowRequest? Parse(Uri url)
    {
        if (!string.Equals(url.Scheme, Scheme, StringComparison.OrdinalIgnoreCase)
            || !string.Equals(url.Host, "show", StringComparison.OrdinalIgnoreCase)
            || url.AbsolutePath is not ("" or "/")
            || url.Query.Length < 2) return null;
        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var pair in url.Query[1..].Split('&'))
        {
            var equals = pair.IndexOf('=');
            if (equals <= 0) return null;
            // As URLComponents on Mac: percent-escapes decode, «+» stays a plus.
            var name = Uri.UnescapeDataString(pair[..equals]);
            var value = Uri.UnescapeDataString(pair[(equals + 1)..]);
            if (!Names.Contains(name) || !values.TryAdd(name, value)) return null;
        }
        if (!values.TryGetValue("view", out var view) || !Views.Contains(view)) return null;
        values.TryGetValue("query", out var query);
        values.TryGetValue("target", out var target);
        values.TryGetValue("path", out var path);
        values.TryGetValue("note", out var note);
        if (query is not null && view is not ("projects" or "files")) return null;
        if ((target is not null || path is not null) && view != "disks") return null;
        if (path is not null && target is null) return null;
        if (!Visible(query, MaxQuery) || !Visible(target, MaxTarget) || !Visible(path, MaxPath) || !Visible(note, MaxNote)) return null;
        if (path is not null && !Relative(path)) return null;
        return new ShowRequest(view, query, target, path, note);
    }

    /// <summary>Visible text within its bound: no control or bidirectional characters (as the MCP's `_untrusted` fields).</summary>
    static bool Visible(string? value, int bound) =>
        value is null || (value.Length <= bound && !value.Any(c => char.IsControl(c)
            || c is >= '\u200B' and <= '\u200F' or >= '\u202A' and <= '\u202E' or >= '\u2066' and <= '\u2069' or '\uFEFF'));

    /// <summary>The engine's rule for an index path: empty, or parts without `.`, `..` or `/` at the start.</summary>
    static bool Relative(string path) =>
        path.Length == 0 || (!path.StartsWith('/') && path.Split('/').All(part => part is not ("" or "." or "..")));

    /// <summary>The place in the window, in the target words <see cref="Activation.Go"/> understands.</summary>
    public string Destination => View switch
    {
        "projects" or "files" or "disks" or "controllers" or "activity" => "library:" + View,
        _ => View,
    };
}
