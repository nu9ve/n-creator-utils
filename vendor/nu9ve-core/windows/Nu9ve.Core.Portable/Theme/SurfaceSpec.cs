namespace Nu9ve.Theme;

/// <summary>What a skinned surface is for. Views pick the kind; the skin decides how it looks (theme §1).</summary>
/// <remarks>
/// `Group` holds a row of pills (steps, filters). `Navigation` is the capsule of the title bar's navigation and
/// `NavigationItem`/`NavigationItemSelected` its items, the same in every app (nu9ve-theme-v1 §8 «Superficie de la
/// navegación», `navigationSurface()` and `navigationItem(selected:)` in NuMacShell): the active one on `accentSoft`.
/// </remarks>
public enum SurfaceKind
{
    Panel, Well, Control, ControlPressed, Primary, PrimaryPressed, Pill, PillSelected, Danger, Group, Card, CardSelected,
    Navigation, NavigationItem, NavigationItemSelected,
}

/// <summary>One ring of a surface's edge: top-left and bottom-right colors (equal unless it is a bevel).</summary>
public readonly record struct Edge(ThemeColor TopLeft, ThemeColor BottomRight, double Width, double Opacity = 1)
{
    public bool Uniform => TopLeft == BottomRight;
    public static Edge Line(ThemeColor color, double width, double opacity = 1) => new(color, color, width, opacity);
}

/// <summary>
/// The drawing of a surface for the current roles: fill, radius, edges from outside in, text color and
/// how far the content moves when pressed. Pure: the WinUI layer only turns it into Borders.
/// </summary>
public sealed record SurfaceSpec(ThemeColor Fill, double FillOpacity, double Radius, IReadOnlyList<Edge> Edges, ThemeColor Foreground, bool Strong, double PressOffset)
{
    /// <summary>
    /// Macintosh's hard shadow: a copy of the shape in <see cref="ShadowColor"/>, this many DIPs down and to the right,
    /// behind the surface (the navigation capsule and the banner, theme §8). 0: none.
    /// </summary>
    public double HardShadow { get; init; }

    public ThemeColor ShadowColor { get; init; }
}

/// <summary>What a banner says (nu9ve-theme-v1 §8 «Avisos»): an error, a warning, information or an action that went well.</summary>
public enum BannerRole { Danger, Warning, Info, Success }

public static class BannerRoles
{
    /// <summary>The role's color (its icon, and its line in some skins) and its soft background.</summary>
    public static (ThemeColor Tone, ThemeColor Soft) Colors(this BannerRole role, ThemeRoles r) => role switch
    {
        BannerRole.Danger => (r.Danger, r.DangerSoft),
        BannerRole.Warning => (r.Warning, r.WarningSoft),
        BannerRole.Info => (r.Info, r.InfoSoft),
        _ => (r.Success, r.SuccessSoft),
    };

    /// <summary>The names of the shared role brushes (`Nu.danger`, `Nu.dangerSoft`…).</summary>
    public static (string Tone, string Soft) RoleNames(this BannerRole role) => role switch
    {
        BannerRole.Danger => ("danger", "dangerSoft"),
        BannerRole.Warning => ("warning", "warningSoft"),
        BannerRole.Info => ("info", "infoSoft"),
        _ => ("success", "successSoft"),
    };

    /// <summary>What a screen reader says before the message, so the role never depends on color alone.</summary>
    public static string SpokenName(this BannerRole role, bool english = false) => role switch
    {
        BannerRole.Danger => "Error",
        BannerRole.Warning => english ? "Warning" : "Aviso",
        BannerRole.Info => english ? "Information" : "Información",
        _ => english ? "Done" : "Hecho",
    };
}

// nu9ve-theme-v1 §5 y §8 · origen: el estilo de botón y el cromo de skin de la primera app de Mac
// (bisel Win9x, borde de 1 bit, losa gótica, `[K]` terminal). Una sola decisión por skin, aquí, para que
// ninguna vista de Windows pregunte qué skin está activo (§1).
public static class SurfaceChrome
{
    // Windows 9x bevel: highlight (raised), light shadow (line), the inner face (surface) and a dark shadow. With the
    // original era these are white, 128 gray and #DFDFDF, as before; a tinted era takes them from the user's color (§4 «Época»).
    static readonly ThemeColor DarkShadow = new(10 / 255.0, 10 / 255.0, 10 / 255.0);

