using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Nu9ve.Json;

namespace Nu9ve.Workspace;

// nu9ve-workspace-v1 §2–§4 · origen: swift/Sources/Nu9veWorkspace/PanelLayout.swift y MosaicLayout.swift. The layout
// record: read field by field, keys it does not know kept and written back as they came, written as canonical JSON
// (nu9ve-json-v1), so a layout read and written again gives the same bytes the Swift module and the engine write. All
// operations are pure: each returns a new layout. An app with richer panels (its sources, its filters) keeps them in
// the panel's options or in its own keys, which travel untouched (§4).

/// <summary>
/// One panel: which renderer draws it (<see cref="Kind"/>, a key of the app's registry), its title and its options.
/// Immutable; equal when its canonical JSON is. <see cref="Options"/> and <see cref="Unknown"/> are read-only by
/// convention: change them with <c>with</c> and a new object.
/// </summary>
public sealed record WorkspacePanel
{
    public WorkspacePanel(string id, string kind, string title = "", JsonObject? options = null, JsonObject? unknown = null)
    {
        Id = id;
        Kind = kind;
        Title = title;
        Options = options ?? new JsonObject();
        Unknown = unknown ?? new JsonObject();
    }

    public string Id { get; init; }
    /// <summary>The renderer's key in the app's registry (<c>viewer</c>, <c>timeline</c>…).</summary>
    public string Kind { get; init; }
    /// <summary>What the header says. Empty: the renderer's own title.</summary>
    public string Title { get; init; }
    /// <summary>The renderer's options; each renderer documents its keys. Kept whole, never read by the module.</summary>
    public JsonObject Options { get; init; }
    /// <summary>What the panel had that this version does not read, written back as it came.</summary>
    public JsonObject Unknown { get; init; }

    internal static readonly HashSet<string> KnownKeys = ["id", "kind", "title", "options"];

    /// <summary><c>id</c> and <c>kind</c> as §2 asks: 1 to 64 characters of <c>[A-Za-z0-9_.:-]</c>.</summary>
    public static bool IsValidName(string? name) =>
        name is { Length: >= 1 and <= 64 } && name.All(c => c is (>= '0' and <= '9') or (>= 'A' and <= 'Z') or (>= 'a' and <= 'z') or '_' or '.' or ':' or '-');

    /// <summary>The panel on the wire: its unknown keys, then <c>id</c>, <c>kind</c>, and <c>title</c> and <c>options</c>
    /// when they say something.</summary>
    public JsonObject ToJson()
    {
        var fields = (JsonObject)Unknown.DeepClone();
        fields["id"] = Id;
        fields["kind"] = Kind;
        if (Title.Length > 0) fields["title"] = Title;
        if (Options.Count > 0) fields["options"] = Options.DeepClone();
        return fields;
    }

    public bool Equals(WorkspacePanel? other) => other is not null && CanonicalJson.Write(ToJson()) == CanonicalJson.Write(other.ToJson());

    public override int GetHashCode() => CanonicalJson.Write(ToJson()).GetHashCode(StringComparison.Ordinal);

    public override string ToString() => CanonicalJson.Write(ToJson());
}

/// <summary>The codes of §4, in the order they are checked.</summary>
public static class PanelLayoutProblems
{
    public const string NotJson = "not_json";
    public const string NotObject = "not_object";
    public const string BadVersion = "bad_version";
    public const string BadRoot = "bad_root";
    public const string BadPanels = "bad_panels";
    public const string BadPanel = "bad_panel";
    public const string DuplicateId = "duplicate_id";
    public const string BadPinned = "bad_pinned";
    public const string BadHidden = "bad_hidden";
    public const string BadFocused = "bad_focused";

    public static IReadOnlyList<string> All { get; } =
        [NotJson, NotObject, BadVersion, BadRoot, BadPanels, BadPanel, DuplicateId, BadPinned, BadHidden, BadFocused];
}

