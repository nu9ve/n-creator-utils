namespace Nu9ve.Workspace;

// nu9ve-workspace-v1 §3 and §6 · origen: swift/Sources/Nu9veWorkspace/MosaicGeometry.swift y MosaicVisibility.swift.
// Where each panel lands in a rectangle, which panel the keyboard goes to from the focused one, the panels that are
// not drawn (hidden or folded), the least size of each panel, and folding when the window is too small. The views
// draw with the same Lengths, so what the keyboard thinks is to the right is what the person sees to the right. A
// hidden or folded panel stays in the tree with its share: it is skipped when drawing, so the paths of the dividers
// do not change and the panel comes back where it was, with its size.

public sealed partial class MosaicNode
{
    static readonly IReadOnlySet<string> None = new HashSet<string>();

    // ----- Visibility -----

    /// <summary>Whether anything under this node is drawn.</summary>
    public bool IsShown(IReadOnlySet<string>? hiding = null)
    {
        hiding ??= None;
        return PanelId is { } id ? !hiding.Contains(id) : Children.Any(c => c.IsShown(hiding));
    }

    /// <summary>The panels drawn, in reading order.</summary>
    public IReadOnlyList<string> ShownPanelIds(IReadOnlySet<string>? hiding = null)
    {
        var hidden = hiding ?? None;
        return PanelIds.Where(id => !hidden.Contains(id)).ToList();
    }

    /// <summary>
    /// The least length this node needs along one axis: a panel its own (<paramref name="minimum"/>, width for a
    /// horizontal axis and height for a vertical one); a split along that axis the sum of its shown children and the
    /// gaps between them; a split across it, its largest shown child. Nothing shown needs 0.
    /// </summary>
    public double MinimumLength(bool horizontal, double gap, Func<string, MosaicSize> minimum, IReadOnlySet<string>? hiding = null)
    {
        hiding ??= None;
        if (PanelId is { } id)
        {
            if (hiding.Contains(id)) return 0;
            var size = minimum(id);
            return horizontal ? size.Width : size.Height;
        }
        var shown = Children.Where(c => c.IsShown(hiding)).ToList();
        var lengths = shown.Select(c => c.MinimumLength(horizontal, gap, minimum, hiding)).ToList();
        if (Horizontal != horizontal) return lengths.Count == 0 ? 0 : lengths.Max();
        var sum = 0.0;
        foreach (var length in lengths) sum += length;
        return sum + gap * Math.Max(shown.Count - 1, 0);
    }

    /// <summary>The least size of the whole node, both axes.</summary>
    public MosaicSize MinimumSize(double gap, Func<string, MosaicSize> minimum, IReadOnlySet<string>? hiding = null) =>
        new(MinimumLength(true, gap, minimum, hiding), MinimumLength(false, gap, minimum, hiding));

    /// <summary>
    /// §3 «Plegar»: the panels to fold so the rest fits in <paramref name="size"/>. Panels fold in
    /// <paramref name="order"/> (the first one first), only while the tree does not fit, and the last panel shown never
    /// folds. Folding is not saved: the caller computes it again for each size. Returns the folded ids, without those
    /// already in <paramref name="hiding"/>.
    /// </summary>
    public IReadOnlySet<string> Folding(IReadOnlyList<string> order, MosaicSize size, double gap, Func<string, MosaicSize> minimum,
        IReadOnlySet<string>? hiding = null)
    {
        var hidden = new HashSet<string>(hiding ?? None);
        var folded = new HashSet<string>();
        bool Fits()
        {
            var least = MinimumSize(gap, minimum, hidden);
            return least.Width <= size.Width + 1e-9 && least.Height <= size.Height + 1e-9;
        }
        foreach (var id in order)
        {
            if (!Contains(id) || hidden.Contains(id)) continue;
            if (Fits()) break;
            if (ShownPanelIds(hidden).Count <= 1) break;
            hidden.Add(id);
            folded.Add(id);
        }
        return folded;
    }

    // ----- Geometry -----

    /// <summary>
    /// Each panel's rectangle when the tree fills <paramref name="bounds"/>, with <paramref name="gap"/> between
    /// siblings and every pane at least its least (<paramref name="minimum"/>, or <paramref name="minimumPane"/> on both
    /// axes) while they fit: the same rule as the views, <see cref="Lengths"/>. Panels in <paramref name="hiding"/> get no
    /// rectangle; the shown ones share their split's room by their own shares.
    /// </summary>
    public IReadOnlyDictionary<string, MosaicRect> Frames(MosaicRect bounds, double gap = 0, double minimumPane = 0,
        IReadOnlySet<string>? hiding = null, Func<string, MosaicSize>? minimum = null)
    {
        hiding ??= None;
        var output = new Dictionary<string, MosaicRect>();
        var least = minimum ?? (_ => new MosaicSize(minimumPane, minimumPane));
        if (!IsShown(hiding)) return output;
        LayOut(bounds, gap, hiding, least, output);
        return output;
    }

