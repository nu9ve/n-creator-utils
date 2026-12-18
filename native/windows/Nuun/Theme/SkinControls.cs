using System.Globalization;
using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Markup;
using Nu9ve.Theme;
using Nu9ve.WinUI;

namespace Nuun.Theming;

/// <summary>
/// The system's controls dressed by the skin, as the Mac's are (NuunTheme, `palette.control`): TextBox, ComboBox,
/// NumberBox, AutoSuggestBox, CheckBox, ToggleSwitch, ToolTip, MenuFlyout and ContentDialog take the skin's radii
/// (ThemeSkin: Cristal 7/10/cápsula, Macintosh 6/0/4, Windows 9x 0, Terminal 0, Gótico 1/2/1), its role colors, its
/// line and its family. One dictionary, merged last into Application.Resources, so it wins over the Fluent one.
/// </summary>
/// <remarks>
/// <para>Two layers. The colors are WinUI's own keys (`TextControlBorderBrush`, `ComboBoxItemPillFillBrush`…) pointing at
/// the shared role brushes (`Nu.ink`, `Nu.line`…): ThemeService repaints those brushes in place, so a change of color
/// reaches every control on screen without anything else. The shape (radius, line width, family) is a set of implicit
/// styles built for the skin and swapped whole when the skin changes; the windows rebuild their pages on a new skin
/// (MainWindow.ApplyTheme, SettingsWindow.OnTheme), so what is on screen takes the new shape at once.</para>
/// <para>The implicit styles are parsed from XAML (XamlReader) so the parser keys them by type, and they are based on the
/// Fluent ones (`DefaultTextBoxStyle`…), so the templates stay the system's. `ControlCornerRadius` and
/// `OverlayCornerRadius` are overridden as well, for the parts the templates draw with them (a ComboBox's list, a
/// NumberBox's spin popup). In Windows high contrast the role brushes are the system colors (ThemeService), and the
/// shape keeps the skin.</para>
/// <para>What a style cannot reach stays the system's: the track of a ToggleSwitch is a capsule drawn by its template,
/// and a ContentDialog made in code only takes an implicit style once it is in a popup (SkinDialog sets its own).</para>
/// </remarks>
public static class SkinControls
{
    static readonly ResourceDictionary colors = new();
    static ResourceDictionary? shapes;
    static readonly ResourceDictionary host = new();
    static bool installed;
    static string drawn = "";

