using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Workspace;
using Windows.Foundation;
using Rectangle = Microsoft.UI.Xaml.Shapes.Rectangle;

namespace Nu9ve.WinUI.Workspace;

// nu9ve-workspace-v1 §3 and §6 · origen: swift/Sources/Nu9veWorkspaceUI/MosaicTreeView.swift. The tree drawn: splits
// with draggable dividers, and in each panel's place what the app's PanelContent gives for its id, its header included.
// It knows nothing of the layout's panels: an app with its own panels (IMosaicLayout) draws its tree with it, and
// MosaicWorkspaceView draws PanelLayout's with it. Hidden and folded panels (§3) are not drawn and their splits lay out
// the rest, but they stay in the tree with their shares, so the dividers keep their paths and the panels come back where
// they were. Each panel's element is made once and kept by its id, so moving or resizing never makes it again.
//
// The view keeps no tree of its own and computes no layout: a divider released, double-clicked (equal shares) or moved
// from the keyboard raises TreeChanged with the tree changed; whoever uses it applies the change to its layout and sets
// Root again. A divider being dragged keeps its fractions here and draws that split alone until it is released.
//
// Divergencias Windows: Alone (the panel drawn alone, filling the view) lives here and not in the workspace's view, so a
// maximized panel's element keeps its parent (a WebView2 or a swap chain is never moved); the dividers are adjusted by
// Narrator through the RangeValue pattern and by the arrow keys when focused.

/// <summary>The tree the view proposes after a divider moved: the split at <see cref="Path"/> with new fractions.</summary>
public sealed class MosaicTreeChangedEventArgs(MosaicNode root, IReadOnlyList<int> path, IReadOnlyList<double> fractions) : EventArgs
{
    /// <summary>The whole tree with the split's new fractions (<see cref="MosaicNode.WithFractions"/>).</summary>
    public MosaicNode Root { get; } = root;
    /// <summary>The split's path from the root (child indexes).</summary>
    public IReadOnlyList<int> Path { get; } = path;
    /// <summary>The split's new fractions, as the tree keeps them; for a layout, <c>layout.WithFractions(Fractions, Path)</c>.</summary>
    public IReadOnlyList<double> Fractions { get; } = fractions;
}

/// <summary>
/// A whole tree (§3, §6): splits, dividers, and the app's element for each panel. Give it <see cref="PanelContent"/> and
/// <see cref="Root"/>; listen to <see cref="TreeChanged"/>, apply the change to the layout and set <see cref="Root"/>
/// again (or right away, optimistically). It draws nothing without a root.
/// </summary>
public sealed partial class MosaicTreeView : UserControl
{
    static readonly IReadOnlySet<string> None = new HashSet<string>();

    readonly MosaicSurface surface = new();
    readonly Dictionary<string, Border> hosts = new(StringComparer.Ordinal);
    readonly Dictionary<string, MosaicDividerHandle> dividers = new(StringComparer.Ordinal);
    readonly Dictionary<string, double[]> live = new(StringComparer.Ordinal);
    MosaicNode? root;
    Func<string, UIElement?>? panelContent;
    IReadOnlySet<string> hidden = None;
    Func<string, MosaicSize>? minimum;
    IReadOnlyList<string> foldOrder = Array.Empty<string>();
    string? alone;
    MosaicMetrics metrics = new();
    MosaicStyle? customStyle;
    MosaicStyle style = MosaicStyle.Current();
    IReadOnlySet<string> shownHiding = None;
    IReadOnlySet<string> folded = None;
    IReadOnlySet<string> drawnHiding = None;
    int batching;
    bool pending;

