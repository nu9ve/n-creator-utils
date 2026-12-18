using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Ui;
using Shapes = Microsoft.UI.Xaml.Shapes;
using Nuun.Core.Localization;

namespace Nuun.Pages.Flows;

/// <summary>
/// A line of stages with branches, not a free canvas: these flows are linear with one fork (FlowsView.swift
/// `FlowPipeline`). Blocks keep 112 high; their width follows the space (128–210) and the line scrolls sideways when
/// it does not fit.
/// </summary>
static class FlowPipeline
{
    const double BlockHeight = 112, Spacing = 14, Connector = 34, MinWidth = 128, MaxWidth = 210;

    public static UIElement Build(ProductFlow flow)
    {
        if (flow.Stages.Count == 0)
        {
            var empty = UI.Text(FlowData.Recipe is null
                ? Loc.T("Sin la receta del motor no hay bloques que dibujar.")
                : Loc.T("La receta no declara bloques para este flujo."), TextRole.Muted, 12);
            return empty;
        }
        var most = flow.Stages.Max(s => s.Count);
        var height = most * BlockHeight + (most - 1) * Spacing;
        var row = new StackPanel { Orientation = Orientation.Horizontal, Height = height };
        var blocks = new List<FrameworkElement>();
        for (var index = 0; index < flow.Stages.Count; index++)
        {
            var stage = flow.Stages[index];
            if (index > 0) row.Children.Add(Connectors(flow.Stages[index - 1], stage, height));
            var column = new StackPanel { Spacing = Spacing, VerticalAlignment = VerticalAlignment.Center };
            foreach (var block in stage)
            {
                var view = Block(block);
                blocks.Add(view);
                column.Children.Add(view);
            }
            row.Children.Add(column);
        }
        var scroll = new ScrollViewer
        {
            Content = row, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollMode = ScrollMode.Auto, VerticalScrollMode = ScrollMode.Disabled, Height = height + 14,
        };
        AutomationProperties.SetName(scroll, Loc.F("Tubería de {0}", flow.Title));
        var stages = flow.Stages.Count;
        void Fit(double available)
        {
            var width = Math.Clamp((available - Connector * (stages - 1)) / stages, MinWidth, MaxWidth);
            foreach (var block in blocks) block.Width = width;
        }
        Fit(MaxWidth * stages);
        scroll.SizeChanged += (_, e) => Fit(e.NewSize.Width);
        return scroll;
    }

    static double Center(int index, int count, double height)
    {
        var total = count * BlockHeight + (count - 1) * Spacing;
        return (height - total) / 2 + index * (BlockHeight + Spacing) + BlockHeight / 2;
    }

    /// <summary>A curve from every block of a stage to every block of the next; dashed where either end is not available.</summary>
    static Canvas Connectors(IReadOnlyList<FlowBlock> from, IReadOnlyList<FlowBlock> to, double height)
    {
        var canvas = new Canvas { Width = Connector, Height = height, IsHitTestVisible = false };
        AutomationProperties.SetAccessibilityView(canvas, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        var ink = ThemeService.Current.Brush("ink");
        for (var i = 0; i < from.Count; i++)
        {
            for (var j = 0; j < to.Count; j++)
            {
                var start = Center(i, from.Count, height);
                var end = Center(j, to.Count, height);
                var pending = from[i].Step == FlowStep.Missing || to[j].Step == FlowStep.Missing;
                var figure = new PathFigure { StartPoint = new Windows.Foundation.Point(0, start) };
                figure.Segments.Add(new BezierSegment
                {
                    Point1 = new Windows.Foundation.Point(Connector * 0.55, start),
                    Point2 = new Windows.Foundation.Point(Connector * 0.45, end),
                    Point3 = new Windows.Foundation.Point(Connector - 4, end),
                });
                var tip = new PathFigure { StartPoint = new Windows.Foundation.Point(Connector - 8, end - 3.5) };
                tip.Segments.Add(new LineSegment { Point = new Windows.Foundation.Point(Connector - 2, end) });
                tip.Segments.Add(new LineSegment { Point = new Windows.Foundation.Point(Connector - 8, end + 3.5) });
                var geometry = new PathGeometry();
                geometry.Figures.Add(figure);
                geometry.Figures.Add(tip);
                var path = new Shapes.Path
                {
                    Data = geometry, Stroke = ink, StrokeThickness = 1.4, Opacity = pending ? 0.25 : 0.45,
                    StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round,
                };
                if (pending) path.StrokeDashArray = new DoubleCollection { 3, 4 };
                canvas.Children.Add(path);
            }
        }
        return canvas;
    }

    /// <summary>One block: its symbol and title, the detail, and how it behaves today at the foot.</summary>
    static FrameworkElement Block(FlowBlock block)
    {
        var theme = ThemeService.Current;
        var missing = block.Step == FlowStep.Missing;
        var radius = theme.Roles.Skin.PanelRadius();
        var fill = new Shapes.Rectangle { Fill = theme.Brush("raised"), Opacity = missing ? 0 : 0.45, RadiusX = radius, RadiusY = radius };
        var edge = new Shapes.Rectangle
        {
            Stroke = theme.Brush("ink"), StrokeThickness = 1, Opacity = missing ? 0.25 : 0.1, RadiusX = radius, RadiusY = radius,
        };
        if (missing) edge.StrokeDashArray = new DoubleCollection { 4, 3 };
        var title = UI.Text(block.Title, TextRole.Body, 13);
        title.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        title.MaxLines = 2;
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        var head = UI.Row(6, UI.Icon(block.Glyph, 14, missing ? "muted" : "accentText"), title);
        var foot = UI.Row(4, UI.Icon(block.Step.Glyph(), 10, "muted"), UI.Text(block.Step.Title(), TextRole.Muted, 10));
        var content = new Grid { Padding = new Thickness(10) };
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.Children.Add(head);
        if (block.Detail.Length > 0)
        {
            var detail = UI.Text(block.Detail, TextRole.Muted, 11);
            detail.MaxLines = 3;
            detail.TextTrimming = TextTrimming.CharacterEllipsis;
            detail.Margin = new Thickness(0, Space.S4, 0, 0);
            Grid.SetRow(detail, 1);
            content.Children.Add(detail);
        }
        Grid.SetRow(foot, 2);
        content.Children.Add(foot);
        var host = new Grid { Height = BlockHeight };
        host.Children.Add(fill);
        host.Children.Add(edge);
        host.Children.Add(content);
        var spoken = $"{block.Title}. {block.Detail}. {block.Step.Title()}";
        AutomationProperties.SetName(host, spoken);
        if (block.Recognizes.Count > 0) ToolTipService.SetToolTip(host, Loc.F("Reconoce: {0}", string.Join(" · ", block.Recognizes)));
        return host;
    }

    /// <summary>What each mark at the foot of a block means.</summary>
    public static UIElement Legend()
    {
        var row = UI.Row(14);
        foreach (var step in new[] { FlowStep.Automatic, FlowStep.Confirmed, FlowStep.Manual, FlowStep.Missing })
            row.Children.Add(UI.Row(4, UI.Icon(step.Glyph(), 10, "muted"), UI.Text(step.Title(), TextRole.Muted, 11)));
        return row;
    }
}
