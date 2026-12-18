using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Workspace;
using Nu9ve.WinUI.Controls;

namespace Nu9ve.WinUI.Workspace;

// nu9ve-workspace-v1 §7 · origen: swift/Sources/Nu9veWorkspaceUI/MosaicStyle.swift. The skin paints the panels' chrome.
// No view here asks which skin is on (theme §1): they read a MosaicStyle, which comes from the theme's shared role
// brushes and the skin's measures (MosaicChrome), or from the app when it already resolves its own colors.

/// <summary>The brushes and measures of the mosaic's chrome: dividers, panel frames, their headers and the focus.</summary>
public sealed class MosaicStyle
{
    /// <summary>Dividers, frames and the header's rule (<c>line</c>, with the skin's opacity).</summary>
    public required Brush Line { get; init; }
    /// <summary>A divider under the pointer or being dragged.</summary>
    public required Brush Hover { get; init; }
    /// <summary>The focused panel's frame and the hint of a drop.</summary>
    public required Brush Focus { get; init; }
    /// <summary>The hint of a drop, filled.</summary>
    public required Brush DropFill { get; init; }
    /// <summary>A panel's fill (<c>surface</c>).</summary>
    public required Brush Surface { get; init; }
    /// <summary>Its header's fill.</summary>
    public required Brush Header { get; init; }
    public required Brush Ink { get; init; }
    public required Brush Muted { get; init; }
    public double LineWidth { get; init; } = 1;
    public double FocusWidth { get; init; } = 1.5;
    /// <summary>The panel's corner (<c>ThemeSkin.PanelRadius</c>).</summary>
    public double Radius { get; init; }
    public FontFamily? Font { get; init; }

    /// <summary>
    /// From the theme now (theme §2): the shared <c>line</c>, <c>surface</c>, <c>ink</c> and <c>muted</c> brushes (they
    /// follow a change of color live), the accent as text for the focus and the hover, and the skin's panel radius. In
    /// Windows high contrast, the system's colors.
    /// </summary>
    public static MosaicStyle Current()
    {
        var theme = ThemeService.Current;
        var chrome = MosaicChrome.For(theme.Roles.Skin);
        Brush focus, hover, fill;
        if (theme.HighContrast)
        {
            focus = theme.Brush("accentText");
            hover = theme.Brush("accentText");
            fill = theme.Brush("accentSoft");
        }
        else
        {
            focus = ThemeService.NewBrush(theme.Roles.AccentText, chrome.FocusOpacity);
            hover = ThemeService.NewBrush(theme.Roles.AccentText, chrome.HoverOpacity);
            fill = ThemeService.NewBrush(theme.Roles.AccentText, chrome.FocusOpacity * 0.25);
        }
        return new MosaicStyle
        {
            Line = theme.Brush("line"), Hover = hover, Focus = focus, DropFill = fill, Surface = theme.Brush("surface"),
            Header = theme.Brush("surface"), Ink = theme.Brush("ink"), Muted = theme.Brush("muted"),
            LineWidth = chrome.LineWidth, FocusWidth = chrome.FocusWidth, Radius = chrome.Radius, Font = theme.UiFont,
        };
    }
}

/// <summary>The words the mosaic says itself, in Spanish; English with <see cref="NuText.English"/>.</summary>
public static class MosaicText
{
    static bool English => NuText.English;
    public static string Divider => English ? "Divider" : "Divisor";
    public static string DividerHelp => English ? "Drag to resize · double-click evens" : "Arrastra para cambiar el tamaño · doble clic iguala";
    public static string Maximize => English ? "Maximize the panel" : "Maximizar el panel";
    public static string Restore => English ? "Restore the mosaic" : "Restaurar el mosaico";
    public static string Close => English ? "Close the panel" : "Cerrar el panel";
    public static string NoPanels => English ? "No panels" : "Sin paneles";
    public static string ColumnWidth => English ? "Column width" : "Ancho de la columna";
    public static string ColumnHelp => English ? "Drag to change the width" : "Arrastra para cambiar el ancho";
    /// <summary>The fallback panel: what it says, never data it does not have.</summary>
    public static string UnknownKind(string kind) => English
        ? $"No view can draw this panel ({kind})"
        : $"Ninguna vista sabe dibujar este panel ({kind})";
}

/// <summary>
/// A grip that Narrator adjusts (§6: a divider by 5 % of its split per step, a side column by 20 DIPs): the RangeValue
/// pattern over callbacks, so the divider and the side column share it.
/// </summary>
internal sealed partial class AdjusterPeer(FrameworkElement owner, Func<double> value, double minimum, double maximum, double step,
    Action<double> set) : FrameworkElementAutomationPeer(owner), IRangeValueProvider
{
    protected override object GetPatternCore(PatternInterface patternInterface) =>
        patternInterface == PatternInterface.RangeValue ? this : base.GetPatternCore(patternInterface);

    protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Thumb;

    public bool IsReadOnly => false;
    public double LargeChange => step * 2;
    public double SmallChange => step;
    public double Maximum => maximum;
    public double Minimum => minimum;
    public double Value => value();

    public void SetValue(double next) => set(Math.Clamp(next, minimum, maximum));
}