    public MosaicTreeView()
    {
        IsTabStop = false;
        surface.Plan = Plan;
        Content = surface;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        SizeChanged += (_, _) => Refold();
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Restyle(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
    }

    // ----- What the owner gives -----

    /// <summary>The tree to draw, or null. Setting it ends any divider being dragged and redraws; the panels' elements are
    /// kept by id, and those whose id left the tree are let go.</summary>
    public MosaicNode? Root
    {
        get => root;
        set
        {
            root = value;
            live.Clear();
            Sync();
        }
    }

    /// <summary>
    /// The element of a panel by its id, its header included: called once per id while the id is in the tree (moving or
    /// resizing never calls it again). Null: nothing is drawn in that place for now, and it is asked again on the next
    /// redraw. Setting it lets every element go and asks for them again.
    /// </summary>
    public Func<string, UIElement?>? PanelContent
    {
        get => panelContent;
        set
        {
            panelContent = value;
            foreach (var id in hosts.Keys.ToList()) ForgetHost(id);
            Sync();
        }
    }

    /// <summary>Panels not drawn (§3 «Ocultos»), as the layout's <c>Hiding</c> gives them; the last one shown is drawn anyway.</summary>
    public IReadOnlySet<string> Hidden
    {
        get => hidden;
        set
        {
            hidden = value ?? None;
            Sync();
        }
    }

    /// <summary>Each panel's least size, its header included (§3); null: <see cref="MosaicMetrics.MinimumPane"/> on both axes.</summary>
    public Func<string, MosaicSize>? Minimum
    {
        get => minimum;
        set
        {
            minimum = value;
            Sync();
        }
    }

    /// <summary>The panels that fold when the mosaic does not fit, the first one first (§3 «Plegar»); empty: none folds.</summary>
    public IReadOnlyList<string> FoldOrder
    {
        get => foldOrder;
        set
        {
            foldOrder = value ?? Array.Empty<string>();
            Sync();
        }
    }

    /// <summary>The panel drawn alone, filling the view (maximized), or null for the tree. A state of the window: never saved (§5).</summary>
    public string? Alone
    {
        get => alone;
        set
        {
            alone = value;
            Sync();
        }
    }

    /// <summary>The room between panes and the least of a pane while they fit (§3).</summary>
    public MosaicMetrics Metrics
    {
        get => metrics;
        set
        {
            metrics = value;
            Sync();
        }
    }

    /// <summary>The dividers' brushes; null (the default) follows the theme (<see cref="MosaicStyle.Current"/>).</summary>
    public MosaicStyle? CustomStyle
    {
        get => customStyle;
        set
        {
            customStyle = value;
            Restyle();
        }
    }

    /// <summary>Sets several of the properties above with one redraw (and at most one <see cref="FoldedChanged"/>).</summary>
    public void Batch(Action changes)
    {
        batching++;
        try
        {
            changes();
        }
        finally
        {
            batching--;
        }
        if (batching == 0 && pending) Sync();
    }

    /// <summary>Lets the element of one panel go (or of all, with null) and asks <see cref="PanelContent"/> for it again.</summary>
    public void Refresh(string? id = null)
    {
        foreach (var known in hosts.Keys.Where(k => id is null || k == id).ToList()) ForgetHost(known);
        Sync();
    }

    // ----- What the view says -----

    /// <summary>The panels folded now because the view has no room for them (§3 «Plegar»). Not saved.</summary>
    public IReadOnlySet<string> Folded => folded;

    /// <summary>Whether a panel is drawn now: in the tree, neither hidden nor folded (or the one alone).</summary>
    public bool IsDrawn(string id) =>
        AloneNow is { } only ? only == id : root?.Contains(id) == true && !drawnHiding.Contains(id);

    /// <summary>The element <see cref="PanelContent"/> gave for a panel, while its id is in the tree.</summary>
    public UIElement? ContentOf(string id) => hosts.TryGetValue(id, out var host) ? host.Child : null;

    /// <summary>A divider moved: the tree with the split's new fractions. The view does not apply it: set <see cref="Root"/>.</summary>
    public event EventHandler<MosaicTreeChangedEventArgs>? TreeChanged;

    /// <summary>The folded panels changed (the view grew or shrank, or the tree changed).</summary>
    public event EventHandler<IReadOnlySet<string>>? FoldedChanged;

    // ----- Changes from the dividers -----

    /// <summary>A divider being dragged: its split drawn with these fractions until it is released.</summary>
    internal void SetLive(IReadOnlyList<int> path, double[] fractions)
    {
        live[PathKey(path)] = fractions;
        surface.InvalidateMeasure();
    }

    /// <summary>A divider released: the live fractions of its split, proposed.</summary>
    internal void CommitLive(IReadOnlyList<int> path)
    {
        if (live.TryGetValue(PathKey(path), out var fractions)) CommitFractions(path, fractions);
    }

    /// <summary>New fractions for the split at <paramref name="path"/>: drawn until the owner sets <see cref="Root"/>, and proposed.</summary>
    internal void CommitFractions(IReadOnlyList<int> path, double[] fractions)
    {
        var key = PathKey(path);
        if (root is not { } current)
        {
            live.Remove(key);
            return;
        }
        var next = current.WithFractions(fractions, path);
        if (next == current)
        {
            live.Remove(key);
            surface.InvalidateMeasure();
            return;
        }
        var shares = next.NodeAt(path)?.Fractions.ToArray() ?? fractions;
        live[key] = shares;
        TreeChanged?.Invoke(this, new MosaicTreeChangedEventArgs(next, path.ToArray(), shares.ToArray()));
    }

    // ----- Drawing -----

    string? AloneNow => alone is { } only && hosts.ContainsKey(only) ? only : null;

    MosaicSize Least(string id) => minimum?.Invoke(id) ?? new MosaicSize(metrics.MinimumPane, metrics.MinimumPane);

    static string PathKey(IReadOnlyList<int> path) => "r" + string.Concat(path.Select(i => "." + i));

    void OnTheme(bool _) => Restyle();

    void Restyle()
    {
        style = customStyle ?? MosaicStyle.Current();
        Sync();
    }

    void ForgetHost(string id)
    {
        if (!hosts.Remove(id, out var host)) return;
        host.Child = null;
        surface.Children.Remove(host);
    }

    IReadOnlySet<string> FoldedNow(IReadOnlySet<string> hiding)
    {
        if (root is not { } tree || foldOrder.Count == 0 || ActualWidth <= 0 || ActualHeight <= 0) return None;
        return tree.Folding(foldOrder, new MosaicSize(ActualWidth, ActualHeight), metrics.Gap, Least, hiding);
    }

    void Refold()
    {
        if (!FoldedNow(shownHiding).SetEquals(folded)) Sync();
    }

    /// <summary>Brings the elements and dividers in step with the tree, the hidden, folded and alone panels, and the style.</summary>
    void Sync()
    {
        if (batching > 0)
        {
            pending = true;
            return;
        }
        pending = false;
        // The last panel shown is drawn anyway (§3).
        shownHiding = root?.IsShown(hidden) == true ? hidden : None;
        var nowFolded = FoldedNow(shownHiding);
        var foldChanged = !nowFolded.SetEquals(folded);
        folded = nowFolded;
        drawnHiding = new HashSet<string>(shownHiding.Concat(folded));

        var ids = root?.PanelIds ?? Array.Empty<string>();
        var inTree = ids.ToHashSet();
        foreach (var id in hosts.Keys.Where(known => !inTree.Contains(known)).ToList()) ForgetHost(id);
        foreach (var id in ids)
        {
            if (!hosts.ContainsKey(id) && panelContent?.Invoke(id) is { } element)
            {
                var host = new Border { Child = element };
                hosts[id] = host;
                surface.Children.Add(host);
            }
        }
        foreach (var (id, host) in hosts) host.Visibility = IsDrawn(id) ? Visibility.Visible : Visibility.Collapsed;

        var wanted = AloneNow is null && root is not null ? DividerKeys(root) : new Dictionary<string, bool>();
        foreach (var key in dividers.Keys.Where(made => !wanted.ContainsKey(made)).ToList())
        {
            surface.Children.Remove(dividers[key]);
            dividers.Remove(key);
        }
        foreach (var (key, horizontal) in wanted)
        {
            if (!dividers.TryGetValue(key, out var divider))
            {
                divider = new MosaicDividerHandle(this);
                dividers[key] = divider;
                surface.Children.Add(divider);
            }
            divider.Show(horizontal, style);
        }

        surface.InvalidateMeasure();
        if (foldChanged) FoldedChanged?.Invoke(this, folded);
    }

    /// <summary>The dividers the tree needs now: one after each shown child of a split but the last shown, keyed by the
    /// split's path and the child's index.</summary>
    Dictionary<string, bool> DividerKeys(MosaicNode tree)
    {
        var keys = new Dictionary<string, bool>(StringComparer.Ordinal);
        void Walk(MosaicNode node, List<int> path)
        {
            if (node.IsPanel) return;
            var shown = Enumerable.Range(0, node.Children.Count).Where(i => node.Children[i].IsShown(drawnHiding)).ToList();
            for (var k = 0; k + 1 < shown.Count; k++) keys[$"{PathKey(path)}:{shown[k]}"] = node.Horizontal;
            foreach (var index in shown) Walk(node.Children[index], new List<int>(path) { index });
        }
        Walk(tree, new List<int>());
        return keys;
    }

    /// <summary>Where every element and divider goes in <paramref name="size"/>: the same Lengths as the geometry and the
    /// keyboard (MosaicSplitRoom), each pane at least its least while they fit.</summary>
    void Plan(Size size, Action<UIElement, Rect> place)
    {
        var bounds = new Rect(0, 0, size.Width, size.Height);
        if (AloneNow is { } only && hosts.TryGetValue(only, out var single))
        {
            place(single, bounds);
            return;
        }
        if (root is { } tree && tree.IsShown(drawnHiding)) Place(tree, new List<int>(), bounds, place);
    }

    void Place(MosaicNode node, List<int> path, Rect rect, Action<UIElement, Rect> place)
    {
        if (node.PanelId is { } id)
        {
            if (hosts.TryGetValue(id, out var host)) place(host, rect);
            return;
        }
        var key = PathKey(path);
        var fractions = live.TryGetValue(key, out var dragged) ? dragged : node.Fractions;
        var horizontal = node.Horizontal;
        var room = MosaicSplitRoom.Of(node, fractions, horizontal ? rect.Width : rect.Height, metrics.Gap, Least, drawnHiding);
        var offset = horizontal ? rect.X : rect.Y;
        for (var at = 0; at < room.Shown.Count; at++)
        {
            var index = room.Shown[at];
            var length = Math.Max(0, room.Lengths[at]);
            var child = horizontal ? new Rect(offset, rect.Y, length, rect.Height) : new Rect(rect.X, offset, rect.Width, length);
            Place(node.Children[index], new List<int>(path) { index }, child, place);
            offset += length;
            if (at + 1 >= room.Shown.Count) continue;
            if (dividers.TryGetValue($"{key}:{index}", out var divider))
            {
                divider.Bind(path, at, room, node.Fractions);
                place(divider, horizontal
                    ? new Rect(offset, rect.Y, metrics.Gap, rect.Height)
                    : new Rect(rect.X, offset, rect.Width, metrics.Gap));
            }
            offset += metrics.Gap;
        }
    }
}

/// <summary>The panel that lays out the elements and dividers where the tree's plan says.</summary>
internal sealed partial class MosaicSurface : Panel
{
    internal Action<Size, Action<UIElement, Rect>>? Plan { get; set; }

