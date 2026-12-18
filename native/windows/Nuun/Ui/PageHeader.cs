using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI;

namespace Nuun.Ui;

/// <summary>
/// The head of a page, as on Mac: the title in the skin's display face, one muted line that says what the page is for,
/// and the page's own actions on the right. Terminal writes the title as a prompt.
/// </summary>
public static class PageHeader
{
    public static Grid Build(string title, string subtitle, params UIElement[] actions)
    {
        var theme = ThemeService.Current;
        var terminal = theme.Roles.Skin == Nu9ve.Theme.ThemeSkin.Terminal && !theme.HighContrast;
        var heading = new TextBlock
        {
            Text = terminal ? $"> {title}" : title,
            FontFamily = theme.DisplayFont, FontSize = 22, FontWeight = FontWeights.SemiBold,
            Foreground = theme.Brush("ink"), TextWrapping = TextWrapping.Wrap,
        };
        AutomationProperties.SetName(heading, title);
        AutomationProperties.SetHeadingLevel(heading, AutomationHeadingLevel.Level1);
        var text = new StackPanel { Spacing = Space.S4, VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(heading);
        if (!string.IsNullOrWhiteSpace(subtitle))
            text.Children.Add(new TextBlock
            {
                Text = subtitle, FontFamily = theme.UiFont, FontSize = 13, Foreground = theme.Brush("muted"), TextWrapping = TextWrapping.Wrap,
            });

        var grid = new Grid { ColumnSpacing = Space.S12, Margin = new Thickness(0, 0, 0, Space.S12) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(text);
        if (actions.Length > 0)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = Space.S8, VerticalAlignment = VerticalAlignment.Center };
            foreach (var action in actions) if (action is not null) row.Children.Add(action);
            Grid.SetColumn(row, 1);
            grid.Children.Add(row);
        }
        return grid;
    }
}