    // WinUI keys → role. Keys a control's template does not read are harmless.
    static readonly (string Key, string Role)[] Brushes =
    [
        // TextBox, and the TextBox inside NumberBox and AutoSuggestBox.
        ("TextControlForeground", "ink"), ("TextControlForegroundPointerOver", "ink"), ("TextControlForegroundFocused", "ink"),
        ("TextControlForegroundDisabled", "muted"), ("TextControlBackground", "raised"), ("TextControlBackgroundPointerOver", "raised"),
        ("TextControlBackgroundDisabled", "surface"), ("TextControlBorderBrush", "line"), ("TextControlBorderBrushPointerOver", "line"),
        ("TextControlBorderBrushDisabled", "line"), ("TextControlPlaceholderForeground", "muted"),
        ("TextControlPlaceholderForegroundPointerOver", "muted"), ("TextControlPlaceholderForegroundFocused", "muted"),
        ("TextControlPlaceholderForegroundDisabled", "muted"), ("TextControlHeaderForeground", "ink"), ("TextControlHeaderForegroundDisabled", "muted"),
        ("TextControlButtonForeground", "muted"), ("TextControlButtonForegroundPointerOver", "ink"), ("TextControlButtonForegroundPressed", "onAccent"),
        ("TextControlButtonBackgroundPressed", "accent"), ("TextControlSelectionHighlightColor", "accent"),
        ("AutoSuggestBoxSuggestionsListBackground", "surface"), ("AutoSuggestBoxSuggestionsListBorderBrush", "line"),
        // ComboBox and its list.
        ("ComboBoxForeground", "ink"), ("ComboBoxForegroundDisabled", "muted"), ("ComboBoxForegroundFocused", "ink"),
        ("ComboBoxForegroundFocusedPressed", "ink"), ("ComboBoxPlaceHolderForeground", "muted"), ("ComboBoxBackground", "raised"),
        ("ComboBoxBackgroundPointerOver", "raised"), ("ComboBoxBackgroundPressed", "surface"), ("ComboBoxBackgroundDisabled", "surface"),
        ("ComboBoxBackgroundFocused", "raised"), ("ComboBoxBackgroundUnfocused", "raised"), ("ComboBoxBorderBrush", "line"),
        ("ComboBoxBorderBrushPointerOver", "line"), ("ComboBoxBorderBrushPressed", "line"), ("ComboBoxBorderBrushDisabled", "line"),
        ("ComboBoxBorderBrushFocused", "accentText"), ("ComboBoxDropDownGlyphForeground", "muted"), ("ComboBoxDropDownGlyphForegroundDisabled", "muted"),
        ("ComboBoxDropDownBackground", "surface"), ("ComboBoxDropDownBorderBrush", "line"), ("ComboBoxDropDownForeground", "ink"),
        ("ComboBoxHeaderForeground", "ink"), ("ComboBoxHeaderForegroundDisabled", "muted"), ("ComboBoxItemForeground", "ink"),
        ("ComboBoxItemForegroundPointerOver", "ink"), ("ComboBoxItemForegroundPressed", "ink"), ("ComboBoxItemForegroundSelected", "ink"),
        ("ComboBoxItemForegroundSelectedPointerOver", "ink"), ("ComboBoxItemForegroundSelectedPressed", "ink"), ("ComboBoxItemForegroundDisabled", "muted"),
        ("ComboBoxItemBackgroundPointerOver", "accentSoft"), ("ComboBoxItemBackgroundPressed", "accentSoft"), ("ComboBoxItemBackgroundSelected", "accentSoft"),
        ("ComboBoxItemBackgroundSelectedPointerOver", "accentSoft"), ("ComboBoxItemBackgroundSelectedPressed", "accentSoft"),
        ("ComboBoxItemPillFillBrush", "accent"),
        // CheckBox.
        ("CheckBoxForegroundUnchecked", "ink"), ("CheckBoxForegroundChecked", "ink"), ("CheckBoxForegroundIndeterminate", "ink"),
        ("CheckBoxForegroundUncheckedPointerOver", "ink"), ("CheckBoxForegroundCheckedPointerOver", "ink"), ("CheckBoxForegroundUncheckedDisabled", "muted"),
        ("CheckBoxForegroundCheckedDisabled", "muted"), ("CheckBoxCheckBackgroundFillUnchecked", "raised"), ("CheckBoxCheckBackgroundFillUncheckedPointerOver", "raised"),
        ("CheckBoxCheckBackgroundStrokeUnchecked", "line"), ("CheckBoxCheckBackgroundStrokeUncheckedPointerOver", "line"),
        ("CheckBoxCheckBackgroundFillChecked", "accent"), ("CheckBoxCheckBackgroundFillCheckedPointerOver", "accent"), ("CheckBoxCheckBackgroundFillCheckedPressed", "accent"),
        ("CheckBoxCheckBackgroundStrokeChecked", "accent"), ("CheckBoxCheckBackgroundStrokeCheckedPointerOver", "accent"),
        ("CheckBoxCheckBackgroundFillIndeterminate", "accent"), ("CheckBoxCheckBackgroundFillIndeterminatePointerOver", "accent"),
        ("CheckBoxCheckGlyphForegroundChecked", "onAccent"), ("CheckBoxCheckGlyphForegroundCheckedPointerOver", "onAccent"),
        ("CheckBoxCheckGlyphForegroundCheckedPressed", "onAccent"), ("CheckBoxCheckGlyphForegroundIndeterminate", "onAccent"),
        // ToggleSwitch (the on fill comes from ThemeService).
        ("ToggleSwitchContentForeground", "ink"), ("ToggleSwitchContentForegroundDisabled", "muted"), ("ToggleSwitchHeaderForeground", "ink"),
        ("ToggleSwitchHeaderForegroundDisabled", "muted"), ("ToggleSwitchStrokeOff", "muted"), ("ToggleSwitchStrokeOffPointerOver", "ink"),
        ("ToggleSwitchStrokeOn", "accent"), ("ToggleSwitchFillOff", "raised"), ("ToggleSwitchFillOffPointerOver", "raised"),
        ("ToggleSwitchFillOnPressed", "accent"), ("ToggleSwitchKnobFillOff", "muted"), ("ToggleSwitchKnobFillOffPointerOver", "ink"),
        ("ToggleSwitchKnobFillOn", "onAccent"), ("ToggleSwitchKnobFillOnPointerOver", "onAccent"), ("ToggleSwitchKnobFillOnPressed", "onAccent"),
        // ToolTip.
        ("ToolTipForeground", "ink"), ("ToolTipBackground", "raised"), ("ToolTipBorderBrush", "line"),
        // MenuFlyout and its items.
        ("MenuFlyoutPresenterBackground", "surface"), ("MenuFlyoutPresenterBorderBrush", "line"), ("MenuFlyoutSeparatorBackground", "line"),
        ("MenuFlyoutItemForeground", "ink"), ("MenuFlyoutItemForegroundPointerOver", "ink"), ("MenuFlyoutItemForegroundPressed", "ink"),
        ("MenuFlyoutItemForegroundDisabled", "muted"), ("MenuFlyoutItemBackgroundPointerOver", "accentSoft"), ("MenuFlyoutItemBackgroundPressed", "accentSoft"),
        ("MenuFlyoutItemKeyboardAcceleratorTextForeground", "muted"), ("MenuFlyoutItemKeyboardAcceleratorTextForegroundPointerOver", "muted"),
        ("MenuFlyoutSubItemForeground", "ink"), ("MenuFlyoutSubItemForegroundPointerOver", "ink"), ("MenuFlyoutSubItemForegroundSubMenuOpened", "ink"),
        ("MenuFlyoutSubItemBackgroundPointerOver", "accentSoft"), ("MenuFlyoutSubItemBackgroundSubMenuOpened", "accentSoft"),
        ("MenuFlyoutSubItemChevron", "muted"), ("ToggleMenuFlyoutItemForeground", "ink"), ("ToggleMenuFlyoutItemForegroundPointerOver", "ink"),
        ("ToggleMenuFlyoutItemBackgroundPointerOver", "accentSoft"), ("ToggleMenuFlyoutItemCheckGlyphForeground", "accentText"),
        // ContentDialog (its background comes from ThemeService).
        ("ContentDialogForeground", "ink"), ("ContentDialogBorderBrush", "line"), ("ContentDialogTopOverlay", "surface"),
        ("ContentDialogSeparatorBorderBrush", "line"),
    ];