/// <summary>Why a saved layout cannot be read (§4): the first problem found, with its code from <see cref="PanelLayoutProblems"/>.</summary>
public sealed class PanelLayoutException(string code, string message) : Exception($"{code}: {message}")
{
    public string Code { get; } = code;
}

/// <summary>
/// A saved layout (§2): version 1, the tree, its panels, the pinned ones, the hidden ones and the focused one, and the
/// keys this version does not read. Immutable; equal when its canonical bytes are. Read it with <see cref="Parse(byte[])"/>
/// or <see cref="Read"/>, write it with <see cref="ToBytes"/>.
/// </summary>
public sealed record PanelLayout
{
    /// <summary>§2: the <c>version</c> this module reads and writes.</summary>
    public const int CurrentVersion = 1;

    public int Version { get; init; } = CurrentVersion;
    /// <summary>The tree, or null without panels.</summary>
    public MosaicNode? Root { get; init; }
    public IReadOnlyList<WorkspacePanel> Panels { get; init; } = [];
    /// <summary>Panels the app keeps in view (a dock, a fixed view).</summary>
    public IReadOnlyList<string> Pinned { get; init; } = [];
    /// <summary>Panels kept in the tree with their place and share but not drawn (§3 «Ocultos»).</summary>
    public IReadOnlyList<string> Hidden { get; init; } = [];
    /// <summary>The panel with the focus; null: the first one.</summary>
    public string? Focused { get; init; }
    /// <summary>What the layout had that this version does not read, written back as it came.</summary>
    public JsonObject Unknown { get; init; } = new();

    /// <summary>One panel filling the space.</summary>
    public static PanelLayout Single(WorkspacePanel panel) => new() { Root = MosaicNode.Panel(panel.Id), Panels = [panel], Focused = panel.Id };

    // ----- Reading the layout -----

    public WorkspacePanel? Panel(string? id) => id is null ? null : Panels.FirstOrDefault(p => p.Id == id);

    /// <summary>The focused panel, or the first one.</summary>
    public WorkspacePanel? FocusedPanel => Panel(Focused) ?? Panels.FirstOrDefault();

    /// <summary>The hidden panels as a set, as the tree's functions take them.</summary>
    public IReadOnlySet<string> Hiding => new HashSet<string>(Hidden);

    /// <summary>Whether a panel of the tree is drawn.</summary>
    public bool IsShown(string id) => Root?.Contains(id) == true && !Hidden.Contains(id);

    /// <summary>A free id: <c>p</c> and the next number.</summary>
    public string NextPanelId()
    {
        var used = Panels.Select(p => p.Id).ToHashSet();
        var next = Panels.Select(p => p.Id.StartsWith('p') && int.TryParse(p.Id.AsSpan(1), NumberStyles.None, CultureInfo.InvariantCulture, out var n) ? n : 0)
            .DefaultIfEmpty(0).Max() + 1;
        while (used.Contains($"p{next}")) next++;
        return $"p{next}";
    }

    /// <summary>
    /// §3: unique ids, every panel in the tree and every id of the tree a panel, at most 12, depth within the limit,
    /// version 1.
    /// </summary>
    public bool IsValid
    {
        get
        {
            var ids = Panels.Select(p => p.Id).ToList();
            if (ids.Distinct().Count() != ids.Count || ids.Count > MosaicNode.MaxPanels || Version != CurrentVersion) return false;
            if (Root is null) return ids.Count == 0;
            var tree = Root.PanelIds;
            return tree.Distinct().Count() == tree.Count && tree.ToHashSet().SetEquals(ids) && Root.Depth <= MosaicNode.MaxDepth;
        }
    }

    // ----- Repair -----

