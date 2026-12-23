using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;

namespace Nu9ve.WinUI.Controls;

/// <summary>
/// A sheet with the skin: a <see cref="ContentDialog"/> with the theme's surface, ink and line and the skin's sheet radius
/// (Cristal 14, Gótico 3, square elsewhere). Show it with <see cref="ShowSafelyAsync"/>.
/// </summary>
public partial class NuDialog : ContentDialog
{
    public NuDialog(XamlRoot root)
    {
        XamlRoot = root;
        var theme = ThemeService.Current;
        RequestedTheme = theme.ElementTheme;
        Background = theme.Brush("surface");
        Foreground = theme.Brush("ink");
        BorderBrush = theme.Brush("line");
        BorderThickness = new Thickness(theme.Roles.Skin.LineWidth());
        CornerRadius = new CornerRadius(theme.Roles.Skin switch { ThemeSkin.Glass => 14, ThemeSkin.Gothic => 3, _ => 0 });
        FontFamily = theme.UiFont;
        DefaultButton = ContentDialogButton.Primary;
        CloseButtonText = NuText.Cancel;
    }

    /// <summary>Shows it; WinUI allows one dialog at a time, so with another open it answers null and shows nothing.</summary>
    public async Task<ContentDialogResult?> ShowSafelyAsync()
    {
        try { return await ShowAsync(); }
        catch (Exception e) when (e is InvalidOperationException or System.Runtime.InteropServices.COMException) { return null; }
    }

    /// <summary>A question with one action. A destructive one is in the danger color and is never what Enter does.</summary>
    public static async Task<bool> ConfirmAsync(XamlRoot root, string title, string message, string action, bool destructive = false)
    {
        var text = UI.Text(message);
        text.MaxWidth = 460;
        var dialog = new NuDialog(root) { Title = title, Content = text, PrimaryButtonText = action };
        if (destructive)
        {
            dialog.DefaultButton = ContentDialogButton.Close;
            var style = new Style(typeof(Button));
            style.Setters.Add(new Setter(ForegroundProperty, ThemeService.Current.Brush("danger")));
            dialog.PrimaryButtonStyle = style;
        }
        return await dialog.ShowSafelyAsync() == ContentDialogResult.Primary;
    }
}
