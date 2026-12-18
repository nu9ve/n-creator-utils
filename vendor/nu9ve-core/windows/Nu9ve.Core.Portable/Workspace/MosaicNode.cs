using System.Text.Json.Nodes;
using Nu9ve.Json;

namespace Nu9ve.Workspace;

// nu9ve-workspace-v1 §2–§3 · origen: swift/Sources/Nu9veWorkspace/MosaicNode.swift. The mosaic as a tree and its
// operations, all pure: split, close, move, resize and normalize are values in, values out, so every rule is tested
// without a window. The views (Nu9ve.WinUI.Workspace) and whoever saves the layout (an engine, the app's preferences)
// apply the same limits.

/// <summary>A size in DIPs (or any unit: the geometry only adds and compares).</summary>
public readonly record struct MosaicSize(double Width, double Height);

/// <summary>A point in DIPs, from the top-left corner.</summary>
public readonly record struct MosaicPoint(double X, double Y);

/// <summary>A rectangle in DIPs, from the top-left corner (y grows down, as on screen).</summary>
public readonly record struct MosaicRect(double X, double Y, double Width, double Height)
{
    public double MinX => X;
    public double MinY => Y;
    public double MaxX => X + Width;
    public double MaxY => Y + Height;
    public double MidX => X + Width / 2;
    public double MidY => Y + Height / 2;
}

/// <summary>Where a panel goes next to another: one of its four sides, or its place (swap).</summary>
public enum MosaicEdge { Leading, Trailing, Top, Bottom, Center }

/// <summary>Moving the focus between panels.</summary>
public enum MosaicDirection { Left, Right, Up, Down }

public static class MosaicEdges
{
    /// <summary>Side by side (a horizontal split) or one over the other.</summary>
    public static bool IsHorizontal(this MosaicEdge edge) => edge is MosaicEdge.Leading or MosaicEdge.Trailing;

    /// <summary>The new panel goes first (left or above).</summary>
    public static bool IsBefore(this MosaicEdge edge) => edge is MosaicEdge.Leading or MosaicEdge.Top;

    /// <summary>
    /// The side of a panel of <paramref name="size"/> that a point falls on: the middle third is the panel itself
    /// (swap), the rest is the nearest side.
    /// </summary>
    public static MosaicEdge At(MosaicPoint point, MosaicSize size)
    {
        if (size.Width <= 0 || size.Height <= 0) return MosaicEdge.Center;
        var x = point.X / size.Width;
        var y = point.Y / size.Height;
        if (x >= 1.0 / 3.0 && x <= 2.0 / 3.0 && y >= 1.0 / 3.0 && y <= 2.0 / 3.0) return MosaicEdge.Center;
        (MosaicEdge Edge, double Distance)[] distances =
            [(MosaicEdge.Leading, x), (MosaicEdge.Trailing, 1 - x), (MosaicEdge.Top, y), (MosaicEdge.Bottom, 1 - y)];
        var best = distances[0];
        foreach (var candidate in distances) if (candidate.Distance < best.Distance) best = candidate;
        return best.Edge;
    }

    /// <summary>The part of a panel of <paramref name="size"/> a drop on this edge would take: a half, or the whole
    /// panel for <see cref="MosaicEdge.Center"/>.</summary>
    public static MosaicRect HintRect(this MosaicEdge edge, MosaicSize size) => edge switch
    {
        MosaicEdge.Leading => new(0, 0, size.Width / 2, size.Height),
        MosaicEdge.Trailing => new(size.Width / 2, 0, size.Width / 2, size.Height),
        MosaicEdge.Top => new(0, 0, size.Width, size.Height / 2),
        MosaicEdge.Bottom => new(0, size.Height / 2, size.Width, size.Height / 2),
        _ => new(0, 0, size.Width, size.Height),
    };
}