    // The Fluent style each implicit one is based on; a key that is missing leaves the style unbased (the control's
    // default style still applies under it).
    static readonly (string Target, string BasedOn)[] Targets =
    [
        ("TextBox", "DefaultTextBoxStyle"), ("ComboBox", "DefaultComboBoxStyle"), ("ComboBoxItem", "DefaultComboBoxItemStyle"),
        ("NumberBox", "DefaultNumberBoxStyle"), ("AutoSuggestBox", "DefaultAutoSuggestBoxStyle"), ("CheckBox", "DefaultCheckBoxStyle"),
        ("ToggleSwitch", "DefaultToggleSwitchStyle"), ("ToolTip", "DefaultToolTipStyle"), ("MenuFlyoutPresenter", "DefaultMenuFlyoutPresenterStyle"),
        ("MenuFlyoutItem", "DefaultMenuFlyoutItemStyle"), ("ToggleMenuFlyoutItem", "DefaultToggleMenuFlyoutItemStyle"),
        ("MenuFlyoutSubItem", "DefaultMenuFlyoutSubItemStyle"), ("ContentDialog", "DefaultContentDialogStyle"),
    ];

    /// <summary>
    /// Merges the dictionary into Application.Resources (once) and draws the current skin. After ThemeService.Install,
    /// before the first page is built. Safe to call again.
    /// </summary>
    public static void Install()
    {
        if (!installed)
        {
            installed = true;
            var theme = ThemeService.Current;
            foreach (var (key, role) in Brushes) colors[key] = theme.Brush(role);
            host.MergedDictionaries.Add(colors);
            Application.Current.Resources.MergedDictionaries.Add(host);
            // Installed before the windows exist (Notifier.Install, the first call after ThemeService.Install), so this
            // handler runs before theirs: when they rebuild for a new skin, the new shapes are already here.
            theme.Changed += skinChanged => { if (skinChanged) Draw(); };
        }
        Draw();
    }

    /// <summary>Small selections (the box of a CheckBox, a menu item's highlight): the control radius, at most 4.</summary>
    public static double SmallRadius(ThemeSkin skin) => Math.Min(4, skin.ControlRadius());

    /// <summary>Menus, tooltips and lists that float: the panel radius (Cristal 10, Gótico 2, the rest square).</summary>
    public static double OverlayRadius(ThemeSkin skin) => skin.PanelRadius();

    /// <summary>Dialogs: the sheet radius (Mac `ThemeSkin` «Hoja»: Cristal 14, Gótico 3, square elsewhere).</summary>
    public static double SheetRadius(ThemeSkin skin) => skin switch { ThemeSkin.Glass => 14, ThemeSkin.Gothic => 3, _ => 0 };

