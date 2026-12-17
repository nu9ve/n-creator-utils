namespace Nu9ve.Theme;

// nu9ve-theme-v1 §2 y §3 · par de Nu9veTheme ThemeRoles.swift y ThemeSurfaces.swift (nu9ve/core).
// Port literal de la receta de superficies por skin y de los mínimos de texto; los vectores de
// data/theme-vectors-v1.json lo comprueban. La forma de la ventana en Windows vive en ThemeSkinInfo
// (windows-app-v1 §3): la ventana sigue siendo del sistema, con sus botones a la derecha.
/// <summary>
/// Common roles from one seed and a skin. Surfaces keep the blend recipe; text roles are nudged only
/// when they would fall below the contract's minimums, so a seed that already reads well looks exactly
/// as before. The seed is the app's: its default and presets are part of its identity (§7), so this
/// library has no default color of its own.
/// </summary>
public sealed record ThemeRoles
{

    public bool Dark { get; }
    public ThemeSkin Skin { get; }
    public ThemeColor Seed { get; }
    public ThemeColor Canvas { get; }
    public ThemeColor Surface { get; }
    public ThemeColor Raised { get; }
    /// <summary>Opaque line color; the UI draws it at the skin's line opacity.</summary>
    public ThemeColor Line { get; }
    public ThemeColor Ink { get; }
    public ThemeColor Muted { get; }
    /// <summary>The seed as a filled shape: selection pills, badges, the primary button.</summary>
    public ThemeColor Accent { get; }
    public ThemeColor OnAccent { get; }
    /// <summary>The accent as text, icon or stroke on any surface.</summary>
    public ThemeColor AccentText { get; }
    /// <summary>Background of a selected row or tab; ink stays at 7:1 on it.</summary>
    public ThemeColor AccentSoft { get; }
    public ThemeColor Danger { get; }
    public ThemeColor Warning { get; }
    public ThemeColor Success { get; }
    public ThemeColor Info { get; }
    /// <summary>Background of a warning banner; ink stays at 7:1 and warning at 4.5:1 on it.</summary>
    public ThemeColor WarningSoft { get; }
    /// <summary>Background of an error banner; ink stays at 7:1 and danger at 4.5:1 on it.</summary>
    public ThemeColor DangerSoft { get; }
    /// <summary>Background of an information banner; ink stays at 7:1 and info at 4.5:1 on it.</summary>
    public ThemeColor InfoSoft { get; }
    /// <summary>Background of a banner for an action that went well; ink stays at 7:1 and success at 4.5:1 on it.</summary>
    public ThemeColor SuccessSoft { get; }
    /// <summary>Mica or a solid canvas (windows-app-v1 §3): the skin's, unless the app's own surfaces say otherwise.</summary>
    public WindowBackdrop Backdrop { get; }

    /// <summary><paramref name="era"/> only changes Macintosh and Windows 9x (nu9ve-theme-v1 §4 «Época»).</summary>
    public static ThemeRoles From(ThemeSkin skin, bool dark, ThemeColor seed, ThemeEra era = ThemeEra.Original)
    {
        var hsv = seed.Hsv;
        return new ThemeRoles(skin, dark, hsv.Hue, hsv.Saturation, hsv.Value, era);
    }

    /// <summary><paramref name="requestedDark"/> is the user's mode; a skin with a period look of its own overrides it, unless its era is tinted.</summary>
    public ThemeRoles(ThemeSkin skin, bool requestedDark, double hue, double saturation, double brightness, ThemeEra era = ThemeEra.Original)
        : this(skin, skin.ForcedDark(era) ?? requestedDark, ThemeColor.FromHsv(hue, saturation, brightness), era)
    {
    }

    ThemeRoles(ThemeSkin skin, bool dark, ThemeColor seed, ThemeEra era) : this(skin, dark, seed, ThemeSurfaces.For(skin, dark, seed, era))
    {
    }