    void LayOut(MosaicRect bounds, double gap, IReadOnlySet<string> hiding, Func<string, MosaicSize> minimum, Dictionary<string, MosaicRect> output)
    {
        if (PanelId is { } id)
        {
            output[id] = bounds;
            return;
        }
        var shares = Fitted(Fractions, Children.Count);
        var shown = Enumerable.Range(0, Children.Count).Where(i => Children[i].IsShown(hiding)).ToList();
        var total = Horizontal ? bounds.Width : bounds.Height;
        var available = Math.Max(0, total - gap * Math.Max(shown.Count - 1, 0));
        var minimums = shown.Select(i => Children[i].MinimumLength(Horizontal, gap, minimum, hiding)).ToArray();
        var lengths = Lengths(shown.Select(i => shares[i]).ToArray(), minimums, available);
        var offset = Horizontal ? bounds.MinX : bounds.MinY;
        for (var place = 0; place < shown.Count; place++)
        {
            var length = lengths[place];
            var rect = Horizontal
                ? new MosaicRect(offset, bounds.MinY, length, bounds.Height)
                : new MosaicRect(bounds.MinX, offset, bounds.Width, length);
            Children[shown[place]].LayOut(rect, gap, hiding, minimum, output);
            offset += length + gap;
        }
    }

    /// <summary>
    /// The panel after (or before) <paramref name="id"/> in reading order, wrapping around and skipping those in
    /// <paramref name="hiding"/>. Null with fewer than two panels shown.
    /// </summary>
    public string? PanelAfter(string? id, bool backwards = false, IReadOnlySet<string>? hiding = null)
    {
        var hidden = hiding ?? None;
        var order = PanelIds.Where(p => !hidden.Contains(p) || p == id).ToList();
        if (!order.Any(p => !hidden.Contains(p))) return null;
        var index = id is null ? -1 : order.IndexOf(id);
        if (id is not null && hidden.Contains(id) && index >= 0)
        {
            // From a hidden panel: the next shown one, as if the hidden one were still there.
            var rest = backwards
                ? order.Take(index).Reverse().Concat(order.Skip(index + 1).Reverse())
                : order.Skip(index + 1).Concat(order.Take(index));
            return rest.FirstOrDefault();
        }
        if (order.Count <= 1) return order[0] == id ? null : order[0];
        if (id is null || index < 0) return backwards ? order[^1] : order[0];
        var next = backwards ? (index - 1 + order.Count) % order.Count : (index + 1) % order.Count;
        return order[next];
    }

    /// <summary>
    /// The panel the keyboard goes to from <paramref name="id"/> in <paramref name="direction"/>: among the panels wholly
    /// on that side, the nearest one that shares the most of the current one's span across the direction, then the one
    /// whose middle is closest, then the smaller id. Null at the mosaic's edge. Computed on the unit square, so it does
    /// not depend on the window's size. Panels in <paramref name="hiding"/> are left out, as if they were not there.
    /// </summary>
    public string? Neighbor(string id, MosaicDirection direction, IReadOnlySet<string>? hiding = null)
    {
        var without = new HashSet<string>(hiding ?? None);
        without.Remove(id);
        var rects = Frames(new MosaicRect(0, 0, 1, 1), hiding: without);
        if (!rects.TryGetValue(id, out var from)) return null;
        const double epsilon = 1e-9;
        (string Id, double Distance, double Overlap, double Offset)? best = null;
        foreach (var (other, rect) in rects)
        {
            if (other == id) continue;
            double distance, overlap, offset;
            if (direction is MosaicDirection.Left or MosaicDirection.Right)
            {
                var onSide = direction == MosaicDirection.Left ? rect.MaxX <= from.MinX + epsilon : rect.MinX >= from.MaxX - epsilon;
                if (!onSide) continue;
                distance = direction == MosaicDirection.Left ? from.MinX - rect.MaxX : rect.MinX - from.MaxX;
                overlap = Math.Min(from.MaxY, rect.MaxY) - Math.Max(from.MinY, rect.MinY);
                offset = Math.Abs(rect.MidY - from.MidY);
            }
            else
            {
                var onSide = direction == MosaicDirection.Up ? rect.MaxY <= from.MinY + epsilon : rect.MinY >= from.MaxY - epsilon;
                if (!onSide) continue;
                distance = direction == MosaicDirection.Up ? from.MinY - rect.MaxY : rect.MinY - from.MaxY;
                overlap = Math.Min(from.MaxX, rect.MaxX) - Math.Max(from.MinX, rect.MinX);
                offset = Math.Abs(rect.MidX - from.MidX);
            }
            if (overlap <= epsilon) continue;
            if (best is not { } current
                || distance < current.Distance - epsilon
                || (Math.Abs(distance - current.Distance) <= epsilon
                    && (overlap > current.Overlap + epsilon
                        || (Math.Abs(overlap - current.Overlap) <= epsilon
                            && (offset < current.Offset - epsilon
                                || (Math.Abs(offset - current.Offset) <= epsilon && string.CompareOrdinal(other, current.Id) < 0))))))
            {
                best = (other, distance, overlap, offset);
            }
        }
        return best?.Id;
    }
}