/// <summary>
/// The mosaic: one panel, or a split of two or more children side by side (<see cref="Horizontal"/>) or stacked, each
/// with its share of the split. On the wire (§2): <c>{"panel": "&lt;id&gt;"}</c> or
/// <c>{"split": "h"|"v", "fractions": [...], "children": [...]}</c>. Immutable; equal by value.
/// </summary>
public sealed partial class MosaicNode : IEquatable<MosaicNode>
{
    /// <summary>§3: at most 12 panels in a layout.</summary>
    public const int MaxPanels = 12;
    /// <summary>§3: splits nested at most 4 deep (a panel is not a level).</summary>
    public const int MaxDepth = 4;
    /// <summary>§3: no pane gets thinner than this share of its split when dragging or normalizing.</summary>
    public const double MinFraction = 0.08;

    /// <summary>The panel's id, or null for a split.</summary>
    public string? PanelId { get; }
    /// <summary>A split side by side (<c>h</c>) rather than stacked (<c>v</c>). False for a panel.</summary>
    public bool Horizontal { get; }
    /// <summary>A split's shares, one per child, as they were given (see <see cref="Fitted"/>). Empty for a panel.</summary>
    public IReadOnlyList<double> Fractions { get; }
    /// <summary>A split's children. Empty for a panel.</summary>
    public IReadOnlyList<MosaicNode> Children { get; }

    public bool IsPanel => PanelId is not null;
    public bool IsSplit => PanelId is null;

    MosaicNode(string? panelId, bool horizontal, double[] fractions, MosaicNode[] children)
    {
        PanelId = panelId;
        Horizontal = horizontal;
        Fractions = fractions;
        Children = children;
    }

    public static MosaicNode Panel(string id) => new(id, false, [], []);

    public static MosaicNode Split(bool horizontal, IEnumerable<double> fractions, IEnumerable<MosaicNode> children) =>
        new(null, horizontal, [.. fractions], [.. children]);

    // ----- Reading -----

    /// <summary>Every panel id under this node, left to right and top to bottom.</summary>
    public IReadOnlyList<string> PanelIds
    {
        get
        {
            var ids = new List<string>();
            Collect(ids);
            return ids;
        }
    }

    void Collect(List<string> ids)
    {
        if (PanelId is { } id) ids.Add(id);
        else foreach (var child in Children) child.Collect(ids);
    }

    /// <summary>A stable identity for a view: the panel's id, or the axis and the first panel under a split.</summary>
    public string Key => PanelId ?? (Horizontal ? "h:" : "v:") + (Children.Count > 0 ? Children[0].Key : "");

    /// <summary>Splits nested under this node (a panel is 0).</summary>
    public int Depth => IsPanel ? 0 : 1 + (Children.Count == 0 ? 0 : Children.Max(c => c.Depth));

    public bool Contains(string id) => PanelId is { } own ? own == id : Children.Any(c => c.Contains(id));

    /// <summary>The node at a path of child indexes (empty is this one), or null.</summary>
    public MosaicNode? NodeAt(IReadOnlyList<int> path)
    {
        var node = this;
        foreach (var index in path)
        {
            if (node.IsPanel || index < 0 || index >= node.Children.Count) return null;
            node = node.Children[index];
        }
        return node;
    }

    /// <summary>The path of child indexes to a panel, or null when it is not here.</summary>
    public IReadOnlyList<int>? PathTo(string id)
    {
        if (PanelId is { } own) return own == id ? [] : null;
        for (var index = 0; index < Children.Count; index++)
            if (Children[index].PathTo(id) is { } rest) return [index, .. rest];
        return null;
    }

    // ----- Fractions -----

    /// <summary>
    /// Fractions that always fit their children: as many, finite, at least <see cref="MinFraction"/> (or the equal part
    /// when there are more than twelve) and adding up to 1. Wrong or missing ones become equal shares.
    /// </summary>
    public static double[] Fitted(IReadOnlyList<double> fractions, int count)
    {
        if (count <= 0) return [];
        var equal = Enumerable.Repeat(1 / (double)count, count).ToArray();
        if (fractions.Count != count || fractions.Any(f => !double.IsFinite(f) || f <= 0)) return equal;
        var minimum = Math.Min(MinFraction, 1 / (double)count);
        var shares = fractions.Select(f => Math.Max(f, minimum)).ToArray();
        var total = 0.0;
        foreach (var share in shares) total += share;
        return shares.Select(s => s / total).ToArray();
    }