    /// <summary>
    /// Roles on surfaces the app gives: an original or contrast outside the catalog (a paper tone, a sea).
    /// <paramref name="metrics"/> is the catalog skin whose radii, lines and fonts it borrows; <paramref name="dark"/>
    /// is taken as is. Text and state roles follow the same contrast rules as every skin.
    /// </summary>
    public ThemeRoles(ThemeSkin metrics, bool dark, ThemeColor seed, ThemeSurfaces surfaces)
    {
        Skin = metrics;
        Dark = dark;
        Seed = seed;
        Backdrop = surfaces.Backdrop ?? metrics.Backdrop();
        Canvas = surfaces.Canvas;
        Surface = surfaces.Surface;
        Raised = surfaces.Raised;
        Line = surfaces.Line;
        var preferredInk = surfaces.PreferredInk;
        ThemeColor[] backgrounds = [Canvas, Surface, Raised];
        var ink = preferredInk.Readable(backgrounds, 7);
        Ink = ink;
        Muted = Surface.Mixed(ink, 0.68).Readable(backgrounds, 4.5);
        Accent = seed;
        OnAccent = seed.OnColor;
        // A pale seed needs a darker variant to read as text or a checkbox in light mode.
        AccentText = (dark ? seed : seed.Mixed(ThemeColor.Black, 0.48)).Readable(backgrounds, 4.5);
        var soft = Canvas.Mixed(seed, 0.32);
        // Swift: stride(from: 0.28, through: 0, by: -0.04) where ink.contrast(with: soft) < 7.
        for (var step = 0; step <= 7; step++)
        {
            var amount = Math.Max(0, 0.28 - step * 0.04);
            if (ink.Contrast(soft) < 7) soft = Canvas.Mixed(seed, amount);
        }
        AccentSoft = soft;
        // Hues of the system's red, orange, green and blue; the mix with ink keeps each one in the skin.
        ThemeColor State(string hex, params ThemeColor[] extra) =>
            ThemeColor.Hex(hex).Mixed(ink, 0.12).Readable([.. backgrounds, .. extra], 4.5);
        // The banner is tinted first, then the warning text is made to read on it too.
        var orange = ThemeColor.Hex("#E8870E");
        var banner = Surface.Mixed(orange, 0.14);
        foreach (var amount in new[] { 0.12, 0.10, 0.08, 0.06, 0.04, 0.02, 0.0 })
            if (ink.Contrast(banner) < 7) banner = Surface.Mixed(orange, amount);
        WarningSoft = banner;
        Danger = State("#E5372C");
        Warning = State("#E8870E", banner);
        Success = State("#2E9E57");
        Info = State("#2F78D6");
        // Error, information and success banners: the same tint, lowered until ink and the state read on it.
        ThemeColor Soft(string hex, ThemeColor text)
        {
            var hue = ThemeColor.Hex(hex);
            var tint = Surface.Mixed(hue, 0.14);
            foreach (var amount in new[] { 0.12, 0.10, 0.08, 0.06, 0.04, 0.02, 0.0 })
                if (ink.Contrast(tint) < 7 || text.Contrast(tint) < 4.5) tint = Surface.Mixed(hue, amount);
            return tint;
        }
        DangerSoft = Soft("#E5372C", Danger);
        InfoSoft = Soft("#2F78D6", Info);
        SuccessSoft = Soft("#2E9E57", Success);
    }

    /// <summary>The line color with the skin's opacity, as ARGB alpha 0…1.</summary>
    public double LineOpacity => Dark ? Skin.LineOpacity().Dark : Skin.LineOpacity().Light;

    /// <summary>Roles by their contract name (nu9ve-theme-v1 §2), for vectors and platform resources.</summary>
    public IReadOnlyDictionary<string, ThemeColor> ByName() => new Dictionary<string, ThemeColor>
    {
        ["canvas"] = Canvas, ["surface"] = Surface, ["raised"] = Raised, ["line"] = Line,
        ["ink"] = Ink, ["muted"] = Muted, ["accent"] = Accent, ["onAccent"] = OnAccent,
        ["accentText"] = AccentText, ["accentSoft"] = AccentSoft,
        ["danger"] = Danger, ["warning"] = Warning, ["success"] = Success, ["info"] = Info,
        ["warningSoft"] = WarningSoft, ["dangerSoft"] = DangerSoft, ["infoSoft"] = InfoSoft,
        ["successSoft"] = SuccessSoft,
    };

    /// <summary>
    /// Windows 9x caption: like Windows 98's appearance settings, the caption takes the user's color,
    /// kept dark enough for white text. Origin: the first Mac app with period skins (SkinChrome.swift, SkinBarBackground.caption).
    /// </summary>
    public (ThemeColor Start, ThemeColor End) Win9xCaption()
    {
        ThemeColor[] white = [ThemeColor.White];
        return (Seed.Mixed(ThemeColor.Black, 0.55).Readable(white, 4.5), Seed.Mixed(ThemeColor.Black, 0.15).Readable(white, 4.5));
    }
}

