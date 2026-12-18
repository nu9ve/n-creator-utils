using System.Globalization;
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

// windows-app-v1 §2 y nu9ve-workspace-v1 §5–§6 · origen: swift/Sources/Nu9veWorkspaceUI/SidePane.swift. A side column
// that the person resizes and that remembers its width. The width is a preference of the app (Storage, the window's
// own preferences, never a document), kept under `pane.width.<key>`. Narrator and the arrow keys move it 20 DIPs.

/// <summary>The window's side a <see cref="SidePane"/> is on; the grip goes on its inner side.</summary>
public enum SidePaneEdge { Leading, Trailing }

/// <summary>A side column with a grip that resizes it; with a <see cref="Key"/>, the width is remembered.</summary>
public sealed partial class SidePane : UserControl
{
    readonly Grid root = new();
    readonly Border host = new();
    readonly PaneGrip grip;
    SidePaneEdge edge = SidePaneEdge.Leading;
    string? key;
    UIElement? pane;
    double paneWidth = 240;
    double minimum = 160;
    double maximum = 480;

    public SidePane()
    {
        IsTabStop = false;
        grip = new PaneGrip(this);
        root.ColumnDefinitions.Add(new ColumnDefinition());
        root.ColumnDefinitions.Add(new ColumnDefinition());
        root.Children.Add(host);
        root.Children.Add(grip);
        Content = root;
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Relayout(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
        Relayout();
    }

    /// <summary>The window's side the column is on.</summary>
    public SidePaneEdge Edge
    {
        get => edge;
        set
        {
            edge = value;
            Relayout();
        }
    }

    /// <summary>The column's content.</summary>
    public UIElement? Pane
    {
        get => pane;
        set
        {
            pane = value;
            host.Child = value;
        }
    }

    /// <summary>The app's name for this column. Set, the width is read now and saved as <c>pane.width.&lt;key&gt;</c> in
    /// <see cref="Storage"/> (QA keeps its own); null, it is not remembered.</summary>
    public string? Key
    {
        get => key;
        set
        {
            key = value;
            if (key is not null && Storage.Read(StorageName(key)) is { } text
                && double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var saved) && double.IsFinite(saved))
                paneWidth = saved;
            Relayout();
        }
    }

    /// <summary>The width before the person changes it, or as they left it; always within the range.</summary>
    public double PaneWidth
    {
        get => Math.Clamp(paneWidth, minimum, Math.Max(minimum, maximum));
        set
        {
            paneWidth = value;
            Relayout();
        }
    }

    public double MinimumPaneWidth
    {
        get => minimum;
        set
        {
            minimum = value;
            Relayout();
        }
    }

    public double MaximumPaneWidth
    {
        get => maximum;
        set
        {
            maximum = value;
            Relayout();
        }
    }

    /// <summary>The person changed the width (a drag released or a key); the new width.</summary>
    public event EventHandler<double>? PaneWidthChanged;

    static string StorageName(string key) => $"pane.width.{key}";

    void OnTheme(bool _) => grip.Paint();

    void Relayout()
    {
        var leading = edge == SidePaneEdge.Leading;
        root.ColumnDefinitions[0].Width = leading ? new GridLength(PaneWidth) : new GridLength(5);
        root.ColumnDefinitions[1].Width = leading ? new GridLength(5) : new GridLength(PaneWidth);
        Grid.SetColumn(host, leading ? 0 : 1);
        Grid.SetColumn(grip, leading ? 1 : 0);
        grip.Paint();
    }

    /// <summary>While dragging: the width shown, not yet kept.</summary>
    internal void Preview(double width)
    {
        var shown = Math.Clamp(width, minimum, Math.Max(minimum, maximum));
        root.ColumnDefinitions[edge == SidePaneEdge.Leading ? 0 : 1].Width = new GridLength(shown);
    }

    /// <summary>A width the person chose: kept, saved under the key, and raised.</summary>
    internal void Commit(double width)
    {
        paneWidth = Math.Clamp(width, minimum, Math.Max(minimum, maximum));
        if (key is not null) Storage.Write(StorageName(key), paneWidth.ToString("R", CultureInfo.InvariantCulture));
        Relayout();
        PaneWidthChanged?.Invoke(this, paneWidth);
    }

    /// <summary>The grip: a hairline in <c>line</c>, 5 DIPs to grab, the resize cursor; arrows and Narrator by 20 DIPs.</summary>
    sealed partial class PaneGrip : UserControl
    {
        readonly SidePane owner;
        readonly Grid area = new() { Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        readonly Rectangle line = new() { HorizontalAlignment = HorizontalAlignment.Center };
        bool dragging;
        double startX;
        double startWidth;

        internal PaneGrip(SidePane pane)
        {
            owner = pane;
            IsTabStop = true;
            UseSystemFocusVisuals = true;
            area.Children.Add(line);
            Content = area;
            ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.SizeWestEast);
            AutomationProperties.SetName(this, MosaicText.ColumnWidth);
            ToolTipService.SetToolTip(this, MosaicText.ColumnHelp);
            PointerPressed += OnPressed;
            PointerMoved += OnMoved;
            PointerReleased += (_, e) => End(e.Pointer, e.GetCurrentPoint(owner).Position);
            PointerCaptureLost += (_, e) => End(e.Pointer, e.GetCurrentPoint(owner).Position);
            KeyDown += OnKey;
        }

        internal void Paint()
        {
            var style = MosaicStyle.Current();
            line.Fill = dragging ? style.Hover : style.Line;
            line.Width = style.LineWidth;
        }

        double WidthAt(Point point)
        {
            var delta = point.X - startX;
            return owner.edge == SidePaneEdge.Leading ? startWidth + delta : startWidth - delta;
        }

        void OnPressed(object sender, PointerRoutedEventArgs e)
        {
            dragging = CapturePointer(e.Pointer);
            if (!dragging) return;
            startX = e.GetCurrentPoint(owner).Position.X;
            startWidth = owner.PaneWidth;
            e.Handled = true;
            Paint();
        }

        void OnMoved(object sender, PointerRoutedEventArgs e)
        {
            if (!dragging) return;
            owner.Preview(WidthAt(e.GetCurrentPoint(owner).Position));
            e.Handled = true;
        }

        void End(Pointer pointer, Point point)
        {
            if (!dragging) return;
            dragging = false;
            ReleasePointerCapture(pointer);
            Paint();
            owner.Commit(WidthAt(point));
        }

        void OnKey(object sender, KeyRoutedEventArgs e)
        {
            // Right widens a leading column and narrows a trailing one: the grip moves the way the arrow points.
            var step = e.Key switch
            {
                Windows.System.VirtualKey.Left => -MosaicMetrics.SideStep,
                Windows.System.VirtualKey.Right => MosaicMetrics.SideStep,
                _ => 0,
            };
            if (step == 0) return;
            e.Handled = true;
            owner.Commit(owner.PaneWidth + (owner.edge == SidePaneEdge.Leading ? step : -step));
        }

        protected override AutomationPeer OnCreateAutomationPeer() =>
            new AdjusterPeer(this, () => owner.PaneWidth, owner.minimum, Math.Max(owner.minimum, owner.maximum), MosaicMetrics.SideStep, owner.Commit);
    }
}
