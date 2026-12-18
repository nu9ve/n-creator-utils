using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Nu9ve.Commands;

/// <summary>
/// The problem codes of nu9ve-commands-v1 §2, as the reference writes them (<c>catalog_problem</c> in
/// scripts/commands-examples.py, <c>CommandProblem</c> in Nu9veCommands). <see cref="TooLarge"/> and
/// <see cref="NotJson"/> come before the contract's list, as there.
/// </summary>
public static class CommandProblems
{
    public const string TooLarge = "too_large";
    public const string NotJson = "not_json";
    public const string NotObject = "not_object";
    public const string MissingField = "missing_field";
    public const string WrongType = "wrong_type";
    public const string UnknownContract = "unknown_contract";
    public const string BadRevision = "bad_revision";
    public const string TooMany = "too_many";
    public const string BadId = "bad_id";
    public const string DuplicateId = "duplicate_id";
    public const string BadTitle = "bad_title";
    public const string BadGroup = "bad_group";
    public const string BadKind = "bad_kind";
    public const string BadLevel = "bad_level";
    public const string BadShort = "bad_short";
    public const string BadSchema = "bad_schema";
    public const string BadArguments = "bad_arguments";
    public const string BadRun = "bad_run";
    public const string BadOrigin = "bad_origin";
    public const string GestureRuns = "gesture_runs";
    public const string McpWithoutRun = "mcp_without_run";
    public const string IrreversibleNotAct = "irreversible_not_act";
    public const string NameCollision = "name_collision";
}

/// <summary>
/// The rules of a command catalog (nu9ve-commands-v1 §1 and §2) and its faces (§4), the same as the reference and as
/// <c>Nu9veCommands</c> in Swift: <see cref="Problem(string)"/> gives the first problem of the <c>data</c> of a
/// <c>commands</c> reply, in the contract's order, or null when it is valid. A client checks the catalog once per
/// revision and then reads the fields it shows; unknown fields are ignored, in the catalog and in each command.
/// </summary>
public static class CommandCatalogRules
{
    public const string Contract = "nu9ve-commands/1";

    /// <summary>What an engine that serves <c>commands</c> lists in <c>engine_info</c> and in its registry record.</summary>
    public const string Capability = "commands_v1";

    /// <summary>§2: at most this many commands.</summary>
    public const int MaxCommands = 1000;

    /// <summary>§2: the whole catalog, as UTF-8 text, at most this many bytes.</summary>
    public const int MaxBytes = 512 * 1024;

    public static IReadOnlyList<string> Kinds { get; } = ["trigger", "continuous", "gesture"];
    public static IReadOnlyList<string> Levels { get; } = ["read", "show", "edit", "act"];

    /// <summary>§2 on the text of the reply's <c>data</c>.</summary>
    public static string? Problem(string text) => Problem(Encoding.UTF8.GetBytes(text));

    /// <summary>§2 on the <c>data</c> of a reply already parsed (written back compactly, then checked).</summary>
    public static string? Problem(JsonNode? data) =>
        data is null ? CommandProblems.NotObject : Problem(Encoding.UTF8.GetBytes(data.ToJsonString(Unescaped)));

    // Written as it came: escaping every non-ASCII character would make a catalog near the cap look too large.
    static readonly JsonSerializerOptions Unescaped = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    /// <summary>§2 on the UTF-8 bytes of the reply's <c>data</c>. Bytes that are not UTF-8 JSON are <c>not_json</c>.</summary>
    public static string? Problem(ReadOnlyMemory<byte> utf8)
    {
        if (utf8.Length > MaxBytes) return CommandProblems.TooLarge;
        JsonDocument doc;
        try
        {
            doc = JsonDocument.Parse(utf8);
        }
        catch (JsonException)
        {
            return CommandProblems.NotJson;
        }
        using (doc)
        {
            try
            {
                return CatalogProblem(doc.RootElement);
            }
            catch (InvalidOperationException)
            {
                // A string with a lone surrogate cannot be read as text.
                return CommandProblems.NotJson;
            }
        }
    }

    /// <summary>§4: the MCP tool name, the id with <c>.</c> changed to <c>_</c>, without the app prefix.</summary>
    public static string ToolName(string id) => id.Replace('.', '_');

    /// <summary>§4: the input schema of a command without one.</summary>
    public static JsonObject EmptyInputSchema() =>
        new() { ["type"] = "object", ["properties"] = new JsonObject(), ["additionalProperties"] = false };