    // ----- Changing the tree -----

    /// <summary>
    /// The tree in its canonical shape: no empty or single-child splits, nested splits of the same direction merged
    /// into their parent (their shares multiplied), and fitted fractions. Null for nothing left.
    /// </summary>
    public MosaicNode? Normalized()
    {
        if (IsPanel) return this;
        var shares = Fitted(Fractions, Children.Count);
        var kept = new List<(MosaicNode Node, double Share)>();
        for (var i = 0; i < Children.Count; i++)
        {
            if (Children[i].Normalized() is not { } child) continue;
            if (child.IsSplit && child.Horizontal == Horizontal)
            {
                var inner = Fitted(child.Fractions, child.Children.Count);
                for (var j = 0; j < child.Children.Count; j++) kept.Add((child.Children[j], shares[i] * inner[j]));
            }
            else
            {
                kept.Add((child, shares[i]));
            }
        }
        if (kept.Count == 0) return null;
        if (kept.Count == 1) return kept[0].Node;
        return Split(Horizontal, Fitted(kept.Select(k => k.Share).ToArray(), kept.Count), kept.Select(k => k.Node));
    }

    /// <summary>Without a panel; its share goes to its siblings. Null when it was the last one.</summary>
    public MosaicNode? Removing(string id)
    {
        if (PanelId is { } own) return own == id ? null : this;
        var shares = Fitted(Fractions, Children.Count);
        var kept = new List<(MosaicNode Node, double Share)>();
        for (var i = 0; i < Children.Count; i++)
            if (Children[i].Removing(id) is { } child) kept.Add((child, shares[i]));
        if (kept.Count == 0) return null;
        return Split(Horizontal, kept.Select(k => k.Share), kept.Select(k => k.Node)).Normalized();
    }

    /// <summary>
    /// A new panel beside <paramref name="target"/>, splitting the target's place in two. With
    /// <see cref="MosaicEdge.Center"/>, a target that is not here or a panel already in the tree, the tree stays as it is.
    /// </summary>
    public MosaicNode Inserting(string newId, string target, MosaicEdge edge)
    {
        if (edge == MosaicEdge.Center || !Contains(target) || Contains(newId)) return this;
        var replaced = Replacing(target, leaf => Split(
            edge.IsHorizontal(), [0.5, 0.5], edge.IsBefore() ? new[] { Panel(newId), leaf } : new[] { leaf, Panel(newId) }));
        return replaced.Normalized() ?? replaced;
    }

    /// <summary>Whether a panel can still be split: room for one more panel, and the result within <see cref="MaxDepth"/>.</summary>
    public bool CanSplit(string target, MosaicEdge edge)
    {
        if (PanelIds.Count >= MaxPanels) return false;
        return Inserting("\0probe", target, edge).Depth <= MaxDepth;
    }

    /// <summary>Two panels trade places.</summary>
    public MosaicNode Swapping(string a, string b)
    {
        if (PanelId is { } id) return id == a ? Panel(b) : id == b ? Panel(a) : this;
        return Split(Horizontal, Fractions, Children.Select(c => c.Swapping(a, b)));
    }

    /// <summary>
    /// A panel taken from its place and put beside another (or in its place, with <see cref="MosaicEdge.Center"/>). A
    /// move that would go past <see cref="MaxDepth"/> leaves the tree as it is.
    /// </summary>
    public MosaicNode Moving(string id, string target, MosaicEdge edge)
    {
        if (id == target || !Contains(id) || !Contains(target)) return this;
        if (edge == MosaicEdge.Center) return Swapping(id, target);
        if (Removing(id) is not { } without) return this;
        var moved = without.Inserting(id, target, edge);
        return moved.Depth <= MaxDepth ? moved : this;
    }