    /// <summary>
    /// §3 «Reparar»: the tree normalized, ids of the tree without a panel dropped, panels missing from it added below the
    /// last one, excess and the deepest removed, pins and hidden kept only if present and without repeats, never every
    /// panel hidden, and the focus on a panel shown.
    /// </summary>
    public PanelLayout Normalized()
    {
        var seen = new HashSet<string>();
        var panels = Panels.Where(p => seen.Add(p.Id)).ToList();
        var root = Root?.Normalized();
        var known = panels.Select(p => p.Id).ToHashSet();
        foreach (var id in root?.PanelIds ?? [])
            if (!known.Contains(id)) root = root?.Removing(id);
        foreach (var spec in panels)
        {
            if (root?.Contains(spec.Id) == true) continue;
            if (root is null) root = MosaicNode.Panel(spec.Id);
            else if (root.PanelIds.Count > 0) root = root.Inserting(spec.Id, root.PanelIds[^1], MosaicEdge.Bottom);
        }
        var order = root?.PanelIds ?? [];
        if (order.Count > MosaicNode.MaxPanels || (root?.Depth ?? 0) > MosaicNode.MaxDepth)
        {
            foreach (var id in order.Skip(MosaicNode.MaxPanels)) root = root?.Removing(id);
            while (root is { } current && current.Depth > MosaicNode.MaxDepth && current.PanelIds.Count > 0)
                root = current.Removing(current.PanelIds[^1]);
            order = root?.PanelIds ?? [];
        }
        var inTree = order.ToHashSet();
        var pinned = Pinned.Where(inTree.Contains).Distinct().ToList();
        var hiding = Hidden.Where(inTree.Contains).Distinct().ToList();
        // Never every panel hidden: the one in focus (or the first) comes back.
        if (order.Count > 0 && hiding.Count == order.Count)
        {
            var back = Focused is { } f && inTree.Contains(f) ? f : order[0];
            hiding.Remove(back);
        }
        var shown = order.Where(id => !hiding.Contains(id)).ToList();
        return this with
        {
            Version = CurrentVersion,
            Root = root,
            Panels = panels.Where(p => inTree.Contains(p.Id)).ToList(),
            Pinned = pinned,
            Hidden = hiding,
            Focused = Focused is { } focused && shown.Contains(focused) ? focused : shown.FirstOrDefault(),
        };
    }

    // ----- Changes (each returns a new layout) -----

    /// <summary>
    /// Hides or shows a panel (§3 «Ocultos»): it keeps its place and share in the tree. The last panel shown is never
    /// hidden; a hidden panel in focus passes the focus to the next one shown. False (and <paramref name="next"/> the same
    /// layout) when nothing changed.
    /// </summary>
    public bool TrySetHidden(string id, bool hide, out PanelLayout next)
    {
        next = this;
        if (Root is not { } root || !root.Contains(id) || Hidden.Contains(id) == hide) return false;
        if (hide)
        {
            var hiding = Hiding;
            if (root.ShownPanelIds(hiding).Count <= 1) return false;
            var after = root.PanelAfter(id, hiding: hiding);
            next = this with
            {
                Hidden = [.. Hidden, id],
                Focused = Focused == id || Focused is null ? after : Focused,
            };
        }
        else
        {
            next = this with { Hidden = Hidden.Where(h => h != id).ToList() };
        }
        return true;
    }

    /// <summary>Shows a hidden panel, or hides a shown one.</summary>
    public bool TryToggleHidden(string id, out PanelLayout next) => TrySetHidden(id, !Hidden.Contains(id), out next);

