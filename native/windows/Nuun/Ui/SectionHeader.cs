using System.Globalization;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Theme;
using Nu9ve.WinUI;

namespace Nuun.Ui;

/// <summary>
/// A section's heading with its count, drawn by the skin like `Nu9veSectionHeader` (nu9ve/core Nu9vePeriod): «[3]» in
/// Terminal, a boxed number in Macintosh and Windows 9x, a framed one in Gótico and a soft capsule in Cristal. Narrator
/// reads «Título, 3» as one heading.
/// </summary>
public static class SectionHeader
{
    public static StackPanel Build(string title, int? count = null)
    {
        var theme = ThemeService.Current;
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Margin = new Thickness(0, Space.S12, 0, Space.S4) };
        var heading = new TextBlock
        {
            Text = title, FontFamily = theme.DisplayFont, FontSize = 15, FontWeight = FontWeights.SemiBold,
            Foreground = theme.Brush("ink"), VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis,
        };
        row.Children.Add(heading);
        if (count is { } n) row.Children.Add(Badge(n));
        AutomationProperties.SetName(row, count is { } spoken ? $"{title}, {spoken.ToString(CultureInfo.InvariantCulture)}" : title);
        AutomationProperties.SetHeadingLevel(row, AutomationHeadingLevel.Level2);
        AutomationProperties.SetAccessibilityView(heading, AccessibilityView.Raw);
        return row;
    }

    static UIElement Badge(int n)
    {
        var theme = ThemeService.Current;
        var skin = theme.HighContrast ? ThemeSkin.Glass : theme.Roles.Skin;
        var number = n.ToString(CultureInfo.InvariantCulture);
        var text = new TextBlock
        {
            Text = skin == ThemeSkin.Terminal ? $"[{number}]" : number, FontSize = 11, Foreground = theme.Brush("muted"),
            FontFamily = skin == ThemeSkin.Terminal ? new FontFamily("Cascadia Mono, Consolas") : theme.UiFont,
            VerticalAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetAccessibilityView(text, AccessibilityView.Raw);
        if (skin == ThemeSkin.Terminal) return text;
        var badge = new Border { Child = text, VerticalAlignment = VerticalAlignment.Center };
        switch (skin)
        {
            case ThemeSkin.ClassicMac or ThemeSkin.Win9x:
                badge.Padding = new Thickness(5, 1, 5, 1);
                badge.BorderBrush = theme.Brush("line");
                badge.BorderThickness = new Thickness(1);
                break;
            case ThemeSkin.Gothic:
                badge.Padding = new Thickness(6, 1, 6, 1);
                badge.Background = theme.Brush("raised");
                badge.BorderBrush = theme.Brush("line");
                badge.BorderThickness = new Thickness(1);
                badge.CornerRadius = Space.Control;
                break;
            default:
                badge.Padding = new Thickness(6, 1, 6, 1);
                badge.Background = theme.Brush("raised");
                badge.CornerRadius = new CornerRadius(9);
                break;
        }
        AutomationProperties.SetAccessibilityView(badge, AccessibilityView.Raw);
        return badge;
    }
}
