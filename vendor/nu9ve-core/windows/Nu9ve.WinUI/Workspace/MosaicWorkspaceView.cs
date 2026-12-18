using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Workspace;
using Nu9ve.WinUI.Controls;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Rectangle = Microsoft.UI.Xaml.Shapes.Rectangle;

namespace Nu9ve.WinUI.Workspace;

// nu9ve-workspace-v1 §3, §6 and §7 · origen: MosaicWorkspaceView.swift y MosaicTreeView.swift de
// swift/Sources/Nu9veWorkspaceUI. A whole workspace drawn from a PanelLayout and the app's registry: the tree with its
// draggable dividers, each panel in a frame with a compact header (its kind's glyph, its title, maximize and close)
// painted with MosaicStyle, a header dragged beside another panel or onto it (swap), and the focused panel marked by its
// frame and for Narrator. Hidden and folded panels (§3) are not drawn but keep their place and share.
//
// The view keeps no layout of its own and computes no change by hand: every change (a divider released, a click that
// focuses, a close, a move, a renderer's update, a command) is the pure function of Nu9ve.Workspace applied to the
// layout it was given, raised as LayoutChanged. Whoever uses it sends that layout to its store (the engine) and gives
// it back through Layout; until then the view shows the layout it has. What is of the window and not of the layout
// (the maximized panel, the folded ones, a divider being dragged) lives here and is never saved.
//
// Divergencias Windows: the drop uses WinUI's drag and drop with the panel's id in the package; the divider and the
// side column are adjusted by Narrator through the RangeValue pattern and by the arrow keys when focused.

/// <summary>Why the view proposes a new layout.</summary>
public enum MosaicChange
{
    /// <summary>A divider released, double-clicked or moved from the keyboard.</summary>
    Fractions,
    /// <summary>A panel clicked or focused from the keyboard.</summary>
    Focus,
    /// <summary>A header dropped beside another panel or onto it.</summary>
    Move,
    /// <summary>The close button of a header.</summary>
    Close,
    /// <summary>A renderer changed its panel (<see cref="PanelContext.Update"/>).</summary>
    Panel,
    /// <summary>A command run with <see cref="MosaicWorkspaceView.Run"/>.</summary>
    Command,
}

/// <summary>The layout the view proposes and why.</summary>
public sealed class MosaicLayoutChangedEventArgs(PanelLayout layout, MosaicChange reason) : EventArgs
{
    public PanelLayout Layout { get; } = layout;
    public MosaicChange Reason { get; } = reason;
}

/// <summary>
/// The open workspace (§1, §3, §6, §7): the maximized panel alone, the tree, or <see cref="EmptyContent"/>. Give it
/// <see cref="Registry"/> and <see cref="Layout"/>; listen to <see cref="LayoutChanged"/>, send the layout to the store
/// and set <see cref="Layout"/> with what the store keeps (or right away, optimistically).
/// </summary>
public sealed partial class MosaicWorkspaceView : UserControl
{
    static readonly IReadOnlySet<string> None = new HashSet<string>();

    readonly MosaicSurface surface = new();
    readonly Border emptyHost = new();
    readonly Dictionary<string, MosaicPanelFrame> frames = new(StringComparer.Ordinal);
    readonly Dictionary<string, MosaicDividerHandle> dividers = new(StringComparer.Ordinal);
    readonly Dictionary<string, double[]> live = new(StringComparer.Ordinal);
    PanelLayout layout = new();
    PanelRegistry registry = new();
    MosaicMetrics metrics = new();
    MosaicStyle? customStyle;
    MosaicStyle style = MosaicStyle.Current();
    UIElement? emptyContent;
    string? maximized;
    IReadOnlySet<string> hidden = None;
    IReadOnlySet<string> folded = None;
    IReadOnlySet<string> drawnHiding = None;