    /// <summary>
    /// Adds a panel beside <paramref name="target"/> (or the focused one, or the last), on <paramref name="edge"/> or,
    /// when that would nest too deep, across it, and gives it the focus. False when the layout is full or the id is taken.
    /// </summary>
    public bool TryAdd(WorkspacePanel spec, out PanelLayout next, string? target = null, MosaicEdge edge = MosaicEdge.Trailing)
    {
        next = this;
        if (Panels.Count >= MosaicNode.MaxPanels || Panel(spec.Id) is not null) return false;
        MosaicNode root;
        if (Root is { } current)
        {
            var anchor = (target is not null && current.Contains(target) ? target : null) ?? Focused ?? current.PanelIds.LastOrDefault();
            if (anchor is null) return false;
            var side = current.CanSplit(anchor, edge) ? edge : edge.IsHorizontal() ? MosaicEdge.Bottom : MosaicEdge.Trailing;
            if (!current.CanSplit(anchor, side)) return false;
            root = current.Inserting(spec.Id, anchor, side);
        }
        else
        {
            root = MosaicNode.Panel(spec.Id);
        }
        next = this with { Root = root, Panels = [.. Panels, spec], Focused = spec.Id };
        return true;
    }

    /// <summary>Removes a panel from the tree, the list, the pins, the hidden and the focus; if no panel would be shown,
    /// the first one comes back.</summary>
    public PanelLayout Remove(string id)
    {
        var root = Root?.Removing(id);
        var hidden = Hidden.Where(h => h != id).ToList();
        if (root is not null && root.ShownPanelIds(new HashSet<string>(hidden)).Count == 0 && root.PanelIds.Count > 0)
        {
            var first = root.PanelIds[0];
            hidden.RemoveAll(h => h == first);
        }
        var focused = Focused == id ? root?.ShownPanelIds(new HashSet<string>(hidden)).FirstOrDefault() : Focused;
        return this with
        {
            Root = root,
            Panels = Panels.Where(p => p.Id != id).ToList(),
            Pinned = Pinned.Where(p => p != id).ToList(),
            Hidden = hidden,
            Focused = focused,
        };
    }

    /// <summary>Moves a panel beside another (or swaps them, with <see cref="MosaicEdge.Center"/>). False when nothing changed.</summary>
    public bool TryMove(string id, string target, MosaicEdge edge, out PanelLayout next)
    {
        next = this;
        if (Root is not { } root || !root.Contains(id) || !root.Contains(target)) return false;
        var moved = root.Moving(id, target, edge);
        if (moved == root) return false;
        next = this with { Root = moved };
        return true;
    }

    /// <summary>New fractions for the split at <paramref name="path"/>.</summary>
    public PanelLayout WithFractions(IReadOnlyList<double> fractions, IReadOnlyList<int> path) =>
        this with { Root = Root?.WithFractions(fractions, path) };

    /// <summary>The focus on a panel of the layout (a click, a tab). The same layout when it is not one.</summary>
    public PanelLayout Focus(string id) => Panel(id) is null || Focused == id ? this : this with { Focused = id };

    /// <summary>A panel changed by its renderer (its title or options); the same layout when no panel has its id.</summary>
    public PanelLayout Update(WorkspacePanel panel)
    {
        if (Panel(panel.Id) is null) return this;
        return this with { Panels = Panels.Select(p => p.Id == panel.Id ? panel : p).ToList() };
    }

    // ----- Reading the wire (§4) -----

    /// <summary>
    /// Reads saved bytes (§4). A shape it cannot read throws <see cref="PanelLayoutException"/> with the first problem's
    /// code; limits it can repair (a tree out of step with the panels, too many panels, too deep, fractions that do not
    /// fit) are repaired with <see cref="Normalized"/>.
    /// </summary>
    public static PanelLayout Parse(byte[] utf8)
    {
        JsonNode? value;
        try
        {
            value = CanonicalJson.Parse(utf8.AsMemory());
        }
        catch (JsonException e)
        {
            throw new PanelLayoutException(PanelLayoutProblems.NotJson, e.Message);
        }
        return FromJson(value);
    }

    /// <inheritdoc cref="Parse(byte[])"/>
    public static PanelLayout Parse(string text) => Parse(Encoding.UTF8.GetBytes(text));

    /// <summary>Reads bytes; false with the problem.s code (null for missing bytes) when they cannot be read.</summary>
    public static bool TryParse(byte[]? utf8, out PanelLayout? layout, out string? problem)
    {
        layout = null;
        problem = null;
        if (utf8 is null) return false;
        try
        {
            layout = Parse(utf8);
            return true;
        }
        catch (PanelLayoutException e)
        {
            problem = e.Code;
            return false;
        }
    }

