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
using Rectangle = Microsoft.UI.Xaml.Shapes.Rectangle;

namespace Nu9ve.WinUI.Workspace;

// nu9ve-workspace-v1 §3, §6 and §7 · origen: swift/Sources/Nu9veWorkspaceUI/MosaicWorkspaceView.swift. A whole
// workspace drawn from a PanelLayout and the app's registry, on a MosaicTreeView (the tree with its draggable dividers,
// as in Swift): each panel in a frame with a compact header (its kind's glyph, its title, maximize and close) painted
// with MosaicStyle, a header dragged beside another panel or onto it (swap), and the focused panel marked by its frame
// and for Narrator. Hidden and folded panels (§3) are not drawn but keep their place and share.
//
// The view keeps no layout of its own and computes no change by hand: every change (a divider released, a click that
// focuses, a close, a move, a renderer's update, a command) is the pure function of Nu9ve.Workspace applied to the
// layout it was given, raised as LayoutChanged. Whoever uses it sends that layout to its store (the engine) and gives
// it back through Layout; until then the view shows the layout it has. What is of the window and not of the layout
// (the maximized panel, the folded ones, a divider being dragged) lives here and in the tree, and is never saved.
//
// Divergencias Windows: the drop uses WinUI's drag and drop with the panel's id in the package; the maximized panel is
// the tree's Alone, so its frame keeps its parent.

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
    readonly MosaicTreeView tree = new();
    readonly Border emptyHost = new();
    readonly Dictionary<string, MosaicPanelFrame> frames = new(StringComparer.Ordinal);
    PanelLayout layout = new();
    PanelRegistry registry = new();
    MosaicMetrics metrics = new();
    MosaicStyle? customStyle;
    MosaicStyle style = MosaicStyle.Current();
    UIElement? emptyContent;
    string? maximized;

    public MosaicWorkspaceView()
    {
        IsTabStop = false;
        tree.Minimum = Least;
        tree.PanelContent = id => frames.GetValueOrDefault(id);
        tree.TreeChanged += (_, e) =>
        {
            var next = layout.WithFractions(e.Fractions, e.Path);
            if (!next.Equals(layout)) Propose(next, MosaicChange.Fractions);
        };
        tree.FoldedChanged += (_, now) => FoldedChanged?.Invoke(this, now);
        var root = new Grid();
        root.Children.Add(tree);
        root.Children.Add(emptyHost);
        Content = root;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Restyle(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
        Sync(newLayout: true);
    }

    // ----- What the owner gives -----

    /// <summary>The layout to draw. Setting it ends any divider being dragged and redraws; panel views are kept by id.</summary>
    public PanelLayout Layout
    {
        get => layout;
        set
        {
            layout = value;
            Sync(newLayout: true);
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
    public IReadOnlySet<string> Folded => tree.Folded;

    /// <summary>Whether a panel is drawn now: in the tree, neither hidden nor folded (or the one maximized).</summary>
    public bool IsDrawn(string id) => tree.IsDrawn(id);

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
    /// (<see cref="WorkspaceCommands.Apply(PanelLayout, WorkspaceCommand, string, IReadOnlySet{string}, Func{WorkspacePanel, string, WorkspacePanel})"/>),
    /// and raises what changed. <paramref name="newPanel"/> makes the copy a split adds (null: splitting does nothing).
    /// False when nothing changed.
    /// </summary>
    public bool Run(WorkspaceCommand command, Func<WorkspacePanel, string, WorkspacePanel>? newPanel = null)
    {
        if (command == WorkspaceCommand.Reset)
        {
            Maximized = null;
            ResetRequested?.Invoke(this, EventArgs.Empty);
            return true;
        }
        var step = layout.Apply(command, maximized, tree.Folded, newPanel);
        if (!step.Changed) return false;
        var proposed = step.Layout;
        Maximized = step.Maximized;
        if (!proposed.Equals(layout)) Propose(proposed, MosaicChange.Command);
        return true;
    }

    /// <summary>Whether a command would change something now (to enable it in a menu). A split counts with a copy of the panel.</summary>
    public bool CanRun(WorkspaceCommand command) =>
        command == WorkspaceCommand.Reset
        || layout.Apply(command, maximized, tree.Folded, (spec, id) => spec with { Id = id }).Changed;

    // ----- Changes from the frames -----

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

    void Propose(PanelLayout next, MosaicChange reason) => LayoutChanged?.Invoke(this, new MosaicLayoutChangedEventArgs(next, reason));

    // ----- Drawing -----

    MosaicSize Least(string id) => layout.Panel(id) is { } panel
        ? registry.MinimumSize(panel, metrics.MinimumPane)
        : new MosaicSize(metrics.MinimumPane, metrics.MinimumPane);

    void OnTheme(bool _) => Restyle();

    void Restyle()
    {
        style = customStyle ?? MosaicStyle.Current();
        Sync();
    }

    /// <summary>Brings the frames in step with the layout, the window's state and the style, and gives the tree its root,
    /// hidden, fold order, maximized panel, metrics and style in one redraw. <paramref name="newLayout"/>: the owner set
    /// <see cref="Layout"/>, so a divider being dragged ends.</summary>
    void Sync(bool newLayout = false)
    {
        var root = layout.Root;
        if (maximized is { } alone && (layout.Panel(alone) is null || layout.Hidden.Contains(alone)))
        {
            maximized = null;
            MaximizedChanged?.Invoke(this, null);
        }

        var ids = layout.Panels.Select(p => p.Id).ToHashSet();
        var gone = frames.Keys.Where(known => !ids.Contains(known)).ToList();
        foreach (var id in gone) frames.Remove(id);
        foreach (var panel in layout.Panels)
        {
            if (!frames.TryGetValue(panel.Id, out var frame))
            {
                frame = new MosaicPanelFrame(this, panel, registry);
                frames[panel.Id] = frame;
            }
            frame.Show(panel, layout.Focused == panel.Id, maximized == panel.Id, style, registry);
        }

        tree.Batch(() =>
        {
            // A frame let go leaves the tree even if its id is still there (a layout out of step with its panels).
            foreach (var id in gone) tree.Refresh(id);
            if (newLayout || !ReferenceEquals(tree.Root, root)) tree.Root = root;
            tree.Hidden = layout.Hiding;
            tree.FoldOrder = registry.FoldOrder(layout);
            tree.Alone = maximized;
            tree.Metrics = metrics;
            tree.CustomStyle = style;
        });

        emptyHost.Child = root is null ? emptyContent ?? new NuEmptyState { Message = MosaicText.NoPanels, Glyph = "\uF0E2" } : null;
        emptyHost.Visibility = root is null ? Visibility.Visible : Visibility.Collapsed;
    }

    protected override AutomationPeer OnCreateAutomationPeer() => new FrameworkElementAutomationPeer(this);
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