    public MosaicWorkspaceView()
    {
        IsTabStop = false;
        surface.Plan = Plan;
        var root = new Grid();
        root.Children.Add(surface);
        root.Children.Add(emptyHost);
        Content = root;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        SizeChanged += (_, _) => Refold();
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Restyle(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
        Sync();
    }

    // ----- What the owner gives -----

    /// <summary>The layout to draw. Setting it ends any divider being dragged and redraws; panel views are kept by id.</summary>
    public PanelLayout Layout
    {
        get => layout;
        set
        {
            layout = value;
            live.Clear();
            Sync();
        }
    }

    /// <summary>The app's renderers by kind. Setting it makes every panel's view again.</summary>
    public PanelRegistry Registry
    {
        get => registry;
        set
        {
            registry = value;
            foreach (var frame in frames.Values) frame.Rebuild(registry);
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

    /// <summary>The chrome's brushes and measures; null (the default) follows the theme (<see cref="MosaicStyle.Current"/>).</summary>
    public MosaicStyle? CustomStyle
    {
        get => customStyle;
        set
        {
            customStyle = value;
            Restyle();
        }
    }

    /// <summary>What the view shows without panels; null: «Sin paneles».</summary>
    public UIElement? EmptyContent
    {
        get => emptyContent;
        set
        {
            emptyContent = value;
            Sync();
        }
    }

    // ----- What belongs to the window -----

    /// <summary>The panel shown alone, or null. A state of the window: never saved (§5).</summary>
    public string? Maximized
    {
        get => maximized;
        set
        {
            if (value == maximized) return;
            maximized = value;
            Sync();
            MaximizedChanged?.Invoke(this, maximized);
        }
    }

    /// <summary>The panels folded now because the window has no room for them (§3 «Plegar»). Not saved.</summary>
    public IReadOnlySet<string> Folded => folded;

    /// <summary>Whether a panel is drawn now: in the tree, neither hidden nor folded (or the one maximized).</summary>
    public bool IsDrawn(string id) =>
        maximized is { } alone ? alone == id : layout.Root?.Contains(id) == true && !drawnHiding.Contains(id);

    // ----- What the view says -----

    /// <summary>A new layout the view proposes. The view does not apply it: set <see cref="Layout"/>.</summary>
    public event EventHandler<MosaicLayoutChangedEventArgs>? LayoutChanged;

    /// <summary>The maximized panel changed (null: the mosaic is back).</summary>
    public event EventHandler<string?>? MaximizedChanged;

    /// <summary>The folded panels changed (the window grew or shrank).</summary>
    public event EventHandler<IReadOnlySet<string>>? FoldedChanged;

    /// <summary><c>workspace.reset</c> was run: the app reads its preset and asks its store to forget this workspace (§5).</summary>
    public event EventHandler? ResetRequested;

    // ----- Commands (§6) -----

    /// <summary>
    /// Runs a command of the mosaic on the layout it has, with the window's maximized and folded panels
    /// (<see cref="WorkspaceCommands.Apply"/>), and raises what changed. <paramref name="newPanel"/> makes the copy a split
    /// adds (null: splitting does nothing). False when nothing changed.
    /// </summary>
    public bool Run(WorkspaceCommand command, Func<WorkspacePanel, string, WorkspacePanel>? newPanel = null)
    {
        if (command == WorkspaceCommand.Reset)
        {
            Maximized = null;
            ResetRequested?.Invoke(this, EventArgs.Empty);
            return true;
        }
        var step = layout.Apply(command, maximized, folded, newPanel);
        if (!step.Changed) return false;
        var proposed = step.Layout;
        Maximized = step.Maximized;
        if (!proposed.Equals(layout)) Propose(proposed, MosaicChange.Command);
        return true;
    }

    /// <summary>Whether a command would change something now (to enable it in a menu). A split counts with a copy of the panel.</summary>
    public bool CanRun(WorkspaceCommand command) =>
        command == WorkspaceCommand.Reset
        || layout.Apply(command, maximized, folded, (spec, id) => spec with { Id = id }).Changed;

    // ----- Changes from the frames and dividers -----

    internal void RequestFocus(string id)
    {
        if (layout.Focused == id || layout.Panel(id) is null) return;
        if (maximized is not null && maximized != id) Maximized = id;
        Propose(layout.Focus(id), MosaicChange.Focus);
    }

    internal void ToggleMaximize(string id) => Maximized = maximized == id ? null : id;

    internal void RequestClose(string id)
    {
        if (maximized == id) Maximized = null;
        Propose(layout.Remove(id), MosaicChange.Close);
    }

    internal void RequestMove(string dragged, string target, MosaicEdge edge)
    {
        if (dragged == target || layout.Panel(dragged) is null) return;
        if (layout.TryMove(dragged, target, edge, out var moved)) Propose(moved, MosaicChange.Move);
    }

    internal void RequestUpdate(WorkspacePanel panel)
    {
        var next = layout.Update(panel);
        if (!next.Equals(layout)) Propose(next, MosaicChange.Panel);
    }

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

    internal void CommitFractions(IReadOnlyList<int> path, double[] fractions)
    {
        var next = layout.WithFractions(fractions, path);
        if (next.Equals(layout))
        {
            live.Remove(PathKey(path));
            surface.InvalidateMeasure();
            return;
        }
        live[PathKey(path)] = [.. next.Root?.NodeAt(path)?.Fractions ?? fractions];
        Propose(next, MosaicChange.Fractions);
    }

    void Propose(PanelLayout next, MosaicChange reason) => LayoutChanged?.Invoke(this, new MosaicLayoutChangedEventArgs(next, reason));

    // ----- Drawing -----

    MosaicSize Least(string id) => layout.Panel(id) is { } panel
        ? registry.MinimumSize(panel, metrics.MinimumPane)
        : new MosaicSize(metrics.MinimumPane, metrics.MinimumPane);

    static string PathKey(IReadOnlyList<int> path) => "r" + string.Concat(path.Select(i => "." + i));

    void OnTheme(bool _) => Restyle();

    void Restyle()
    {
        style = customStyle ?? MosaicStyle.Current();
        Sync();
    }

    IReadOnlySet<string> FoldedNow(IReadOnlySet<string> hiding)
    {
        if (layout.Root is not { } root || ActualWidth <= 0 || ActualHeight <= 0) return None;
        var order = registry.FoldOrder(layout);
        if (order.Count == 0) return None;
        return root.Folding(order, new MosaicSize(ActualWidth, ActualHeight), metrics.Gap, Least, hiding);
    }

    void Refold()
    {
        if (!FoldedNow(hidden).SetEquals(folded)) Sync();
    }

    /// <summary>Brings the frames and dividers in step with the layout, the window's state and the style.</summary>
    void Sync()
    {
        var root = layout.Root;
        if (maximized is { } alone && (layout.Panel(alone) is null || layout.Hidden.Contains(alone)))
        {
            maximized = null;
            MaximizedChanged?.Invoke(this, null);
        }
        // The last panel shown is drawn anyway (§3).
        hidden = root?.IsShown(layout.Hiding) == true ? layout.Hiding : None;
        var nowFolded = FoldedNow(hidden);
        var foldChanged = !nowFolded.SetEquals(folded);
        folded = nowFolded;
        drawnHiding = new HashSet<string>(hidden.Concat(folded));

        var ids = layout.Panels.Select(p => p.Id).ToHashSet();
        foreach (var id in frames.Keys.Where(known => !ids.Contains(known)).ToList())
        {
            surface.Children.Remove(frames[id]);
            frames.Remove(id);
        }
        foreach (var panel in layout.Panels)
        {
            if (!frames.TryGetValue(panel.Id, out var frame))
            {
                frame = new MosaicPanelFrame(this, panel, registry);
                frames[panel.Id] = frame;
                surface.Children.Add(frame);
            }
            frame.Show(panel, layout.Focused == panel.Id, maximized == panel.Id, style, registry);
            frame.Visibility = IsDrawn(panel.Id) ? Visibility.Visible : Visibility.Collapsed;
        }

        var wanted = maximized is null && root is not null ? DividerKeys(root) : new Dictionary<string, bool>();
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

        emptyHost.Child = root is null ? emptyContent ?? new NuEmptyState { Message = MosaicText.NoPanels, Glyph = "\uF0E2" } : null;
        emptyHost.Visibility = root is null ? Visibility.Visible : Visibility.Collapsed;
        surface.InvalidateMeasure();
        if (foldChanged) FoldedChanged?.Invoke(this, folded);
    }

    /// <summary>The dividers the tree needs now: one after each shown child of a split but the last shown, keyed by the
    /// split's path and the child's index.</summary>
    Dictionary<string, bool> DividerKeys(MosaicNode root)
    {
        var keys = new Dictionary<string, bool>(StringComparer.Ordinal);
        void Walk(MosaicNode node, List<int> path)
        {
            if (node.IsPanel) return;
            var shown = Enumerable.Range(0, node.Children.Count).Where(i => node.Children[i].IsShown(drawnHiding)).ToList();
            for (var k = 0; k + 1 < shown.Count; k++) keys[$"{PathKey(path)}:{shown[k]}"] = node.Horizontal;
            foreach (var index in shown) Walk(node.Children[index], [.. path, index]);
        }
        Walk(root, []);
        return keys;
    }

    /// <summary>Where every frame and divider goes in <paramref name="size"/>: the same Lengths as the geometry and the
    /// keyboard (MosaicSplitRoom), each pane at least its least while they fit.</summary>
    void Plan(Size size, Action<UIElement, Rect> place)
    {
        var bounds = new Rect(0, 0, size.Width, size.Height);
        if (maximized is { } alone && frames.TryGetValue(alone, out var single))
        {
            place(single, bounds);
            return;
        }
        if (layout.Root is { } root && root.IsShown(drawnHiding)) Place(root, [], bounds, place);
    }

    void Place(MosaicNode node, List<int> path, Rect rect, Action<UIElement, Rect> place)
    {
        if (node.PanelId is { } id)
        {
            if (frames.TryGetValue(id, out var frame)) place(frame, rect);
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
            Place(node.Children[index], [.. path, index], child, place);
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

    protected override AutomationPeer OnCreateAutomationPeer() => new FrameworkElementAutomationPeer(this);
}

/// <summary>The panel that lays out the frames and dividers where the view's plan says.</summary>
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
        // A frame or divider the plan does not place this time takes no room and gets no input.
        foreach (var child in Children)
            if (!placed.Contains(child)) child.Arrange(new Rect(0, 0, 0, 0));
        return finalSize;
    }
}

/// <summary>One panel: its header and its renderer's view, in the skin's frame (§7).</summary>
internal sealed partial class MosaicPanelFrame : UserControl
{
    const string DragKey = "nu9ve.workspace.panel";

    readonly MosaicWorkspaceView view;
    readonly Grid outer = new();
    readonly Border border = new();
    readonly Grid header = new() { Height = MosaicMetrics.HeaderHeight, Padding = new Thickness(6, 0, 4, 0), ColumnSpacing = 6 };
    readonly FontIcon icon = new() { FontSize = 13, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets") };
    readonly TextBlock title = new()
    {
        FontSize = 13, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis, MaxLines = 1,
        VerticalAlignment = VerticalAlignment.Center, MinWidth = 48,
    };
    readonly Grid grip = new() { Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), CanDrag = true, ColumnSpacing = 6 };
    readonly Button maximize;
    readonly Button close;
    readonly Rectangle rule = new();
    readonly Border body = new();
    readonly Border hint = new() { IsHitTestVisible = false, Visibility = Visibility.Collapsed, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
    readonly FontIcon maximizeIcon = new() { FontSize = 12, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets") };
    readonly FontIcon closeIcon = new() { FontSize = 12, Glyph = "\uE711", FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets") };
    PanelContext context;
    string kind;
    bool focused;
    bool isMaximized;

    internal string Id => context.Panel.Id;
    internal bool IsFocusedPanel => focused;

    internal MosaicPanelFrame(MosaicWorkspaceView view, WorkspacePanel panel, PanelRegistry registry)
    {
        this.view = view;
        Margin = new Thickness(2);
        IsTabStop = false;
        kind = panel.Kind;
        context = new PanelContext(panel, next => view.RequestUpdate(next));

        maximize = HeaderButton(maximizeIcon, () => view.ToggleMaximize(Id));
        close = HeaderButton(closeIcon, () => view.RequestClose(Id));
        grip.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grip.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        icon.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetAccessibilityView(icon, AccessibilityView.Raw);
        grip.Children.Add(icon);
        Grid.SetColumn(title, 1);
        grip.Children.Add(title);
        grip.DragStarting += (_, e) =>
        {
            e.Data.SetText(Id);
            e.Data.Properties[DragKey] = Id;
            e.Data.RequestedOperation = DataPackageOperation.Move;
        };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.Children.Add(grip);
        Grid.SetColumn(maximize, 1);
        header.Children.Add(maximize);
        Grid.SetColumn(close, 2);
        header.Children.Add(close);

        var column = new Grid();
        column.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        column.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        column.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        column.Children.Add(header);
        Grid.SetRow(rule, 1);
        column.Children.Add(rule);
        Grid.SetRow(body, 2);
        column.Children.Add(body);
        border.Child = column;
        outer.Children.Add(border);
        outer.Children.Add(hint);
        Content = outer;

        body.Child = registry.Create(context);

        // A click anywhere in the panel, its content included, focuses it (even when the content handles the click).
        AddHandler(PointerPressedEvent, new PointerEventHandler((_, _) => view.RequestFocus(Id)), true);
        GotFocus += (_, _) => view.RequestFocus(Id);

        AllowDrop = true;
        DragOver += OnDragOver;
        DragLeave += (_, _) => hint.Visibility = Visibility.Collapsed;
        Drop += OnDrop;
    }

    /// <summary>The panel as the layout has it now, and whether it has the focus or is shown alone.</summary>
    internal void Show(WorkspacePanel panel, bool isFocused, bool alone, MosaicStyle chrome, PanelRegistry registry)
    {
        if (panel.Kind != kind)
        {
            kind = panel.Kind;
            context = new PanelContext(panel, next => view.RequestUpdate(next));
            body.Child = registry.Create(context);
        }
        var wasFocused = focused;
        focused = isFocused;
        isMaximized = alone;
        context.Set(panel, isFocused, alone);

        var text = registry.Title(panel);
        title.Text = text;
        ToolTipService.SetToolTip(title, text);
        AutomationProperties.SetName(this, text);
        icon.Glyph = registry.Glyph(panel);
        icon.Foreground = chrome.Muted;
        title.Foreground = chrome.Ink;
        if (chrome.Font is { } font) title.FontFamily = font;
        maximizeIcon.Glyph = alone ? "\uE73F" : "\uE740";
        maximizeIcon.Foreground = chrome.Muted;
        closeIcon.Foreground = chrome.Muted;
        var maximizeLabel = alone ? MosaicText.Restore : MosaicText.Maximize;
        AutomationProperties.SetName(maximize, maximizeLabel);
        ToolTipService.SetToolTip(maximize, maximizeLabel);
        close.Visibility = registry.Closable(panel) ? Visibility.Visible : Visibility.Collapsed;

        header.Background = chrome.Header;
        rule.Fill = chrome.Line;
        rule.Height = chrome.LineWidth;
        border.Background = chrome.Surface;
        border.CornerRadius = new CornerRadius(chrome.Radius);
        border.BorderBrush = isFocused ? chrome.Focus : chrome.Line;
        border.BorderThickness = new Thickness(isFocused ? chrome.FocusWidth : chrome.LineWidth);
        hint.Background = chrome.DropFill;
        hint.BorderBrush = chrome.Focus;
        hint.BorderThickness = new Thickness(chrome.FocusWidth);
        hint.CornerRadius = new CornerRadius(chrome.Radius);

        if (wasFocused != isFocused && FrameworkElementAutomationPeer.FromElement(this) is { } peer)
            peer.RaisePropertyChangedEvent(SelectionItemPatternIdentifiers.IsSelectedProperty, wasFocused, isFocused);
    }

    /// <summary>The registry changed: the renderer's view made again.</summary>
    internal void Rebuild(PanelRegistry registry)
    {
        context = new PanelContext(context.Panel, next => view.RequestUpdate(next));
        body.Child = registry.Create(context);
    }

    internal bool IsMaximized => isMaximized;

    Button HeaderButton(FontIcon glyph, Action action)
    {
        var button = new Button
        {
            Content = glyph, Width = 22, Height = 22, MinWidth = 0, MinHeight = 0, Padding = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
            VerticalAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetAccessibilityView(glyph, AccessibilityView.Raw);
        button.Click += (_, _) => action();
        return button;
    }

    static string? Dragged(DragEventArgs e) =>
        e.DataView.Properties.TryGetValue(DragKey, out var value) && value is string id ? id : null;

    void OnDragOver(object sender, DragEventArgs e)
    {
        if (Dragged(e) is not { } dragged || dragged == Id) return;
        e.AcceptedOperation = DataPackageOperation.Move;
        var position = e.GetPosition(outer);
        var size = new MosaicSize(outer.ActualWidth, outer.ActualHeight);
        var rect = MosaicEdges.At(new MosaicPoint(position.X, position.Y), size).HintRect(size);
        hint.Margin = new Thickness(rect.X, rect.Y, 0, 0);
        hint.Width = rect.Width;
        hint.Height = rect.Height;
        hint.Visibility = Visibility.Visible;
    }

    void OnDrop(object sender, DragEventArgs e)
    {
        hint.Visibility = Visibility.Collapsed;
        if (Dragged(e) is not { } dragged || dragged == Id) return;
        var position = e.GetPosition(outer);
        var edge = MosaicEdges.At(new MosaicPoint(position.X, position.Y), new MosaicSize(outer.ActualWidth, outer.ActualHeight));
        view.RequestMove(dragged, Id, edge);
    }

    protected override AutomationPeer OnCreateAutomationPeer() => new PanelFramePeer(this);

    internal void Select() => view.RequestFocus(Id);

    /// <summary>§6: each panel is an element named by its header, and the one with the focus is selected.</summary>
    sealed partial class PanelFramePeer : FrameworkElementAutomationPeer, ISelectionItemProvider
    {
        readonly MosaicPanelFrame owner;

        public PanelFramePeer(MosaicPanelFrame frame) : base(frame) => owner = frame;

        protected override object GetPatternCore(PatternInterface patternInterface) =>
            patternInterface == PatternInterface.SelectionItem ? this : base.GetPatternCore(patternInterface);

        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Group;

        public bool IsSelected => owner.IsFocusedPanel;
        public IRawElementProviderSimple SelectionContainer => null!;
        public void AddToSelection() => owner.Select();
        public void RemoveFromSelection() { }
        public void Select() => owner.Select();
    }
}

/// <summary>The grip between two panes: a hairline that thickens on hover, with the resize cursor (§3, §6).</summary>
internal sealed partial class MosaicDividerHandle : UserControl
{
    readonly MosaicWorkspaceView view;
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
    double[] dragBase = [];
    MosaicStyle? style;

    internal MosaicDividerHandle(MosaicWorkspaceView view)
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