    static Edge[] Bevel(ThemeRoles r, bool raised) => raised
        ? [new(r.Raised, DarkShadow, 1), new(r.Surface, r.Line, 1)]
        : [new(r.Line, r.Raised, 1), new(DarkShadow, r.Surface, 1)];

    /// <summary>A pressed fill differs from the accent, so its text is chosen again on it (caught by SurfaceChromeTests).</summary>
    static SurfaceSpec Pressed(ThemeColor fill, double radius, Edge[] edges) => new(fill, 1, radius, edges, fill.OnColor, true, 0);

    /// <summary>
    /// The navigation's capsule and its items (theme §8 table): Cristal, `surface` at 95 % with 1 pt of `line` at half
    /// (Mica cannot tint a capsule, so this is the Mac app's fallback); Macintosh, `surface`, 1 pt of `ink` and a hard
    /// 2 pt shadow; Windows 9x, `canvas` with the raised bevel; Terminal, `surface` with 1 pt of `line`; Gótico,
    /// `surface`, `line` and an inner rule of `accent` at 35 % 2 pt in. The active item is semibold on `accentSoft`
    /// in the same radius; the others have no fill.
    /// </summary>
    static SurfaceSpec Navigation(ThemeRoles r, SurfaceKind kind)
    {
        var radius = r.Skin.PillRadius();
        if (kind == SurfaceKind.NavigationItemSelected) return new(r.AccentSoft, 1, radius, [], r.Ink, true, 0);
        if (kind == SurfaceKind.NavigationItem) return new(r.Surface, 0, radius, [], r.Ink, false, 0);
        return r.Skin switch
        {
            ThemeSkin.ClassicMac => new SurfaceSpec(r.Surface, 1, radius, [Edge.Line(r.Ink, 1)], r.Ink, false, 0) { HardShadow = 2, ShadowColor = r.Ink },
            ThemeSkin.Win9x => new(r.Canvas, 1, radius, Bevel(r, true), r.Ink, false, 0),
            ThemeSkin.Terminal => new(r.Surface, 1, radius, [Edge.Line(r.Line, 1, r.LineOpacity)], r.Ink, false, 0),
            ThemeSkin.Gothic => new(r.Surface, 1, radius,
                [Edge.Line(r.Line, 1, r.LineOpacity), Edge.Line(r.Surface, 1), Edge.Line(r.Accent, 1, 0.35)], r.Ink, false, 0),
            _ => new(r.Surface, 0.95, radius, [Edge.Line(r.Line, 1, 0.5)], r.Ink, false, 0),
        };
    }

    /// <summary>
    /// A banner of <paramref name="role"/> (theme §8 «Avisos», `Nu9veBanner`): Cristal, the soft background in the
    /// skin's radius with 1 pt of the role at 35 %; Macintosh, `surface` with 1 pt of `ink` and the hard 2 pt shadow;
    /// Windows 9x, the face with the raised bevel; Terminal, `canvas` with 1 pt of the role; Gótico, the soft
    /// background with `line` and an inner rule of the role 2 pt in. The text is always `ink`.
    /// </summary>
    public static SurfaceSpec Banner(ThemeRoles r, BannerRole role)
    {
        var (tone, soft) = role.Colors(r);
        var control = r.Skin.ControlRadius();
        var radius = control > 0 ? control + 2 : 0;
        return r.Skin switch
        {
            ThemeSkin.ClassicMac => new SurfaceSpec(r.Surface, 1, radius, [Edge.Line(r.Ink, 1)], r.Ink, false, 0) { HardShadow = 2, ShadowColor = r.Ink },
            ThemeSkin.Win9x => new(r.Canvas, 1, 0, Bevel(r, true), r.Ink, false, 0),
            ThemeSkin.Terminal => new(r.Canvas, 1, radius, [Edge.Line(tone, 1)], r.Ink, false, 0),
            ThemeSkin.Gothic => new(soft, 1, radius, [Edge.Line(r.Line, 1, r.LineOpacity), Edge.Line(soft, 1), Edge.Line(tone, 1, 0.35)], r.Ink, false, 0),
            _ => new(soft, 1, radius, [Edge.Line(tone, 1, 0.35)], r.Ink, false, 0),
        };
    }