    /// <summary>New fractions for the split at <paramref name="path"/> (fitted to its children).</summary>
    public MosaicNode WithFractions(IReadOnlyList<double> fractions, IReadOnlyList<int> path)
    {
        if (IsPanel) return this;
        if (path.Count == 0) return Split(Horizontal, Fitted(fractions, Children.Count), Children);
        var first = path[0];
        if (first < 0 || first >= Children.Count) return this;
        var next = Children.ToArray();
        next[first] = Children[first].WithFractions(fractions, path.Skip(1).ToArray());
        return Split(Horizontal, Fractions, next);
    }

    /// <summary>Equal shares in every split (<c>workspace.equalize</c>).</summary>
    public MosaicNode Equalized() => IsPanel
        ? this
        : Split(Horizontal, Enumerable.Repeat(1 / (double)Children.Count, Children.Count), Children.Select(c => c.Equalized()));

    // ----- Resizing -----

    /// <summary>
    /// A divider dragged: the pane before it grows by <paramref name="delta"/> (a share of the split) and the one after
    /// it shrinks, neither below <paramref name="minimum"/>. The others do not move.
    /// </summary>
    public static double[] Resized(IReadOnlyList<double> fractions, int index, double delta, double minimum)
    {
        if (index < 0 || index + 1 >= fractions.Count || !double.IsFinite(delta)) return [.. fractions];
        var pair = fractions[index] + fractions[index + 1];
        var least = Math.Min(minimum, pair / 2);
        var first = Math.Min(Math.Max(fractions[index] + delta, least), pair - least);
        var output = fractions.ToArray();
        output[index] = first;
        output[index + 1] = pair - first;
        return output;
    }

    /// <summary>
    /// A divider dragged with each pane's own least share (<paramref name="minimums"/>, shares of the split): the pane
    /// before it grows by <paramref name="delta"/>, the one after shrinks, and neither goes under its least. When the two
    /// leasts do not fit in their pair, the pair keeps its shares.
    /// </summary>
    public static double[] Resized(IReadOnlyList<double> fractions, int index, double delta, IReadOnlyList<double> minimums) =>
        index < 0 ? [.. fractions] : Resized(fractions, index, index + 1, delta, minimums);

    /// <summary>
    /// A divider between two shown children that need not be neighbours in <paramref name="fractions"/> (hidden ones may
    /// lie between): <paramref name="first"/> grows by <paramref name="delta"/> and <paramref name="second"/> shrinks,
    /// neither under its least (<paramref name="minimums"/>, shares of the split). The hidden ones in between keep their
    /// shares, so they come back with them.
    /// </summary>
    public static double[] Resized(IReadOnlyList<double> fractions, int first, int second, double delta, IReadOnlyList<double> minimums)
    {
        if (first < 0 || first >= fractions.Count || second < 0 || second >= fractions.Count || first == second
            || minimums.Count != fractions.Count || !double.IsFinite(delta))
            return [.. fractions];
        var pair = fractions[first] + fractions[second];
        var low = Math.Max(0, minimums[first]);
        var high = pair - Math.Max(0, minimums[second]);
        if (low > high) return [.. fractions];
        var grown = Math.Min(Math.Max(fractions[first] + delta, low), high);
        var output = fractions.ToArray();
        output[first] = grown;
        output[second] = pair - grown;
        return output;
    }

    /// <summary>
    /// The least length this node needs along one axis with one least for every pane: a panel needs
    /// <paramref name="pane"/>; a split along that axis the sum of its children and the gaps between them; a split
    /// across it, its largest child.
    /// </summary>
    public double MinimumLength(bool horizontal, double pane, double gap)
    {
        if (IsPanel) return pane;
        var lengths = Children.Select(c => c.MinimumLength(horizontal, pane, gap)).ToArray();
        if (Horizontal != horizontal) return lengths.Length == 0 ? pane : lengths.Max();
        var sum = 0.0;
        foreach (var length in lengths) sum += length;
        return sum + gap * Math.Max(Children.Count - 1, 0);
    }

