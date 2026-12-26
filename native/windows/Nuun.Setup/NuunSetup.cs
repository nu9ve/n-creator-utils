using Nu9ve.Stage;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nuun.Core.Theme;
using Windows.Foundation;

namespace Nuun.Setup;

/// <summary>nüün's Setup: a station's platform board. This file on one side, this PC on the other, platform 9.</summary>
static class NuunSetup
{
    public const string Identity = "app.nu9ve.media";
    const string Modern = "moderno", Poster = "cartel";

    static string Asset(string style, string name) => Path.Combine(AppContext.BaseDirectory, "Assets", style, name);

    /// <summary>The poster is nüün's original icon (nu9ve-icon-v1 §3); the steel board goes with Bender.</summary>
    static AppIconStyle Look(string style) => style == Poster ? AppIconStyle.Original : AppIconStyle.Bender;

    /// <summary>The generated icon, in every size; without it, the executable's.</summary>
    static string Icon(string style)
    {
        var made = Look(style).IcoPath(Path.Combine(AppContext.BaseDirectory, "Assets", "icons"));
        return File.Exists(made) ? made : Path.Combine(AppContext.BaseDirectory, "Assets", "nuun.ico");
    }

    /// <summary>The chosen style, in the theme nüün reads when it opens: only the icon changes.</summary>
    static void Keep(StageStyle style)
    {
        Storage.Configure("nuun", "NUUN_QA_ROOT", developmentBuild: false);
        var saved = ThemePreferences.Parse(Storage.Read("theme.json"), NuunTheme.Defaults);
        Storage.Write("theme.json", (saved with { Icon = Look(style.Id) }).ToJson());
    }

    static readonly string[] effects = ["hover0", "hover1", "hover2", "select", "shift", "start", "tick0", "tick1", "tick2", "tick3", "tick4", "tick5", "tick6", "tick7", "tick8", "tick9", "done", "back", "open"];

    /// <summary>One bar of entrance and sixteen that repeat; the tempo is the one of Arte/musica.js.</summary>
    static StageTrack Track(string style, double beat) =>
        new(Asset(style, "calma.m4a"), Asset(style, "lleno.m4a"), Asset(style, "efectos.m4a"), beat * 4, beat * 64, beat, 3.2, effects);

    static readonly (string Label, string Text) credits =
        ("Atribuciones", "Windows App SDK, .NET y Win2D (MIT, Microsoft) · las bibliotecas de Rust del motor, con sus licencias. Dibujos y música: nüün.");

    /// <param name="isDemo">Without a package: it installs nothing, and says so.</param>
    public static StageSpec Spec(bool isDemo) => new()
    {
        Voice = new("nüün", DataFolder: "%LOCALAPPDATA%\\nuun"),
        Identity = Identity,
        Before = RunningNuun.Wait,
        Styles =
        [
            new()
            {
                Id = Modern, Label = "Moderno", AppName = "nüün", Icon = Icon(Modern), Picture = Asset(Modern, "icono.png"),
                Scene = () => new BoardScene(Modern, poster: false), Track = Track(Modern, 60 / 112.0), Open = "Abrir nüün",
                Look = new()
                {
                    Ink = 0xF3EFE6, Paper = 0x18191B, Accent = 0xFFB23E, Line = 0x6D7276, Selected = 0x3B2D14, Go = (0xFFC96B, 0xF2A42C, 0x241600), Radius = 4,
                    TitleFont = "Bahnschrift", TitleSize = 28, TitleWeight = 600, Buttons = 0xE8E4DA,
                },
            },
            new()
            {
                Id = Poster, Label = "Cartel", AppName = "nüün", Icon = Icon(Poster), Picture = Asset(Poster, "icono.png"),
                Scene = () => new BoardScene(Poster, poster: true), Track = Track(Poster, 60 / 126.0), Open = "Abrir nüün",
                Look = new()
                {
                    Ink = 0x141414, Paper = 0xEEEAE0, Accent = 0x141414, Line = 0x8A8577, Selected = 0xF6D79C, Go = (0x141414, 0x141414, 0xF4F0E6), Radius = 0,
                    TitleFont = "Arial", TitleSize = 28, TitleWeight = 700, BodyFont = "Arial", BodySize = 14,
                },
            },
        ],
        Page = new Rect(106, 296, 548, 282),
        Buttons = new Point(595, 70),
        Outline = [new(106, 0), new(654, 0), new(654, 54), new(732, 54), new(732, 98), new(738, 102), new(738, 764), new(22, 764), new(22, 98), new(106, 98)],
        Drag = [new Rect(108, 0, 474, 108), new Rect(40, 108, 540, 172), new Rect(590, 108, 130, 172), new Rect(40, 596, 680, 148)],
        What = "Trae tus fotos y videos, los respalda y los deja listos.",
        Facts = [("Dónde", "Sólo para tu usuario, sin administrador"), ("Tus datos", "Tus archivos y tu catálogo no se tocan")],
        Details = isDemo
            ? [("Demostración", "Esta ventana sólo enseña cómo se instala nüün: no escribe nada en tu equipo."), credits]
            :
            [
                ("Qué cambia", "Se instala como paquete de Windows, sólo para tu usuario. Se quita desde Configuración, Aplicaciones; tus archivos, tu catálogo y tus ajustes se quedan."),
                ("Si nüün está abierto", "Espero a que lo cierres. Puede estar copiando y yo no lo corto."),
                ("Internet", "Instalar no usa internet y no se instala nada más."),
                credits,
            ],
        Doing = "Ingreso, Flujos y Biblioteca van llegando al tablero.",
        Later = "Lo cambias cuando quieras en Ajustes, Apariencia.",
        Keep = Keep,
    };
}
