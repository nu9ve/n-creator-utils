using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Windows.Foundation;

namespace Nu9ve.WinUI.Controls;

// nu9ve-theme-v1 §8 «Barra de título» · par del centrado de la navegación en Mac (centro medido sobre la ventana).

/// <summary>
/// Holds the bar's navigation centred on the window, not on the space the TitleBar leaves it between the name and the
/// actions (which differ in width, so the system's centring falls to one side). After each layout it moves its child
/// until the child's centre is the window's, never past the left edge of its slot nor over <see cref="Limit"/>. It
/// only adds a left margin: the child keeps its own size, clicks and Narrator order.
/// </summary>
[ContentProperty(Name = nameof(Child))]
public sealed partial class NuWindowCentered : Grid
{
    readonly Border holder = new() { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Stretch };

    public NuWindowCentered()
    {
        VerticalAlignment = VerticalAlignment.Stretch;
        Children.Add(holder);
        LayoutUpdated += (_, _) => Center();
    }

    public UIElement? Child { get => holder.Child; set { holder.Child = value; holder.Margin = new Thickness(0); } }

    /// <summary>The element to the right (the bar's actions) that the child must not cover; null: no limit.</summary>
    public FrameworkElement? Limit { get; set; }

    /// <summary>The room kept between the child and <see cref="Limit"/>.</summary>
    public double Gap { get; set; } = 8;

    // The child's own width and its slot's. ActualWidth is not enough: a narrowed window squeezes the child against the
    // margin it had, and centring that squeezed width would keep it cut for good.
    double natural, slot = double.PositiveInfinity;

    protected override Size MeasureOverride(Size availableSize)
    {
        slot = availableSize.Width;
        holder.Measure(new Size(double.PositiveInfinity, availableSize.Height));
        natural = Math.Max(0, holder.DesiredSize.Width - holder.Margin.Left);
        return base.MeasureOverride(availableSize);
    }

    void Center()
    {
        if (XamlRoot?.Content is not UIElement root || holder.Child is not FrameworkElement child) return;
        if (child.ActualWidth <= 0) return;
        var width = Math.Max(child.ActualWidth, natural);
        if (width <= 0 || XamlRoot.Size.Width <= 0) return;
        double left;
        try
        {
            var x = child.TransformToVisual(root).TransformPoint(new Point(0, 0)).X;
            // The step that puts the child's centre on the window's; whatever centring the slot applies, a few passes
            // converge (each one only moves by what is still missing).
            left = holder.Margin.Left + XamlRoot.Size.Width / 2 - (x + width / 2);
            if (Limit is { Visibility: Visibility.Visible, ActualWidth: > 0 } limit)
            {
                var limitX = limit.TransformToVisual(root).TransformPoint(new Point(0, 0)).X;
                left = Math.Min(left, holder.Margin.Left + limitX - Gap - (x + width));
            }
        }
        catch (ArgumentException) { return; } // not in the same tree yet
        // Off centre before cut: the child gives up the window's centre when its slot has no room for both.
        left = Math.Min(left, slot - width);
        left = Math.Max(0, Math.Round(left));
        if (Math.Abs(holder.Margin.Left - left) >= 1) holder.Margin = new Thickness(left, 0, 0, 0);
    }
}
