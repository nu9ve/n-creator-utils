using Nu9ve.Theme;

namespace Nu9ve.Workspace;

// nu9ve-workspace-v1 §1, §3 and §7 · origen: PanelRegistry.swift, MosaicTreeView.swift (MosaicMetrics, Room) y
// MosaicStyle.swift de swift/Sources/Nu9veWorkspaceUI. What the views decide without drawing: what each kind of panel
// asks for (its least size, whether it folds and when, its header), the measures of the mosaic, the arithmetic of a
// divider, and the measures of the skin's chrome. Here so it is tested on any system; Nu9ve.WinUI draws with it.

/// <summary>
/// One kind of panel as the app registers it (§1): its name and icon for the header and the menus, and what it needs.
/// The view that draws it is the app's (Nu9ve.WinUI's <c>PanelRenderer</c> adds it).
/// </summary>
/// <param name="Kind">The key of <see cref="WorkspacePanel.Kind"/>.</param>
/// <param name="Title">The kind's name, already in the app's language (the header of a panel without a title).</param>
/// <param name="Glyph">A Segoe Fluent Icons glyph for the header.</param>
/// <param name="Closable">Whether the person can close it (a viewer that must stay can say no).</param>
/// <param name="MinimumWidth">The least width of a panel of this kind, its header included (§3); null: the mosaic's.</param>
/// <param name="MinimumHeight">The least height; null: the mosaic's.</param>
/// <param name="FoldOrder">When the window is too small, panels of the lowest order fold first (§3 «Plegar»); null: never folds.</param>
public sealed record PanelKind(string Kind, string Title, string Glyph = "\uE737", bool Closable = true,
    double? MinimumWidth = null, double? MinimumHeight = null, int? FoldOrder = null)
{
    /// <summary>A panel's least size: its kind's, or <paramref name="pane"/> on the axes its kind does not set.</summary>
    public static MosaicSize MinimumSize(PanelKind? kind, double pane) => new(kind?.MinimumWidth ?? pane, kind?.MinimumHeight ?? pane);

    /// <summary>What the header says: the panel's title, or its kind's, or the kind's key when no renderer knows it.</summary>
    public static string HeaderTitle(WorkspacePanel panel, PanelKind? kind) =>
        panel.Title.Length > 0 ? panel.Title : kind?.Title ?? panel.Kind;

    /// <summary>The panels of a layout that may fold, in the order they fold: by their kind's <see cref="FoldOrder"/>,
    /// then in reading order.</summary>
    public static IReadOnlyList<string> FoldingOrder(PanelLayout layout, Func<string, PanelKind?> kinds)
    {
        var order = layout.Root?.PanelIds ?? [];
        var ranked = new List<(string Id, int Rank, int Place)>();
        for (var place = 0; place < order.Count; place++)
            if (layout.Panel(order[place]) is { } panel && kinds(panel.Kind)?.FoldOrder is { } rank) ranked.Add((order[place], rank, place));
        return ranked.OrderBy(r => r.Rank).ThenBy(r => r.Place).Select(r => r.Id).ToList();
    }
}

/// <summary>The measures of a mosaic: the room between two panes (the divider's grip) and the least of a pane while
/// they fit (§3), in DIPs.</summary>
public readonly record struct MosaicMetrics(double Gap = 6, double MinimumPane = 120)
{
    public MosaicMetrics() : this(6, 120) { }

    /// <summary>§6: a divider moves by this share of its split per key press (and by VoiceOver/Narrator).</summary>
    public const double KeyStep = 0.05;
    /// <summary>§6: a side column moves by this many DIPs per key press.</summary>
    public const double SideStep = 20;
    /// <summary>The height of a panel's header.</summary>
    public const double HeaderHeight = 28;
}

/// <summary>
/// What a divider needs to move (§3): the room of its split, the share its shown children take of it, and the shown
/// children's indexes, lengths and leasts. The views and the keyboard use it alike, so a drag never leaves a pane under
/// its least and a hidden child keeps its share.
/// </summary>
public sealed class MosaicSplitRoom
{
    public double Available { get; }
    public double ShownShare { get; }
    /// <summary>The indexes in the split of the shown children, in order.</summary>
    public IReadOnlyList<int> Shown { get; }
    /// <summary>Each shown child's length on screen, in DIPs.</summary>
    public IReadOnlyList<double> Lengths { get; }
    /// <summary>Each shown child's least length along the split, in DIPs.</summary>
    public IReadOnlyList<double> Minimums { get; }