    /// <summary>
    /// Reads bytes, or gives <paramref name="preset"/> (repaired) when they are missing or unreadable (§4: a layout that
    /// cannot be read is never shown half, and the app's preset takes its place).
    /// </summary>
    public static PanelLayout Read(byte[]? utf8, PanelLayout preset) =>
        TryParse(utf8, out var layout, out _) ? layout! : preset.Normalized();

    /// <summary>A layout from a JSON value already parsed (an engine's reply), with the same checks and repair.</summary>
    public static PanelLayout FromJson(JsonNode? json)
    {
        if (json is not JsonObject fields) throw new PanelLayoutException(PanelLayoutProblems.NotObject, "a layout is a JSON object");
        if (!CanonicalJson.TryGetInteger(fields["version"], out var version) || version != CurrentVersion)
            throw new PanelLayoutException(PanelLayoutProblems.BadVersion, "this reader knows version 1");
        MosaicNode? root = null;
        if (fields["root"] is { } rootValue) root = Node(rootValue, 0);
        var panels = new List<WorkspacePanel>();
        if (fields.ContainsKey("panels"))
        {
            if (fields["panels"] is not JsonArray items) throw new PanelLayoutException(PanelLayoutProblems.BadPanels, "panels is an array");
            var seen = new HashSet<string>();
            foreach (var item in items)
            {
                var panel = PanelFrom(item);
                if (!seen.Add(panel.Id)) throw new PanelLayoutException(PanelLayoutProblems.DuplicateId, $"two panels are {panel.Id}");
                panels.Add(panel);
            }
        }
        var pinned = Ids(fields, "pinned", PanelLayoutProblems.BadPinned);
        var hidden = Ids(fields, "hidden", PanelLayoutProblems.BadHidden);
        string? focused = null;
        if (fields["focused"] is { } focusedValue)
            focused = CanonicalJson.StringValue(focusedValue)
                ?? throw new PanelLayoutException(PanelLayoutProblems.BadFocused, "focused is a panel id or null");
        var unknown = new JsonObject();
        foreach (var (key, value) in fields)
            if (!KnownKeys.Contains(key)) unknown[key] = value?.DeepClone();
        return new PanelLayout { Root = root, Panels = panels, Pinned = pinned, Hidden = hidden, Focused = focused, Unknown = unknown }
            .Normalized();
    }

    static readonly HashSet<string> KnownKeys = ["version", "root", "panels", "pinned", "hidden", "focused"];

    static List<string> Ids(JsonObject fields, string key, string code)
    {
        var ids = new List<string>();
        if (!fields.ContainsKey(key)) return ids;
        if (fields[key] is not JsonArray items) throw new PanelLayoutException(code, $"{key} is an array of ids");
        foreach (var item in items)
            ids.Add(CanonicalJson.StringValue(item) ?? throw new PanelLayoutException(code, $"{key} is an array of ids"));
        return ids;
    }

