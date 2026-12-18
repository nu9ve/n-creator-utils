using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nuun.Core.Localization;

namespace Nuun.Ui;

/// <summary>
/// A sheet with the skin (`skinSheet` on Mac). Windows draws a <see cref="ContentDialog"/> as a layer inside the window
/// over a dimmed backdrop, which is what the square skins ask for; here it takes the theme's surface, ink, line and the
/// skin's sheet radius (Cristal 14, Gótico 3, square elsewhere). Use it like a ContentDialog
/// (<c>new SkinDialog(root) { Title = …, Content = …, PrimaryButtonText = … }</c>) and show it with
/// <see cref="ShowSafelyAsync"/>, which answers None instead of throwing when another dialog is open.
/// </summary>
public partial class SkinDialog : ContentDialog
{
    public SkinDialog(XamlRoot root)
    {
        XamlRoot = root;
        var theme = ThemeService.Current;
        RequestedTheme = theme.ElementTheme;
        Background = theme.Brush("surface");
        Foreground = theme.Brush("ink");
        BorderBrush = theme.Brush("line");
        BorderThickness = new Thickness(theme.Roles.Skin.LineWidth());
        CornerRadius = new CornerRadius(SheetRadius(theme.Roles.Skin));
        FontFamily = theme.UiFont;
        DefaultButton = ContentDialogButton.Primary;
        CloseButtonText = Loc.T("Cancelar");
    }

    /// <summary>Sheet radius by skin (Mac `ThemeSkin` «Hoja»).</summary>
    public static double SheetRadius(ThemeSkin skin) => skin switch { ThemeSkin.Glass => 14, ThemeSkin.Gothic => 3, _ => 0 };

    /// <summary>Shows the dialog; a second dialog while one is open answers None (WinUI allows only one).</summary>
    public async Task<ContentDialogResult> ShowSafelyAsync()
    {
        try { return await ShowAsync(); }
        catch (InvalidOperationException) { return ContentDialogResult.None; }
        catch (System.Runtime.InteropServices.COMException) { return ContentDialogResult.None; }
    }

    /// <summary>A message with one action. <paramref name="destructive"/> writes the action in the danger color.</summary>
    public static async Task<bool> ConfirmAsync(XamlRoot root, string title, string message, string action, bool destructive = false)
    {
        var text = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap, Foreground = ThemeService.Current.Brush("ink"), MaxWidth = 460 };
        var dialog = new SkinDialog(root) { Title = title, Content = text, PrimaryButtonText = action };
        if (destructive)
        {
            // Destructive actions are never the default: Enter does not confirm them.
            dialog.DefaultButton = ContentDialogButton.Close;
            var style = new Style(typeof(Button));
            style.Setters.Add(new Setter(Control.ForegroundProperty, ThemeService.Current.Brush("danger")));
            dialog.PrimaryButtonStyle = style;
        }
        return await dialog.ShowSafelyAsync() == ContentDialogResult.Primary;
    }

    /// <summary>A message with only «Cerrar».</summary>
    public static async Task InformAsync(XamlRoot root, string title, string message)
    {
        var text = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap, Foreground = ThemeService.Current.Brush("ink"), MaxWidth = 460, IsTextSelectionEnabled = true };
        var dialog = new SkinDialog(root) { Title = title, Content = text, CloseButtonText = Loc.T("Cerrar"), DefaultButton = ContentDialogButton.Close };
        await dialog.ShowSafelyAsync();
    }
}
