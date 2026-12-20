using System.Globalization;

namespace Nu9ve.Workspace;

// nu9ve-workspace-v1 §2–§3 and §6 · origen: swift/Sources/Nu9veWorkspace/MosaicLayout.swift and the extension of
// WorkspaceCommands.swift. What every layout has, whatever the app keeps in each panel. An app with its own panel type
// (its sources, its filters, no kind) implements IMosaicLayout and gets the same checks and edits as PanelLayout, the
// record this module reads and writes itself: valid, repair, add, remove, move, hidden, focus, fractions and the
// commands of the mosaic. Every edit is pure: it returns a new layout made by the layout's own With, so the app's keys
// and fields travel untouched.

/// <summary>A panel of a layout: what the tree names by <see cref="Id"/>. The rest is the app's.</summary>
public interface IMosaicPanel
{
    string Id { get; }
}

/// <summary>
/// The six fields of a layout the mosaic reads and edits (§2). <see cref="MosaicLayouts.Parts{TPanel, TLayout}"/> reads
/// them from a layout; <see cref="IMosaicLayout{TPanel, TLayout}.With"/> makes a copy of the layout with them.
/// </summary>
public sealed record MosaicLayoutParts<TPanel>(
    int Version,
    MosaicNode? Root,
    IReadOnlyList<TPanel> Panels,
    IReadOnlyList<string> Pinned,
    IReadOnlyList<string> Hidden,
    string? Focused)
    where TPanel : IMosaicPanel;

/// <summary>
/// A layout (§2): the tree, its panels, the pinned ones, the hidden ones and the focused one. Implement it on the app's
/// own immutable layout (a record) and use the extensions of <see cref="MosaicLayouts"/> and
/// <see cref="WorkspaceCommands"/>. <typeparamref name="TLayout"/> is the implementing type itself.
/// </summary>
public interface IMosaicLayout<TPanel, TLayout>
    where TPanel : IMosaicPanel
    where TLayout : IMosaicLayout<TPanel, TLayout>
{
    int Version { get; }
    /// <summary>The tree, or null without panels.</summary>
    MosaicNode? Root { get; }
    IReadOnlyList<TPanel> Panels { get; }
    /// <summary>Panels the app keeps in view (a dock, a fixed view).</summary>
    IReadOnlyList<string> Pinned { get; }
    /// <summary>Panels kept in the tree with their place and share but not drawn (§3 «Ocultos»). A layout that does not
    /// keep them leaves the default (none) and ignores <c>Hidden</c> in <see cref="With"/>: hiding does nothing there.</summary>
    IReadOnlyList<string> Hidden => Array.Empty<string>();
    /// <summary>The panel with the focus; null: the first one.</summary>
    string? Focused { get; }

    /// <summary>A copy of this layout with these six fields, everything else of the layout (the app's own keys) kept.
    /// With a record: <c>this with { Version = parts.Version, Root = parts.Root, … }</c>.</summary>
    TLayout With(MosaicLayoutParts<TPanel> parts);
}

/// <summary>
/// The checks and edits of §2–§3 on any <see cref="IMosaicLayout{TPanel, TLayout}"/>. <see cref="PanelLayout"/> keeps
/// its own members with the same names (they call these), so on a PanelLayout its members are the ones used.
/// </summary>
public static class MosaicLayouts
{
    /// <summary>§2: the <c>version</c> this module writes.</summary>
    public const int CurrentVersion = 1;

    // ----- Reading -----

    /// <summary>The six fields, to change some with <c>with</c> and give them to <see cref="IMosaicLayout{TPanel, TLayout}.With"/>.</summary>
    public static MosaicLayoutParts<TPanel> Parts<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout> =>
        new(layout.Version, layout.Root, layout.Panels, layout.Pinned, layout.Hidden, layout.Focused);

