using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nuun.Core.Localization;

namespace Nuun.Ui;

public enum BannerTone { Info, Warning, Danger, Success }

/// <summary>
/// `Nu9veBanner` on Windows: the tone's soft fill, its icon in the tone's color, the message in ink (selectable), and a
/// close button when it can be dismissed. Radius: the skin's control radius + 2; a 1 px line of the tone at 35 %.
/// Narrator reads «Aviso: mensaje».
/// </summary>
public static class Banner
{
    public static Border Build(BannerTone tone, string text, Action? onDismiss = null)
    {
        var theme = ThemeService.Current;
        var (role, glyph, spoken) = tone switch
        {
            BannerTone.Danger => ("danger", "\uEA39", "Error"),
            BannerTone.Warning => ("warning", "\uE7BA", "Aviso"),
            BannerTone.Success => ("success", "\uE930", "Hecho"),
            _ => ("info", "\uE946", "Información"),
        };
        var icon = new FontIcon
        {
            Glyph = glyph, FontSize = 16, Foreground = theme.Brush(role), VerticalAlignment = VerticalAlignment.Top,
            FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"), Margin = new Thickness(0, 1, 0, 0),
        };
        AutomationProperties.SetAccessibilityView(icon, AccessibilityView.Raw);
        var message = new TextBlock
        {
            Text = text, FontSize = 13, Foreground = theme.Brush("ink"), FontFamily = theme.UiFont,
            TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, VerticalAlignment = VerticalAlignment.Center,
        };
        var grid = new Grid { ColumnSpacing = Space.S8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(icon);
        Grid.SetColumn(message, 1);
        grid.Children.Add(message);
        if (onDismiss is not null)
        {
            var close = new Button
            {
                Content = new FontIcon { Glyph = "\uE711", FontSize = 11, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets") },
                Padding = new Thickness(6), MinWidth = 0, MinHeight = 0, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                BorderThickness = new Thickness(0), VerticalAlignment = VerticalAlignment.Top, Foreground = theme.Brush("ink"),
            };
            AutomationProperties.SetName(close, Loc.T("Descartar"));
            ToolTipService.SetToolTip(close, Loc.T("Descartar"));
            close.Click += (_, _) => onDismiss();
            Grid.SetColumn(close, 2);
            grid.Children.Add(close);
        }

        var border = new Border
        {
            Child = grid, Padding = new Thickness(10), Background = theme.Brush(role + "Soft"),
            BorderThickness = new Thickness(1), CornerRadius = Space.Banner,
        };
        // High contrast: the system's text color (the shared role brush), never the skin's.
        void Paint() => border.BorderBrush = ThemeService.Current.HighContrast
            ? ThemeService.Current.Brush(role)
            : ThemeService.NewBrush(ThemeService.Current.Roles.ByName()[role], 0.35);
        Paint();
        // The soft fill is a shared brush; the 35 % line is not, so it follows a change of color here.
        void OnTheme(bool _) { Paint(); border.CornerRadius = Space.Banner; }
        border.Loaded += (_, _) => ThemeService.Current.Changed += OnTheme;
        border.Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
        AutomationProperties.SetName(border, $"{Loc.T(spoken)}: {text}");
        AutomationProperties.SetLiveSetting(border, tone is BannerTone.Danger or BannerTone.Warning ? AutomationLiveSetting.Assertive : AutomationLiveSetting.Polite);
        return border;
    }
}