    /// <summary>
    /// §4 for a catalog that passed <see cref="Problem(string)"/>: <c>mcp_tools</c> (one per command with
    /// <c>mcp: true</c>: name, title, level, input_schema, method, confirm_in_app), <c>surface_catalog</c> (every
    /// trigger and continuous: id, title, group, kind, and arguments when it has them) and <c>flow_nodes</c> (the ids
    /// with <c>run</c> that are not a gesture), in catalog order, as the reference writes them.
    /// </summary>
    public static JsonObject Faces(JsonNode catalog)
    {
        var tools = new JsonArray();
        var surface = new JsonArray();
        var nodes = new JsonArray();
        foreach (var node in catalog["commands"]!.AsArray())
        {
            var command = node!.AsObject();
            var id = command["id"]!.GetValue<string>();
            var kind = command["kind"]!.GetValue<string>();
            var run = command["run"] as JsonObject;
            if (command["mcp"] is JsonValue mcp && mcp.GetValueKind() == JsonValueKind.True && run is not null)
                tools.Add(new JsonObject
                {
                    ["name"] = ToolName(id),
                    ["title"] = command["title"]!.GetValue<string>(),
                    ["level"] = command["level"]!.GetValue<string>(),
                    ["input_schema"] = command["input_schema"]?.DeepClone() ?? EmptyInputSchema(),
                    ["method"] = run["method"]!.GetValue<string>(),
                    ["confirm_in_app"] = command["irreversible"] is JsonValue irreversible && irreversible.GetValueKind() == JsonValueKind.True,
                });
            if (kind == "gesture") continue;
            var entry = new JsonObject
            {
                ["id"] = id,
                ["title"] = command["title"]!.GetValue<string>(),
                ["group"] = command["group"]!.GetValue<string>(),
                ["kind"] = kind,
            };
            if (command.ContainsKey("arguments")) entry["arguments"] = command["arguments"]!.DeepClone();
            surface.Add(entry);
            if (run is not null) nodes.Add(id);
        }
        return new JsonObject { ["mcp_tools"] = tools, ["surface_catalog"] = surface, ["flow_nodes"] = nodes };
    }

    enum FieldType { String, Bool, Object, Array }

    static readonly (string Name, FieldType Type)[] Required =
    [
        ("id", FieldType.String), ("title", FieldType.String), ("group", FieldType.String), ("kind", FieldType.String),
        ("level", FieldType.String),
    ];

    static readonly (string Name, FieldType Type)[] Optional =
    [
        ("irreversible", FieldType.Bool), ("short", FieldType.String), ("keys", FieldType.String),
        ("input_schema", FieldType.Object), ("output_schema", FieldType.Object), ("arguments", FieldType.Array),
        ("long", FieldType.Bool), ("run", FieldType.Object), ("mcp", FieldType.Bool), ("origin", FieldType.String),
    ];

    static bool Has(JsonElement value, FieldType type) => type switch
    {
        FieldType.String => value.ValueKind == JsonValueKind.String,
        FieldType.Bool => value.ValueKind is JsonValueKind.True or JsonValueKind.False,
        FieldType.Object => value.ValueKind == JsonValueKind.Object,
        _ => value.ValueKind == JsonValueKind.Array,
    };

    static bool IsTrue(JsonElement command, string name) =>
        command.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.True;

    static string? CatalogProblem(JsonElement catalog)
    {
        if (catalog.ValueKind != JsonValueKind.Object) return CommandProblems.NotObject;
        foreach (var (name, type) in new[] { ("contract", FieldType.String), ("revision", FieldType.String), ("commands", FieldType.Array) })
        {
            if (!catalog.TryGetProperty(name, out var field)) return CommandProblems.MissingField;
            if (!Has(field, type)) return CommandProblems.WrongType;
        }
        if (catalog.GetProperty("contract").GetString() != Contract) return CommandProblems.UnknownContract;
        if (!TextOk(catalog.GetProperty("revision").GetString(), 64)) return CommandProblems.BadRevision;
        var commands = catalog.GetProperty("commands");
        if (commands.GetArrayLength() > MaxCommands) return CommandProblems.TooMany;
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var toolNames = new List<string>();
        foreach (var command in commands.EnumerateArray())
        {
            if (CommandProblem(command, seen) is { } problem) return problem;
            var id = command.GetProperty("id").GetString()!;
            seen.Add(id);
            if (IsTrue(command, "mcp")) toolNames.Add(ToolName(id));
        }
        return toolNames.Count != toolNames.Distinct(StringComparer.Ordinal).Count() ? CommandProblems.NameCollision : null;
    }