    public static SurfaceSpec For(ThemeRoles r, SurfaceKind kind)
    {
        if (kind is SurfaceKind.Navigation or SurfaceKind.NavigationItem or SurfaceKind.NavigationItemSelected) return Navigation(r, kind);
        // A selectable card (a source, a skin): the panel's shape; selected = accentSoft with an accent ring, the same in every skin.
        if (kind is SurfaceKind.Card or SurfaceKind.CardSelected)
        {
            var panel = For(r, SurfaceKind.Panel);
            return kind == SurfaceKind.Card ? panel
                : panel with { Fill = r.AccentSoft, FillOpacity = 1, Edges = [Edge.Line(r.AccentText, 2)], Foreground = r.Ink, Strong = false };
        }
        var skin = r.Skin;
        var lineOpacity = r.LineOpacity;
        var radius = kind switch
        {
            SurfaceKind.Panel or SurfaceKind.Well => skin.PanelRadius(),
            SurfaceKind.Pill or SurfaceKind.PillSelected or SurfaceKind.Group => skin.PillRadius(),
            _ => skin.ControlRadius(),
        };
        switch (skin)
        {
            case ThemeSkin.ClassicMac:
                return kind switch
                {
                    SurfaceKind.Panel => new(r.Surface, 1, radius, [Edge.Line(r.Ink, 1)], r.Ink, false, 0),
                    SurfaceKind.Well => new(r.Raised, 1, radius, [Edge.Line(r.Ink, 1)], r.Ink, false, 0),
                    // Pressed inverts; the default button carries the period's heavy outer ring.
                    SurfaceKind.ControlPressed or SurfaceKind.PrimaryPressed => new(r.Ink, 1, radius, [Edge.Line(r.Ink, 1)], r.Surface, kind == SurfaceKind.PrimaryPressed, 0),
                    SurfaceKind.Primary => new(r.Surface, 1, radius, [Edge.Line(r.Ink, 2), Edge.Line(r.Surface, 2), Edge.Line(r.Ink, 1)], r.AccentText, true, 0),
                    SurfaceKind.PillSelected => new(r.Ink, 1, radius, [Edge.Line(r.Ink, 1)], r.Surface, true, 0),
                    SurfaceKind.Pill => new(r.Surface, 1, radius, [Edge.Line(r.Ink, 1)], r.Ink, false, 0),
                    SurfaceKind.Danger => new(r.Surface, 1, radius, [Edge.Line(r.Ink, 1)], r.Danger, false, 0),
                    _ => new(r.Surface, 1, radius, [Edge.Line(r.Ink, 1)], r.Ink, false, 0),
                };
            case ThemeSkin.Win9x:
                return kind switch
                {
                    SurfaceKind.Panel => new(r.Canvas, 1, 0, Bevel(r, true), r.Ink, false, 0),
                    SurfaceKind.Well => new(r.Raised, 1, 0, Bevel(r, false), r.Ink, false, 0),
                    SurfaceKind.ControlPressed or SurfaceKind.PrimaryPressed or SurfaceKind.PillSelected =>
                        new(kind == SurfaceKind.PillSelected ? r.Surface : r.Canvas, 1, 0,
                            kind == SurfaceKind.PrimaryPressed ? [Edge.Line(r.Ink, 1), .. Bevel(r, false)] : Bevel(r, false),
                            r.Ink, kind != SurfaceKind.ControlPressed, kind == SurfaceKind.PillSelected ? 0 : 1),
                    SurfaceKind.Primary => new(r.Canvas, 1, 0, [Edge.Line(r.Ink, 1), .. Bevel(r, true)], r.Ink, true, 0),
                    SurfaceKind.Danger => new(r.Canvas, 1, 0, Bevel(r, true), r.Danger, false, 0),
                    _ => new(r.Canvas, 1, 0, Bevel(r, true), r.Ink, false, 0),
                };
            case ThemeSkin.Terminal:
                return kind switch
                {
                    SurfaceKind.Panel => new(r.Surface, 1, 0, [Edge.Line(r.Line, 1)], r.Ink, false, 0),
                    SurfaceKind.Well => new(r.Canvas, 1, 0, [Edge.Line(r.Line, 1)], r.Ink, false, 0),
                    SurfaceKind.Primary or SurfaceKind.PillSelected => new(r.Accent, 1, 0, [Edge.Line(r.AccentText, 1)], r.OnAccent, true, 0),
                    SurfaceKind.PrimaryPressed or SurfaceKind.ControlPressed => new(r.AccentText, 1, 0, [Edge.Line(r.AccentText, 1)], r.Canvas, true, 0),
                    SurfaceKind.Danger => new(r.Surface, 1, 0, [Edge.Line(r.Danger, 1)], r.Danger, false, 0),
                    _ => new(r.Surface, 1, 0, [Edge.Line(r.Line, 1)], r.Ink, false, 0),
                };
            case ThemeSkin.Gothic:
                return kind switch
                {
                    // Double frame on brand panels: a line and the accent at half strength.
                    SurfaceKind.Panel => new(r.Surface, 1, radius, [Edge.Line(r.Line, 1, lineOpacity), Edge.Line(r.Surface, 2), Edge.Line(r.Accent, 1, 0.35)], r.Ink, false, 0),
                    SurfaceKind.Well => new(r.Canvas, 1, radius, [Edge.Line(r.Line, 1, lineOpacity)], r.Ink, false, 0),
                    SurfaceKind.Primary or SurfaceKind.PillSelected => new(r.Accent, 1, radius, [Edge.Line(r.Ink, 1, 0.35)], r.OnAccent, true, 0),
                    SurfaceKind.PrimaryPressed => Pressed(r.Accent.Mixed(r.Canvas, 0.2), radius, [Edge.Line(r.Ink, 1, 0.35)]),
                    SurfaceKind.ControlPressed => new(r.Raised, 1, radius, [Edge.Line(r.Line, 1, lineOpacity)], r.Ink, false, 0),
                    SurfaceKind.Danger => new(r.Surface, 1, radius, [Edge.Line(r.Line, 1, lineOpacity)], r.Danger, false, 0),
                    _ => new(r.Surface, 1, radius, [Edge.Line(r.Line, 1, lineOpacity)], r.Ink, false, 0),
                };
            default:
                // Cristal: calm surfaces, one filled primary per view, the selection in accentSoft.
                return kind switch
                {
                    SurfaceKind.Panel => new(r.Surface, 0.92, radius, [Edge.Line(r.Line, 1, 0.35)], r.Ink, false, 0),
                    SurfaceKind.Group => new(r.Surface, 0.6, radius, [Edge.Line(r.Line, 1, 0.3)], r.Ink, false, 0),
                    SurfaceKind.Well => new(r.Raised, 1, radius, [Edge.Line(r.Line, 1, 0.35)], r.Ink, false, 0),
                    SurfaceKind.Primary => new(r.Accent, 1, radius, [], r.OnAccent, true, 0),
                    SurfaceKind.PrimaryPressed => Pressed(r.Accent.Mixed(r.Ink, 0.15), radius, []),
                    SurfaceKind.ControlPressed => new(r.Raised.Mixed(r.Ink, 0.08), 1, radius, [Edge.Line(r.Line, 1, lineOpacity * 0.6)], r.Ink, false, 0),
                    SurfaceKind.PillSelected => new(r.AccentSoft, 1, radius, [], r.Ink, true, 0),
                    SurfaceKind.Pill => new(r.Surface, 0, radius, [], r.Ink, false, 0),
                    SurfaceKind.Danger => new(r.Surface, 1, radius, [Edge.Line(r.Line, 1, lineOpacity * 0.6)], r.Danger, false, 0),
                    _ => new(r.Surface, 1, radius, [Edge.Line(r.Line, 1, lineOpacity * 0.6)], r.Ink, false, 0),
                };
        }
    }
}