    MosaicSplitRoom(double available, double shownShare, IReadOnlyList<int> shown, IReadOnlyList<double> lengths, IReadOnlyList<double> minimums)
    {
        Available = available;
        ShownShare = shownShare;
        Shown = shown;
        Lengths = lengths;
        Minimums = minimums;
    }

    /// <summary>
    /// The room of the split <paramref name="split"/> when it is <paramref name="total"/> DIPs long along its axis, with
    /// <paramref name="fractions"/> (its own, or the live ones of a drag), hiding <paramref name="hiding"/>.
    /// </summary>
    public static MosaicSplitRoom Of(MosaicNode split, IReadOnlyList<double> fractions, double total, double gap,
        Func<string, MosaicSize> minimum, IReadOnlySet<string>? hiding = null)
    {
        var shares = MosaicNode.Fitted(fractions, split.Children.Count);
        var shown = Enumerable.Range(0, split.Children.Count).Where(i => split.Children[i].IsShown(hiding)).ToList();
        var available = Math.Max(1, total - gap * Math.Max(shown.Count - 1, 0));
        var minimums = shown.Select(i => split.Children[i].MinimumLength(split.Horizontal, gap, minimum, hiding)).ToArray();
        var shownShares = shown.Select(i => shares[i]).ToArray();
        var lengths = MosaicNode.Lengths(shownShares, minimums, available);
        var shownShare = 0.0;
        foreach (var share in shownShares) shownShare += share;
        return new MosaicSplitRoom(available, shownShare, shown, lengths, minimums);
    }

    /// <summary>The fractions with the shown children's shares as they are on screen (after the leasts); the hidden ones
    /// keep theirs.</summary>
    public double[] OnScreen(IReadOnlyList<double> fractions)
    {
        var output = MosaicNode.Fitted(fractions, fractions.Count);
        if (!(Available > 0)) return output;
        for (var place = 0; place < Shown.Count; place++)
        {
            var index = Shown[place];
            if (index >= 0 && index < output.Length) output[index] = Lengths[place] / Available * ShownShare;
        }
        return output;
    }

    /// <summary>The divider after the shown child at <paramref name="place"/> moved by <paramref name="delta"/>, a part of
    /// the shown room (a drag of d DIPs is d / <see cref="Available"/>; a key press is <see cref="MosaicMetrics.KeyStep"/>).</summary>
    public double[] Resized(IReadOnlyList<double> fractions, int place, double delta)
    {
        if (!(Available > 0) || place < 0 || place + 1 >= Shown.Count) return [.. fractions];
        var least = new double[fractions.Count];
        for (var at = 0; at < Shown.Count; at++)
            if (Shown[at] >= 0 && Shown[at] < least.Length) least[Shown[at]] = Minimums[at] / Available * ShownShare;
        return MosaicNode.Resized(fractions, Shown[place], Shown[place + 1], delta * ShownShare, least);
    }

    /// <summary>A double click on a divider: equal shares for the shown children; the hidden keep theirs.</summary>
    public double[] Equalized(IReadOnlyList<double> fractions)
    {
        var output = MosaicNode.Fitted(fractions, fractions.Count);
        if (Shown.Count == 0) return output;
        var each = ShownShare / Shown.Count;
        foreach (var index in Shown) if (index >= 0 && index < output.Length) output[index] = each;
        return output;
    }
}

/// <summary>
/// The measures of the mosaic's chrome for a skin (§7): the panel's corner (<see cref="ThemeSkinInfo.PanelRadius"/>: 10
/// in Cristal, 2 in Gótico, 0 in the eras and Terminal), the width of frames and rules, and the opacities of the accent
/// (as text) for the focus and for a divider under the pointer. The colors are the theme's roles: <c>line</c> for
/// dividers, frames and the header's rule, <c>surface</c> for the panel and its header, <c>ink</c> and <c>muted</c> for
/// the title and the icons.
/// </summary>
public sealed record MosaicChrome(double Radius, double LineWidth, double FocusOpacity = 0.7, double HoverOpacity = 0.6, double FocusWidth = 1.5)
{
    public static MosaicChrome For(ThemeSkin skin) => new(skin.PanelRadius(), 1);
}
