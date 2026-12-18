using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI.Controls;

namespace Nuun.Ui;

/// <summary>
/// The Mac's floating action foot (`ActionFooter`): the view's actions on a raised surface at the bottom right, padding
/// 14×8 and 9 between buttons. At most one prominent button. Put it in the page's last row (PageScaffold does) or over
/// the content with <see cref="Overlay"/>.
/// </summary>
public static class ActionFooter
{
    public static NuSurface Build(params UIElement[] actions)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 9, VerticalAlignment = VerticalAlignment.Center };
        foreach (var action in actions) if (action is not null) row.Children.Add(action);
        // The footer holds the view's main actions: each gets its Alt letter (windows-app-v1 §4).
        AccessKeys.Assign(row);
        return new NuSurface
        {
            Kind = SurfaceKind.Panel, Child = row, Padding = new Thickness(14, 8, 14, 8),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new Thickness(Space.S16),
        };
    }

    /// <summary>The content with the footer floating over its bottom edge.</summary>
    public static Grid Overlay(UIElement content, params UIElement[] actions)
    {
        var grid = new Grid();
        grid.Children.Add(content);
        if (actions.Length > 0) grid.Children.Add(Build(actions));
        return grid;
    }
}
