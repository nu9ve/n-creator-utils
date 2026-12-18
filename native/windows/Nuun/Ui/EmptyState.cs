using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Theme;
using Nu9ve.WinUI;

namespace Nuun.Ui;

/// <summary>
/// What an empty list or page says (`Nu9veEmptyState`): a 28 pt icon and one muted line, centered in its space. The icon
/// is decoration; Narrator reads the line. In Terminal the line is monospaced and starts with «>».
/// </summary>
public static class EmptyState
{
    /// <param name="glyph">A Segoe Fluent Icons glyph (`"\uE8B7"`).</param>
    public static StackPanel Build(string glyph, string text)
    {
        var theme = ThemeService.Current;
        var terminal = theme.Roles.Skin == ThemeSkin.Terminal && !theme.HighContrast;
        var icon = new FontIcon
        {
            Glyph = glyph, FontSize = 28, Foreground = theme.Brush("muted"),
            FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"), HorizontalAlignment = HorizontalAlignment.Center,
        };
        AutomationProperties.SetAccessibilityView(icon, AccessibilityView.Raw);
        var line = new TextBlock
        {
            Text = terminal ? $"> {text}" : text, FontSize = 13, Foreground = theme.Brush("muted"), TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center, MaxWidth = 420,
            FontFamily = terminal ? new FontFamily("Cascadia Mono, Consolas") : theme.UiFont,
        };
        AutomationProperties.SetName(line, text);
        var column = new StackPanel
        {
            Spacing = Space.S8, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(Space.S16, Space.S32, Space.S16, Space.S32),
        };
        column.Children.Add(icon);
        column.Children.Add(line);
        return column;
    }
}
