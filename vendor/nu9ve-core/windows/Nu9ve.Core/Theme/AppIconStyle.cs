namespace Nu9ve.Theme;

// nu9ve-icon-v1 §5 · par de Nu9veTheme AppIconStyle.swift (nu9ve/core).
/// <summary>
/// Which of its two icons the app shows. <see cref="Bender"/> is the default and the icon of the executable;
/// <see cref="Original"/> is the app's throwback. Saved as `icon` in the theme record; a missing or unknown value is Bender.
/// </summary>
public enum AppIconStyle { Bender, Original }

public static class AppIconStyleInfo
{
    public static string Id(this AppIconStyle style) => style == AppIconStyle.Original ? "original" : "bender";

    /// <summary>The option's name in Apariencia.</summary>
    public static string Title(this AppIconStyle style) => style == AppIconStyle.Original ? "Original" : "Bender";

    public static AppIconStyle? FromId(string? id) => id switch
    {
        "bender" => AppIconStyle.Bender,
        "original" => AppIconStyle.Original,
        _ => null,
    };

    /// <summary>
    /// The `.ico` an app with this choice sets on its window (nu9ve-icon-v1 §6): `app.ico` of
    /// `brand/icons/&lt;app&gt;/&lt;variant&gt;`, copied by the app under <paramref name="iconsFolder"/>/&lt;variant&gt;/.
    /// </summary>
    public static string IcoPath(this AppIconStyle style, string iconsFolder) =>
        Path.Combine(iconsFolder, style.Id(), "app.ico");
}