    /// <summary>
    /// Each child's length out of <paramref name="available"/>: its share, but never under its least while the leasts
    /// fit; the room the small ones take comes from the others, by their shares. When not even the leasts fit, each gets
    /// a part of <paramref name="available"/> in proportion to its least. Always adds up to <paramref name="available"/>
    /// (or 0 for nothing).
    /// </summary>
    public static double[] Lengths(IReadOnlyList<double> shares, IReadOnlyList<double> minimums, double available)
    {
        var count = shares.Count;
        if (count == 0 || minimums.Count != count || !(available > 0) || !double.IsFinite(available)) return new double[count];
        var fitted = Fitted(shares, count);
        var least = minimums.Select(m => double.IsFinite(m) ? Math.Max(0, m) : 0).ToArray();
        var needed = 0.0;
        foreach (var value in least) needed += value;
        if (needed >= available)
        {
            if (!(needed > 0)) return fitted.Select(f => f * available).ToArray();
            return least.Select(l => l / needed * available).ToArray();
        }
        var fixedPane = new bool[count];
        var output = fitted.Select(f => f * available).ToArray();
        // Lift the panes under their least and take the room from the rest by share, until stable. Since the leasts
        // fit, some pane always stays free, so count + 1 rounds are enough.
        for (var round = 0; round <= count; round++)
        {
            var fixedRoom = 0.0;
            var freeShare = 0.0;
            for (var i = 0; i < count; i++)
            {
                if (fixedPane[i]) fixedRoom += least[i];
                else freeShare += fitted[i];
            }
            for (var i = 0; i < count; i++)
                output[i] = fixedPane[i] ? least[i] : freeShare > 0 ? fitted[i] / freeShare * (available - fixedRoom) : 0;
            var changed = false;
            for (var i = 0; i < count; i++)
            {
                if (fixedPane[i] || output[i] >= least[i] - 1e-9) continue;
                fixedPane[i] = true;
                changed = true;
            }
            if (!changed) break;
        }
        return output;
    }

    MosaicNode Replacing(string id, Func<MosaicNode, MosaicNode> make)
    {
        if (PanelId is { } own) return own == id ? make(this) : this;
        return Split(Horizontal, Fractions, Children.Select(c => c.Replacing(id, make)));
    }

    // ----- The wire (§2) -----

    /// <summary>The node as JSON: <c>{"panel": id}</c> or <c>{"split", "fractions", "children"}</c>, fractions as decimals.</summary>
    public JsonObject ToJson()
    {
        if (PanelId is { } id) return new JsonObject { ["panel"] = id };
        var fractions = new JsonArray();
        foreach (var fraction in Fractions) fractions.Add(JsonValue.Create(fraction));
        var children = new JsonArray();
        foreach (var child in Children) children.Add(child.ToJson());
        return new JsonObject { ["split"] = Horizontal ? "h" : "v", ["fractions"] = fractions, ["children"] = children };
    }

    public override string ToString() => CanonicalJson.Write(ToJson());

    // ----- Equality -----

    public bool Equals(MosaicNode? other)
    {
        if (other is null) return false;
        if (ReferenceEquals(this, other)) return true;
        if (PanelId != other.PanelId) return false;
        if (IsPanel) return true;
        return Horizontal == other.Horizontal && Fractions.SequenceEqual(other.Fractions) && Children.SequenceEqual(other.Children);
    }

    public override bool Equals(object? obj) => obj is MosaicNode other && Equals(other);

    public override int GetHashCode()
    {
        if (PanelId is { } id) return id.GetHashCode(StringComparison.Ordinal);
        var hash = new HashCode();
        hash.Add(Horizontal);
        foreach (var fraction in Fractions) hash.Add(fraction);
        foreach (var child in Children) hash.Add(child);
        return hash.ToHashCode();
    }

    public static bool operator ==(MosaicNode? a, MosaicNode? b) => a is null ? b is null : a.Equals(b);
    public static bool operator !=(MosaicNode? a, MosaicNode? b) => !(a == b);
}