    /// <summary>The panel with this id, or null.</summary>
    public static TPanel? Panel<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, string? id)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        if (id is null) return default;
        foreach (var panel in layout.Panels)
            if (panel.Id == id) return panel;
        return default;
    }

    /// <summary>Whether a panel with this id is in the list.</summary>
    public static bool HasPanel<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, string? id)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout> =>
        id is not null && layout.Panels.Any(p => p.Id == id);

    /// <summary>The focused panel, or the first one (default when there is none).</summary>
    public static TPanel? FocusedPanel<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout> =>
        layout.HasPanel(layout.Focused) ? layout.Panel(layout.Focused) : layout.Panels.FirstOrDefault();

    /// <summary>The id of the focused panel, or of the first one; null without panels.</summary>
    public static string? FocusedId<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout> =>
        layout.HasPanel(layout.Focused) ? layout.Focused : layout.Panels.Count > 0 ? layout.Panels[0].Id : null;

    /// <summary>The hidden panels as a set, as the tree's functions take them.</summary>
    public static IReadOnlySet<string> Hiding<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout> =>
        new HashSet<string>(layout.Hidden);

    /// <summary>Whether a panel of the tree is drawn.</summary>
    public static bool IsShown<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, string id)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout> =>
        layout.Root?.Contains(id) == true && !layout.Hidden.Contains(id);

    /// <summary>A free id: <c>p</c> and the next number.</summary>
    public static string NextPanelId<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        var used = layout.Panels.Select(p => p.Id).ToHashSet();
        var next = layout.Panels.Select(p => p.Id.StartsWith('p') && int.TryParse(p.Id.AsSpan(1), NumberStyles.None, CultureInfo.InvariantCulture, out var n) ? n : 0)
            .DefaultIfEmpty(0).Max() + 1;
        while (used.Contains($"p{next}")) next++;
        return $"p{next}";
    }

    /// <summary>
    /// §3: unique ids, every panel in the tree and every id of the tree a panel, at most 12, depth within the limit,
    /// version 1.
    /// </summary>
    public static bool IsValid<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        var ids = layout.Panels.Select(p => p.Id).ToList();
        if (ids.Distinct().Count() != ids.Count || ids.Count > MosaicNode.MaxPanels || layout.Version != CurrentVersion) return false;
        if (layout.Root is not { } root) return ids.Count == 0;
        var tree = root.PanelIds;
        return tree.Distinct().Count() == tree.Count && tree.ToHashSet().SetEquals(ids) && root.Depth <= MosaicNode.MaxDepth;
    }

    // ----- Repair -----

    /// <summary>
    /// §3 «Reparar»: the tree normalized, ids of the tree without a panel dropped, panels missing from it added below the
    /// last one, excess and the deepest removed, pins and hidden kept only if present and without repeats, never every
    /// panel hidden, and the focus on a panel shown.
    /// </summary>
    public static TLayout Normalized<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        var seen = new HashSet<string>();
        var panels = layout.Panels.Where(p => seen.Add(p.Id)).ToList();
        var root = layout.Root?.Normalized();
        var known = panels.Select(p => p.Id).ToHashSet();
        foreach (var id in root?.PanelIds ?? Array.Empty<string>())
            if (!known.Contains(id)) root = root?.Removing(id);
        foreach (var spec in panels)
        {
            if (root?.Contains(spec.Id) == true) continue;
            if (root is null) root = MosaicNode.Panel(spec.Id);
            else if (root.PanelIds.Count > 0) root = root.Inserting(spec.Id, root.PanelIds[^1], MosaicEdge.Bottom);
        }
        var order = root?.PanelIds ?? Array.Empty<string>();
        if (order.Count > MosaicNode.MaxPanels || (root?.Depth ?? 0) > MosaicNode.MaxDepth)
        {
            foreach (var id in order.Skip(MosaicNode.MaxPanels)) root = root?.Removing(id);
            while (root is { } current && current.Depth > MosaicNode.MaxDepth && current.PanelIds.Count > 0)
                root = current.Removing(current.PanelIds[^1]);
            order = root?.PanelIds ?? Array.Empty<string>();
        }
        var inTree = order.ToHashSet();
        var pinned = layout.Pinned.Where(inTree.Contains).Distinct().ToList();
        var hiding = layout.Hidden.Where(inTree.Contains).Distinct().ToList();
        // Never every panel hidden: the one in focus (or the first) comes back.
        if (order.Count > 0 && hiding.Count == order.Count)
        {
            var back = layout.Focused is { } f && inTree.Contains(f) ? f : order[0];
            hiding.Remove(back);
        }
        var shown = order.Where(id => !hiding.Contains(id)).ToList();
        return layout.With(new MosaicLayoutParts<TPanel>(
            CurrentVersion,
            root,
            panels.Where(p => inTree.Contains(p.Id)).ToList(),
            pinned,
            hiding,
            layout.Focused is { } focused && shown.Contains(focused) ? focused : shown.FirstOrDefault()));
    }

    // ----- Changes (each returns a new layout) -----

    /// <summary>
    /// Hides or shows a panel (§3 «Ocultos»): it keeps its place and share in the tree. The last panel shown is never
    /// hidden; a hidden panel in focus passes the focus to the next one shown. False (and <paramref name="next"/> the same
    /// layout) when nothing changed, or when the layout does not keep hidden panels.
    /// </summary>
    public static bool TrySetHidden<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, string id, bool hide, out TLayout next)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        next = (TLayout)layout;
        if (layout.Root is not { } root || !root.Contains(id) || layout.Hidden.Contains(id) == hide) return false;
        if (hide)
        {
            var hiding = layout.Hiding();
            if (root.ShownPanelIds(hiding).Count <= 1) return false;
            var after = root.PanelAfter(id, hiding: hiding);
            var hidden = new List<string>(layout.Hidden) { id };
            var made = layout.With(layout.Parts() with
            {
                Hidden = hidden,
                Focused = layout.Focused == id || layout.Focused is null ? after : layout.Focused,
            });
            // A layout that does not keep hidden panels drops them: nothing changed.
            if (!made.Hidden.Contains(id)) return false;
            next = made;
        }
        else
        {
            next = layout.With(layout.Parts() with { Hidden = layout.Hidden.Where(h => h != id).ToList() });
        }
        return true;
    }

    /// <summary>Shows a hidden panel, or hides a shown one.</summary>
    public static bool TryToggleHidden<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, string id, out TLayout next)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout> =>
        layout.TrySetHidden(id, !layout.Hidden.Contains(id), out next);

    /// <summary>
    /// Adds a panel beside <paramref name="target"/> (or the focused one, or the last), on <paramref name="edge"/> or,
    /// when that would nest too deep, across it, and gives it the focus. False when the layout is full or the id is taken.
    /// </summary>
    public static bool TryAdd<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, TPanel spec, out TLayout next,
        string? target = null, MosaicEdge edge = MosaicEdge.Trailing)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        next = (TLayout)layout;
        if (layout.Panels.Count >= MosaicNode.MaxPanels || layout.HasPanel(spec.Id)) return false;
        MosaicNode root;
        if (layout.Root is { } current)
        {
            var anchor = (target is not null && current.Contains(target) ? target : null) ?? layout.Focused ?? current.PanelIds.LastOrDefault();
            if (anchor is null) return false;
            var side = current.CanSplit(anchor, edge) ? edge : edge.IsHorizontal() ? MosaicEdge.Bottom : MosaicEdge.Trailing;
            if (!current.CanSplit(anchor, side)) return false;
            root = current.Inserting(spec.Id, anchor, side);
        }
        else
        {
            root = MosaicNode.Panel(spec.Id);
        }
        var panels = new List<TPanel>(layout.Panels) { spec };
        next = layout.With(layout.Parts() with { Root = root, Panels = panels, Focused = spec.Id });
        return true;
    }

    /// <summary>Removes a panel from the tree, the list, the pins, the hidden and the focus; if no panel would be shown,
    /// the first one comes back.</summary>
    public static TLayout Remove<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, string id)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        var root = layout.Root?.Removing(id);
        var hidden = layout.Hidden.Where(h => h != id).ToList();
        if (root is not null && root.ShownPanelIds(new HashSet<string>(hidden)).Count == 0 && root.PanelIds.Count > 0)
        {
            var first = root.PanelIds[0];
            hidden.RemoveAll(h => h == first);
        }
        var focused = layout.Focused == id ? root?.ShownPanelIds(new HashSet<string>(hidden)).FirstOrDefault() : layout.Focused;
        return layout.With(new MosaicLayoutParts<TPanel>(
            layout.Version,
            root,
            layout.Panels.Where(p => p.Id != id).ToList(),
            layout.Pinned.Where(p => p != id).ToList(),
            hidden,
            focused));
    }

    /// <summary>Moves a panel beside another (or swaps them, with <see cref="MosaicEdge.Center"/>). False when nothing changed.</summary>
    public static bool TryMove<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, string id, string target, MosaicEdge edge, out TLayout next)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        next = (TLayout)layout;
        if (layout.Root is not { } root || !root.Contains(id) || !root.Contains(target)) return false;
        var moved = root.Moving(id, target, edge);
        if (moved == root) return false;
        next = layout.With(layout.Parts() with { Root = moved });
        return true;
    }

    /// <summary>New fractions for the split at <paramref name="path"/>.</summary>
    public static TLayout WithFractions<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, IReadOnlyList<double> fractions, IReadOnlyList<int> path)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout> =>
        layout.With(layout.Parts() with { Root = layout.Root?.WithFractions(fractions, path) });

    /// <summary>The focus on a panel of the layout (a click, a tab). The same layout when it is not one or already has it.</summary>
    public static TLayout Focus<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, string id)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout> =>
        !layout.HasPanel(id) || layout.Focused == id ? (TLayout)layout : layout.With(layout.Parts() with { Focused = id });

    /// <summary>A panel changed by the app (its title, its source…): the panel with the same id replaced. The same layout
    /// when no panel has its id.</summary>
    public static TLayout Update<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, TPanel panel)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        if (!layout.HasPanel(panel.Id)) return (TLayout)layout;
        return layout.With(layout.Parts() with { Panels = layout.Panels.Select(p => p.Id == panel.Id ? panel : p).ToList() });
    }
}
