using Microsoft.UI.Xaml;
using Nu9ve.Theme;
using Nu9ve.WinUI;

namespace Nuun.Ui;

/// <summary>
/// The spacing tokens of windows-app-v1 §2 (`Space4…Space32` in Nu9ve.WinUI's Nu9ve.xaml), read from the resources so
/// a page never writes a loose number. Each falls back to its own value before the resources load.
/// </summary>
public static class Space
{
    static double Token(string key, double fallback) =>
        Application.Current?.Resources.TryGetValue(key, out var value) == true && value is double d ? d : fallback;

    /// <summary>Hairline gaps (2) inside a dense row; not a token of the contract, so a plain value.</summary>
    public const double S2 = 2;
    public static double S4 => Token("Space4", 4);
    public static double S8 => Token("Space8", 8);
    public static double S12 => Token("Space12", 12);
    public static double S16 => Token("Space16", 16);
    public static double S24 => Token("Space24", 24);
    public static double S32 => Token("Space32", 32);

    public static Thickness All(double value) => new(value);
    public static Thickness Pad(double horizontal, double vertical) => new(horizontal, vertical, horizontal, vertical);

    /// <summary>The skin's radii (ThemeSkin, the same in Swift and Nu9ve.Core): control, panel and pill.</summary>
    public static CornerRadius Control => new(ThemeService.Current.Roles.Skin.ControlRadius());
    public static CornerRadius Panel => new(ThemeService.Current.Roles.Skin.PanelRadius());

    /// <summary>A pill of <paramref name="height"/>: a capsule in Cristal, the skin's pill radius elsewhere.</summary>
    public static CornerRadius Pill(double height)
    {
        var radius = ThemeService.Current.Roles.Skin.PillRadius();
        return new(Math.Min(radius, height / 2));
    }

    /// <summary>Banners: the control radius + 2 (0 stays square), as `Nu9veBanner`.</summary>
    public static CornerRadius Banner
    {
        get
        {
            var control = ThemeService.Current.Roles.Skin.ControlRadius();
            return new(control > 0 ? control + 2 : 0);
        }
    }
}
