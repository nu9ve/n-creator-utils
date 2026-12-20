using System.Text.Json.Nodes;
using Nu9ve.Json;

namespace Nu9ve.Commands;

/// <summary>
/// One command of a catalog that passed <see cref="CommandCatalogRules.Problem(string)"/> (nu9ve-commands-v1 §1), with
/// the fields a reader shows: the menu, the palette, the shortcuts view and the accelerators. <see cref="Fields"/> keeps
/// the whole command as it came, an app's own fields included (a help line, a scope).
/// </summary>
public sealed record CatalogCommand(string Id, string Title, string Group, string Kind, string Level)
{
    public string? Short { get; init; }
    /// <summary>The default keys as the catalog writes them (<c>⇧⌘Z</c>, or a gesture's words).</summary>
    public string? Keys { get; init; }
    public bool Irreversible { get; init; }
    public bool Long { get; init; }
    public bool Mcp { get; init; }
    /// <summary><c>run.method</c>; null for a command only the interface runs.</summary>
    public string? RunMethod { get; init; }
    public string Origin { get; init; } = "app";
    /// <summary>The command as read. Treat it as read-only.</summary>
    public JsonObject Fields { get; init; } = new();

    public bool IsGesture => Kind == "gesture";

    /// <summary>The default keys as a shortcut; null without keys or when they are not one (a gesture).</summary>
    public KeyShortcut? Shortcut => KeyShortcut.Read(Keys);

    /// <summary>A string field of the command that the contract does not name (<c>help</c>), or null.</summary>
    public string? Extra(string name) => CanonicalJson.StringValue(Fields[name]);

    /// <summary>A command written by hand, for an app that declares its catalog in code and for tests.</summary>
    public static CatalogCommand Make(string id, string title, string group, string? keys = null, string? shortText = null,
        string kind = "trigger", string level = "show") =>
        new(id, title, group, kind, level) { Keys = keys, Short = shortText };
}

/// <summary>Reading the commands of a catalog, and its groups.</summary>
public static class CatalogCommands
{
    /// <summary>
    /// The commands of a <c>commands</c> reply's <c>data</c>, after checking it (§2). False, with the problem, when it is
    /// not valid: the caller keeps the catalog it had.
    /// </summary>
    public static bool TryRead(string text, out CatalogCommand[] commands, out string? problem)
    {
        commands = Array.Empty<CatalogCommand>();
        problem = CommandCatalogRules.Problem(text);
        if (problem is not null) return false;
        commands = Read(JsonNode.Parse(text)!);
        return true;
    }

    /// <summary>The commands of a catalog already checked (§2), in order.</summary>
    public static CatalogCommand[] Read(JsonNode catalog) =>
        catalog["commands"]!.AsArray().Select(node => FromJson(node!.AsObject())).ToArray();

    static CatalogCommand FromJson(JsonObject command) =>
        new(Text(command, "id")!, Text(command, "title")!, Text(command, "group")!, Text(command, "kind")!, Text(command, "level")!)
        {
            Short = Text(command, "short"),
            Keys = Text(command, "keys"),
            Irreversible = IsTrue(command, "irreversible"),
            Long = IsTrue(command, "long"),
            Mcp = IsTrue(command, "mcp"),
            RunMethod = command["run"] is JsonObject run ? Text(run, "method") : null,
            Origin = Text(command, "origin") ?? "app",
            Fields = (JsonObject)command.DeepClone(),
        };

    static string? Text(JsonObject node, string name) => CanonicalJson.StringValue(node[name]);

    static bool IsTrue(JsonObject node, string name) =>
        node[name] is JsonValue value && value.GetValueKind() == System.Text.Json.JsonValueKind.True;

    /// <summary>
    /// The groups in the order the catalog first names them, each with its commands in catalog order: the «por tarea»
    /// view of the shortcuts panel (interaction §5) and a menu per group.
    /// </summary>
    public static CommandGroup[] Groups(IEnumerable<CatalogCommand> commands)
    {
        var order = new List<string>();
        var byGroup = new Dictionary<string, List<CatalogCommand>>(StringComparer.Ordinal);
        foreach (var command in commands)
        {
            if (!byGroup.TryGetValue(command.Group, out var list))
            {
                order.Add(command.Group);
                byGroup[command.Group] = list = new List<CatalogCommand>();
            }
            list.Add(command);
        }
        return order.Select(name => new CommandGroup(name, byGroup[name].ToArray())).ToArray();
    }
}

/// <summary>A group of the catalog with its commands in order.</summary>
public sealed record CommandGroup(string Name, CatalogCommand[] Commands);