/// <summary>
/// The four surfaces and the ink a skin prefers before the contrast rules (nu9ve-theme-v1 §3). An app whose
/// original is not in the catalog builds its own and passes it to <see cref="ThemeRoles(ThemeSkin, bool, ThemeColor, ThemeSurfaces)"/>.
/// <paramref name="Backdrop"/> lets those surfaces choose Mica or a solid window whatever skin lends the metrics;
/// null keeps the skin's.
/// </summary>
public sealed record ThemeSurfaces(ThemeColor Canvas, ThemeColor Surface, ThemeColor Raised, ThemeColor Line, ThemeColor PreferredInk, WindowBackdrop? Backdrop = null)
{
    /// <summary>A catalog skin's surfaces for this seed; <paramref name="dark"/> is already resolved. <paramref name="era"/> matters only for Macintosh and Windows 9x.</summary>
    public static ThemeSurfaces For(ThemeSkin skin, bool dark, ThemeColor seed, ThemeEra era = ThemeEra.Original)
    {
        if (era == ThemeEra.Tinted && skin.HasEra()) return Tinted(skin, dark, seed);
        var @base = dark ? ThemeColor.Black : ThemeColor.White;
        ThemeColor Blend(double fraction) => seed.Mixed(@base, fraction);
        ThemeColor canvas, surface, raised, line, preferredInk;
        switch (skin)
        {
            case ThemeSkin.ClassicMac:
                // A Macintosh II with a color card: 1-bit paper and ink; color only in the accent.
                canvas = ThemeColor.White; surface = ThemeColor.White; raised = new(0.93, 0.93, 0.93); line = ThemeColor.Black;
                preferredInk = ThemeColor.Black;
                break;
            case ThemeSkin.Win9x:
                canvas = new(192 / 255.0, 192 / 255.0, 192 / 255.0); surface = new(223 / 255.0, 223 / 255.0, 223 / 255.0);
                raised = ThemeColor.White; line = new(128 / 255.0, 128 / 255.0, 128 / 255.0);
                preferredInk = ThemeColor.Black;
                break;
            case ThemeSkin.Terminal:
            {
                // Base oscura propia; la señal conserva el matiz del color base y sube de luz para leerse.
                canvas = ThemeColor.Hex("#050806").Mixed(seed, 0.05);
                surface = ThemeColor.Hex("#0B100C").Mixed(seed, 0.06);
                raised = ThemeColor.Hex("#121912").Mixed(seed, 0.08);
                var hsv = seed.Hsv;
                var phosphor = ThemeColor.FromHsv(hsv.Hue, Math.Min(hsv.Saturation, 0.55), 1);
                line = canvas.Mixed(phosphor, 0.5);
                preferredInk = phosphor.Mixed(ThemeColor.White, 0.15);
                break;
            }
            case ThemeSkin.Gothic:
                // Night, double frame and ornament, tinted 4 % by the seed.
                canvas = ThemeColor.Hex("#09070A").Mixed(seed, 0.04);
                surface = ThemeColor.Hex("#141015").Mixed(seed, 0.04);
                raised = ThemeColor.Hex("#1E181F").Mixed(seed, 0.05);
                line = canvas.Mixed(seed, 0.45);
                preferredInk = ThemeColor.Hex("#F0E8E6");
                break;
            default:
                canvas = Blend(dark ? 0.91 : 0.80);
                surface = Blend(dark ? 0.85 : 0.94);
                raised = Blend(0.88);
                line = Blend(dark ? 0.64 : 0.57);
                preferredInk = dark ? new ThemeColor(0.95, 0.95, 0.95) : seed.Mixed(ThemeColor.Black, 0.86);
                break;
        }
        return new(canvas, surface, raised, line, preferredInk);
    }

    static ThemeColor Gray(double level) => new(level, level, level);

    /// <summary>
    /// nu9ve-theme-v1 §5, era «tinted»: the period's structure with the user's color and mode. Macintosh keeps paper, a solid
    /// rule and ink; Windows 9x keeps its face, highlight and shadow. The same numbers as ThemeSurfaces.swift.
    /// </summary>
    static ThemeSurfaces Tinted(ThemeSkin skin, bool dark, ThemeColor seed)
    {
        if (skin == ThemeSkin.ClassicMac)
        {
            var paper = dark ? ThemeColor.Black : ThemeColor.White;
            var ink = dark ? ThemeColor.White : ThemeColor.Black;
            var canvas = seed.Mixed(paper, 0.90);
            var surface = seed.Mixed(paper, dark ? 0.84 : 0.96);
            var raised = seed.Mixed(paper, dark ? 0.76 : 0.84);
            // The pinstripes, rules and frames carry the user's color (2026-11-26): 65 % of the seed, at least 3:1 on the
            // paper, the minimum for graphics (3.1 before rounding to 8 bits). Ink stays near black (or white) for text.
            var line = seed.Mixed(ink, 0.35).Readable([canvas, surface, raised], 3.1);
            return new(canvas, surface, raised, line, seed.Mixed(ink, dark ? 0.92 : 0.90));
        }
        // Windows 9x: raised is the bevel's highlight and line its light shadow, so they stay lighter and darker than the face.
        if (dark)
            return new(Gray(0.16).Mixed(seed, 0.16), Gray(0.20).Mixed(seed, 0.12), Gray(0.27).Mixed(seed, 0.08), Gray(0.06).Mixed(seed, 0.08), ThemeColor.White);
        return new(Gray(200 / 255.0).Mixed(seed, 0.22), Gray(225 / 255.0).Mixed(seed, 0.16), ThemeColor.White.Mixed(seed, 0.06),
            Gray(128 / 255.0).Mixed(seed, 0.28), ThemeColor.Black);
    }
}