    static string? CommandProblem(JsonElement command, HashSet<string> seen)
    {
        if (command.ValueKind != JsonValueKind.Object) return CommandProblems.WrongType;
        foreach (var (name, type) in Required)
        {
            if (!command.TryGetProperty(name, out var field)) return CommandProblems.MissingField;
            if (!Has(field, type)) return CommandProblems.WrongType;
        }
        foreach (var (name, type) in Optional)
            if (command.TryGetProperty(name, out var field) && !Has(field, type)) return CommandProblems.WrongType;

        var id = command.GetProperty("id").GetString()!;
        if (CodePoints(id) > 64 || !IdOk(id)) return CommandProblems.BadId;
        if (seen.Contains(id)) return CommandProblems.DuplicateId;
        if (!TextOk(command.GetProperty("title").GetString(), 120)) return CommandProblems.BadTitle;
        if (!TextOk(command.GetProperty("group").GetString(), 64)) return CommandProblems.BadGroup;
        var kind = command.GetProperty("kind").GetString()!;
        if (!Kinds.Contains(kind)) return CommandProblems.BadKind;
        var level = command.GetProperty("level").GetString()!;
        if (!Levels.Contains(level)) return CommandProblems.BadLevel;
        if (command.TryGetProperty("short", out var shortText) && !TextOk(shortText.GetString(), 24)) return CommandProblems.BadShort;
        foreach (var name in new[] { "input_schema", "output_schema" })
            if (command.TryGetProperty(name, out var schema)
                && !(schema.TryGetProperty("type", out var type) && type.ValueKind == JsonValueKind.String && type.GetString() == "object"))
                return CommandProblems.BadSchema;
        if (command.TryGetProperty("arguments", out var arguments) && !ArgumentsOk(arguments)) return CommandProblems.BadArguments;
        var runs = command.TryGetProperty("run", out var run);
        if (runs && !(run.TryGetProperty("method", out var method) && method.ValueKind == JsonValueKind.String && MethodOk(method.GetString()!)))
            return CommandProblems.BadRun;
        if (command.TryGetProperty("origin", out var origin) && origin.GetString() is { } from && from != "app" && !ExtensionOriginOk(from))
            return CommandProblems.BadOrigin;
        var mcp = IsTrue(command, "mcp");
        if (kind == "gesture" && (runs || mcp)) return CommandProblems.GestureRuns;
        if (mcp && !runs) return CommandProblems.McpWithoutRun;
        if (IsTrue(command, "irreversible") && level != "act") return CommandProblems.IrreversibleNotAct;
        return null;
    }

    static int CodePoints(string text) => text.EnumerateRunes().Count();

    /// <summary>1 to <paramref name="longest"/> code points, none of them a C0 or C1 control or DEL.</summary>
    public static bool TextOk(string? text, int longest)
    {
        if (text is null) return false;
        var count = 0;
        foreach (var rune in text.EnumerateRunes())
        {
            if (rune.Value < 0x20 || rune.Value is >= 0x7F and < 0xA0) return false;
            count++;
        }
        return count >= 1 && count <= longest;
    }

    static bool ArgumentsOk(JsonElement arguments)
    {
        if (arguments.GetArrayLength() > 128) return false;
        foreach (var argument in arguments.EnumerateArray())
        {
            if (argument.ValueKind != JsonValueKind.Object) return false;
            if (!argument.TryGetProperty("value", out var value) || value.ValueKind != JsonValueKind.String || value.GetString()!.Length == 0)
                return false;
            if (!argument.TryGetProperty("title", out var title) || title.ValueKind != JsonValueKind.String || !TextOk(title.GetString(), 120))
                return false;
        }
        return true;
    }

    static bool Lower(char c) => c is >= 'a' and <= 'z';
    static bool Digit(char c) => c is >= '0' and <= '9';

    /// <summary><c>[a-z][a-z0-9_]*</c></summary>
    static bool WordOk(ReadOnlySpan<char> word)
    {
        if (word.Length == 0 || !Lower(word[0])) return false;
        foreach (var c in word[1..])
            if (!(Lower(c) || Digit(c) || c == '_')) return false;
        return true;
    }

    /// <summary><c>[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+</c>: what a command id must be (§1).</summary>
    public static bool IdOk(string id)
    {
        var parts = id.Split('.');
        return parts.Length >= 2 && parts.All(part => WordOk(part));
    }

    /// <summary><c>[a-z][a-z0-9_]{0,63}</c>: what <c>run.method</c> must be (§1).</summary>
    public static bool MethodOk(string method) => method.Length <= 64 && WordOk(method);

    /// <summary><c>extension:[a-z0-9][a-z0-9.-]{0,63}</c></summary>
    static bool ExtensionOriginOk(string origin)
    {
        const string prefix = "extension:";
        if (!origin.StartsWith(prefix, StringComparison.Ordinal)) return false;
        var rest = origin.AsSpan(prefix.Length);
        if (rest.Length is 0 or > 64 || !(Lower(rest[0]) || Digit(rest[0]))) return false;
        foreach (var c in rest[1..])
            if (!(Lower(c) || Digit(c) || c is '.' or '-')) return false;
        return true;
    }
}