    protected override Size MeasureOverride(Size availableSize)
    {
        var size = new Size(double.IsFinite(availableSize.Width) ? availableSize.Width : 0,
            double.IsFinite(availableSize.Height) ? availableSize.Height : 0);
        Plan?.Invoke(size, (element, rect) => element.Measure(new Size(rect.Width, rect.Height)));
        return size;
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        var placed = new HashSet<UIElement>();
        Plan?.Invoke(finalSize, (element, rect) =>
        {
            placed.Add(element);
            element.Arrange(rect);
        });
        // An element or divider the plan does not place this time takes no room and gets no input.
        foreach (var child in Children)
            if (!placed.Contains(child)) child.Arrange(new Rect(0, 0, 0, 0));
        return finalSize;
    }
}

/// <summary>The grip between two panes: a hairline that thickens on hover, with the resize cursor (§3, §6).</summary>
internal sealed partial class MosaicDividerHandle : UserControl
{
    readonly MosaicTreeView view;
    readonly Grid area = new() { Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
    readonly Rectangle line = new();
    IReadOnlyList<int> path = Array.Empty<int>();
    int place;
    MosaicSplitRoom? room;
    IReadOnlyList<double> fractions = Array.Empty<double>();
    bool horizontal;
    bool hovering;
    bool dragging;
    Point start;
    double[] dragBase = Array.Empty<double>();
    MosaicStyle? style;

    internal MosaicDividerHandle(MosaicTreeView view)
    {
        this.view = view;
        IsTabStop = true;
        UseSystemFocusVisuals = true;
        area.Children.Add(line);
        Content = area;
        AutomationProperties.SetName(this, MosaicText.Divider);
        AutomationProperties.SetHelpText(this, MosaicText.DividerHelp);
        ToolTipService.SetToolTip(this, MosaicText.DividerHelp);
        PointerEntered += (_, _) => { hovering = true; Paint(); };
        PointerExited += (_, _) => { hovering = false; Paint(); };
        PointerPressed += OnPressed;
        PointerMoved += OnMoved;
        PointerReleased += (_, e) => End(e.Pointer);
        PointerCaptureLost += (_, e) => End(e.Pointer);
        DoubleTapped += (_, e) =>
        {
            e.Handled = true;
            if (room is { } current) view.CommitFractions(path, current.Equalized(fractions));
        };
        KeyDown += OnKey;
    }

    /// <summary>Its axis and the style; the plan binds it to its split each time it lays out.</summary>
    internal void Show(bool isHorizontal, MosaicStyle chrome)
    {
        horizontal = isHorizontal;
        style = chrome;
        ProtectedCursor = InputSystemCursor.Create(horizontal ? InputSystemCursorShape.SizeWestEast : InputSystemCursorShape.SizeNorthSouth);
        Paint();
    }

    /// <summary>The split it moves: its path, the shown place it follows, the room as it is on screen and the split's own fractions.</summary>
    internal void Bind(IReadOnlyList<int> splitPath, int shownPlace, MosaicSplitRoom splitRoom, IReadOnlyList<double> splitFractions)
    {
        path = splitPath.ToArray();
        place = shownPlace;
        room = splitRoom;
        fractions = splitFractions;
    }

    void Paint()
    {
        if (style is not { } chrome) return;
        var strong = hovering || dragging;
        line.Fill = strong ? chrome.Hover : chrome.Line;
        var thickness = strong ? 2 : chrome.LineWidth;
        if (horizontal)
        {
            line.Width = thickness;
            line.ClearValue(FrameworkElement.HeightProperty);
            line.HorizontalAlignment = HorizontalAlignment.Center;
            line.VerticalAlignment = VerticalAlignment.Stretch;
        }
        else
        {
            line.Height = thickness;
            line.ClearValue(FrameworkElement.WidthProperty);
            line.HorizontalAlignment = HorizontalAlignment.Stretch;
            line.VerticalAlignment = VerticalAlignment.Center;
        }
    }

    void OnPressed(object sender, PointerRoutedEventArgs e)
    {
        if (room is not { } current) return;
        dragging = CapturePointer(e.Pointer);
        if (!dragging) return;
        start = e.GetCurrentPoint(view).Position;
        dragBase = current.OnScreen(fractions);
        e.Handled = true;
        Paint();
    }

    void OnMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!dragging || room is not { } current) return;
        var now = e.GetCurrentPoint(view).Position;
        var moved = horizontal ? now.X - start.X : now.Y - start.Y;
        view.SetLive(path, current.Resized(dragBase, place, moved / current.Available));
        e.Handled = true;
    }