    static MosaicNode Node(JsonNode value, int depth)
    {
        if (value is not JsonObject fields) throw new PanelLayoutException(PanelLayoutProblems.BadRoot, "a node is an object");
        // Deeper than the limit is repaired; much deeper is not a layout (and would not end).
        if (depth > 32) throw new PanelLayoutException(PanelLayoutProblems.BadRoot, "the tree is too deep");
        if (fields.ContainsKey("panel"))
        {
            var id = CanonicalJson.StringValue(fields["panel"]);
            if (!WorkspacePanel.IsValidName(id)) throw new PanelLayoutException(PanelLayoutProblems.BadRoot, "a panel node names a panel id");
            return MosaicNode.Panel(id!);
        }
        var axis = CanonicalJson.StringValue(fields["split"]);
        if (axis is not ("h" or "v") || fields["children"] is not JsonArray { Count: > 0 } items || fields["fractions"] is not JsonArray shares)
            throw new PanelLayoutException(PanelLayoutProblems.BadRoot, "a split has split h or v, fractions and children");
        var fractions = new List<double>();
        foreach (var share in shares)
        {
            if (!CanonicalJson.TryGetNumber(share, out var number))
                throw new PanelLayoutException(PanelLayoutProblems.BadRoot, "fractions are numbers");
            fractions.Add(number);
        }
        var children = new List<MosaicNode>();
        foreach (var item in items)
            children.Add(item is null
                ? throw new PanelLayoutException(PanelLayoutProblems.BadRoot, "a node is an object")
                : Node(item, depth + 1));
        return MosaicNode.Split(axis == "h", fractions, children);
    }

    static WorkspacePanel PanelFrom(JsonNode? value)
    {
        if (value is not JsonObject fields) throw new PanelLayoutException(PanelLayoutProblems.BadPanel, "a panel has an id and a kind");
        var id = CanonicalJson.StringValue(fields["id"]);
        var kind = CanonicalJson.StringValue(fields["kind"]);
        if (!WorkspacePanel.IsValidName(id) || !WorkspacePanel.IsValidName(kind))
            throw new PanelLayoutException(PanelLayoutProblems.BadPanel, "a panel has an id and a kind");
        var title = "";
        if (fields.ContainsKey("title"))
        {
            var text = CanonicalJson.StringValue(fields["title"]);
            // 120 characters as a person counts them (grapheme clusters, as Swift's count).
            if (text is null || new StringInfo(text).LengthInTextElements > 120)
                throw new PanelLayoutException(PanelLayoutProblems.BadPanel, "a title is text, up to 120 characters");
            title = text;
        }
        var options = new JsonObject();
        if (fields.ContainsKey("options"))
        {
            if (fields["options"] is not JsonObject given) throw new PanelLayoutException(PanelLayoutProblems.BadPanel, "options is an object");
            options = (JsonObject)given.DeepClone();
        }
        var unknown = new JsonObject();
        foreach (var (key, field) in fields)
            if (!WorkspacePanel.KnownKeys.Contains(key)) unknown[key] = field?.DeepClone();
        return new WorkspacePanel(id!, kind!, title, options, unknown);
    }

    // ----- Writing the wire -----

    /// <summary>The layout as JSON: its unknown keys and the six of §2. <c>hidden</c> only when some panel is hidden, so a
    /// layout without any keeps its bytes.</summary>
    public JsonObject ToJson()
    {
        var fields = (JsonObject)Unknown.DeepClone();
        fields["version"] = Version;
        fields["root"] = Root?.ToJson();
        var panels = new JsonArray();
        foreach (var panel in Panels) panels.Add(panel.ToJson());
        fields["panels"] = panels;
        var pinned = new JsonArray();
        foreach (var id in Pinned) pinned.Add(JsonValue.Create(id));
        fields["pinned"] = pinned;
        if (Hidden.Count > 0)
        {
            var hidden = new JsonArray();
            foreach (var id in Hidden) hidden.Add(JsonValue.Create(id));
            fields["hidden"] = hidden;
        }
        else
        {
            fields.Remove("hidden");
        }
        fields["focused"] = Focused;
        return fields;
    }

    /// <summary>The bytes to save: canonical JSON, keys sorted (nu9ve-json-v1).</summary>
    public byte[] ToBytes() => CanonicalJson.Bytes(ToJson());

    /// <summary>The canonical text.</summary>
    public string ToCanonicalString() => CanonicalJson.Write(ToJson());

    public bool Equals(PanelLayout? other) => other is not null && ToCanonicalString() == other.ToCanonicalString();

    public override int GetHashCode() => ToCanonicalString().GetHashCode(StringComparison.Ordinal);

    public override string ToString() => ToCanonicalString();
}