    static void Draw()
    {
        var theme = ThemeService.Current;
        var skin = theme.Roles.Skin;
        var key = skin.Id() + "|" + skin.UiFamily();
        if (key == drawn && shapes is not null) return;
        drawn = key;

        var control = skin.ControlRadius();
        var line = skin.LineWidth();
        colors["ControlCornerRadius"] = new CornerRadius(SmallRadius(skin));
        colors["OverlayCornerRadius"] = new CornerRadius(OverlayRadius(skin));
        // Shared numbers for views that draw their own (the pair of Ui/Space): Nu.radius.control, .panel, .pill.
        colors["Nu.radius.control"] = new CornerRadius(control);
        colors["Nu.radius.panel"] = new CornerRadius(skin.PanelRadius());
        colors["Nu.radius.pill"] = new CornerRadius(skin.PillRadius());

        ResourceDictionary next;
        try { next = (ResourceDictionary)XamlReader.Load(Xaml(skin, control, line)); }
        catch (Exception error) when (error is not OutOfMemoryException)
        {
            // A parse that fails leaves the system's shapes and the role colors; it never stops the window.
            Storage.Write("last-skin-styles-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
            return;
        }
        // Each style is based on the Fluent one of its type, found by the style's own target: no guess about how the
        // parser keys an implicit style.
        foreach (var value in next.Values)
        {
            if (value is not Style style || style.BasedOn is not null || style.TargetType is not { } type) continue;
            var basedOn = Targets.FirstOrDefault(t => t.Target == type.Name).BasedOn;
            if (basedOn is { Length: > 0 } && Application.Current.Resources.TryGetValue(basedOn, out var found)
                && found is Style fluent && fluent.TargetType == type)
                style.BasedOn = fluent;
        }
        if (shapes is not null) host.MergedDictionaries.Remove(shapes);
        shapes = next;
        host.MergedDictionaries.Add(shapes);
    }

    /// <summary>The implicit styles of one skin, as XAML so the parser keys them by type.</summary>
    static string Xaml(ThemeSkin skin, double control, double line)
    {
        static string N(double value) => value.ToString("0.##", CultureInfo.InvariantCulture);
        var family = System.Security.SecurityElement.Escape(skin.UiFamily()) ?? "";
        var small = N(SmallRadius(skin));
        var overlay = N(OverlayRadius(skin));
        var sheet = N(SheetRadius(skin));
        var radius = N(control);
        var width = N(line);
        // Win9x draws its fields sunken: a heavier line on the left and top, as the bevel of the period.
        var field = skin == ThemeSkin.Win9x ? $"{width},{width},1,1" : width;
        var text = new StringBuilder();
        text.Append("<ResourceDictionary xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" ")
            .Append("xmlns:x=\"http://schemas.microsoft.com/winfx/2006/xaml\">");
        void Add(string target, params (string Property, string Value)[] setters)
        {
            text.Append("<Style TargetType=\"").Append(target).Append("\">");
            foreach (var (property, value) in setters)
                text.Append("<Setter Property=\"").Append(property).Append("\" Value=\"").Append(value).Append("\" />");
            text.Append("</Style>");
        }
        Add("TextBox", ("CornerRadius", radius), ("BorderThickness", field), ("FontFamily", family));
        Add("NumberBox", ("CornerRadius", radius), ("FontFamily", family));
        Add("AutoSuggestBox", ("CornerRadius", radius), ("FontFamily", family));
        Add("ComboBox", ("CornerRadius", radius), ("BorderThickness", field), ("FontFamily", family));
        Add("ComboBoxItem", ("CornerRadius", small), ("FontFamily", family));
        Add("CheckBox", ("CornerRadius", small), ("FontFamily", family));
        Add("ToggleSwitch", ("FontFamily", family));
        Add("ToolTip", ("CornerRadius", overlay), ("BorderThickness", width), ("FontFamily", family));
        Add("MenuFlyoutPresenter", ("CornerRadius", overlay), ("BorderThickness", width));
        Add("MenuFlyoutItem", ("CornerRadius", small), ("FontFamily", family));
        Add("ToggleMenuFlyoutItem", ("CornerRadius", small), ("FontFamily", family));
        Add("MenuFlyoutSubItem", ("CornerRadius", small), ("FontFamily", family));
        Add("ContentDialog", ("CornerRadius", sheet), ("BorderThickness", width), ("FontFamily", family));
        text.Append("</ResourceDictionary>");
        return text.ToString();
    }
}