    void End(Pointer pointer)
    {
        if (!dragging) return;
        dragging = false;
        ReleasePointerCapture(pointer);
        Paint();
        view.CommitLive(path);
    }

    void OnKey(object sender, KeyRoutedEventArgs e)
    {
        var step = e.Key switch
        {
            Windows.System.VirtualKey.Left or Windows.System.VirtualKey.Up => -MosaicMetrics.KeyStep,
            Windows.System.VirtualKey.Right or Windows.System.VirtualKey.Down => MosaicMetrics.KeyStep,
            _ => 0,
        };
        if (step == 0 || room is not { } current) return;
        e.Handled = true;
        view.CommitFractions(path, current.Resized(current.OnScreen(fractions), place, step));
    }

    /// <summary>Where the divider is, in percent of its split's shown room, for Narrator.</summary>
    double Position()
    {
        if (room is not { } current || current.ShownShare <= 0) return 0;
        var screen = current.OnScreen(fractions);
        var before = 0.0;
        for (var at = 0; at <= place && at < current.Shown.Count; at++) before += screen[current.Shown[at]];
        return before / current.ShownShare * 100;
    }

    void SetPosition(double percent)
    {
        if (room is not { } current) return;
        view.CommitFractions(path, current.Resized(current.OnScreen(fractions), place, (percent - Position()) / 100));
    }

    protected override AutomationPeer OnCreateAutomationPeer() =>
        new AdjusterPeer(this, Position, 0, 100, MosaicMetrics.KeyStep * 100, SetPosition);
}
