using Nu9ve.WinUI.Setup;
using Windows.Foundation;

namespace Nu9ve.Stage;

/// <summary>The colors (0xRRGGBB) and letters of a style's page, over its drawing.</summary>
public sealed record StageLook
{
    public required uint Ink { get; init; }
    /// <summary>What sits behind the text in the drawing: for the flyout and to check contrast.</summary>
    public required uint Paper { get; init; }
    public required uint Accent { get; init; }
    public required uint Line { get; init; }
    public required uint Selected { get; init; }
    /// <summary>The main button, from top to bottom, and its text.</summary>
    public required (uint Top, uint Bottom, uint Text) Go { get; init; }
    public double Radius { get; init; } = 6;
    public string TitleFont { get; init; } = "Segoe UI Variable Display";
    public double TitleSize { get; init; } = 28;
    /// <summary>How heavy the titles are, 1…999: 400 regular, 600 semibold, 700 bold.</summary>
    public ushort TitleWeight { get; init; } = 400;
    public string BodyFont { get; init; } = "Segoe UI Variable Text";
    public double BodySize { get; init; } = 14;
    /// <summary>The window's own buttons, when they sit on something other than the page.</summary>
    public uint? Buttons { get; init; }
}

/// <summary>One of the ways a Setup and its app look: the choice of the welcome page.</summary>
public sealed record StageStyle
{
    public required string Id { get; init; }
    public required string Label { get; init; }
    /// <summary>How the app is called in this style.</summary>
    public required string AppName { get; init; }
    /// <summary>The <c>.ico</c> of the window and the taskbar, and the picture beside the choice.</summary>
    public required string Icon { get; init; }
    public required string Picture { get; init; }
    public required StageLook Look { get; init; }
    public required Func<StageScene> Scene { get; init; }
    public StageTrack? Track { get; init; }
    public string Install { get; init; } = "Instalar";
    public string Open { get; init; } = "Abrir";
    public string Ready { get; init; } = "está listo";
}

/// <summary>What a Setup says and how it is shaped. The names, the words, the art and the music are the app's.</summary>
public sealed record StageSpec
{
    public required InstallerVoice Voice { get; init; }
    /// <summary>The identity of the only package this Setup installs.</summary>
    public required string Identity { get; init; }
    public required StageStyle[] Styles { get; init; }
    public string? First { get; init; }
    public double Width { get; init; } = 760;
    public double Height { get; init; } = 770;
    /// <summary>Where the page goes in the drawing, and the corner of the sound, minimize and close buttons (114 × 32).</summary>
    public required Rect Page { get; init; }
    public required Point Buttons { get; init; }
    /// <summary>Where the main button goes when the drawing has a place for it, big and with its glyph; null: with the others.</summary>
    public Rect? Main { get; init; }
    /// <summary>The page is round: its text goes centred.</summary>
    public bool Centered { get; init; }
    /// <summary>
    /// The outline of the drawing with room for its shadow: outside it a click belongs to what is behind. The edge that
    /// is seen is the one of the drawing, which is transparent by pixel.
    /// </summary>
    public required OutlinePoint[] Outline { get; init; }
    /// <summary>The parts of the drawing that drag the window: nothing to press in them.</summary>
    public required Rect[] Drag { get; init; }
    public required string What { get; init; }
    /// <summary>Label and text of each fact after the version: where it goes, the person's data, the permissions.</summary>
    public required (string Label, string Text)[] Facts { get; init; }
    /// <summary>The longer facts behind «Detalles»: what changes in the system, the attributions.</summary>
    public required (string Label, string Text)[] Details { get; init; }
    public string Question { get; init; } = "¿Cómo quieres que arranque?";
    public required string Doing { get; init; }
    /// <summary>Where the style is changed later, in the app. It is only said with <see cref="Keep"/>.</summary>
    public string Later { get; init; } = "Lo cambias cuando quieras en Ajustes.";
    /// <summary>
    /// What stands in the way of installing this package, or null. It is asked every second on the welcome page and once
    /// more before installing, off the window's thread; the page waits and goes on by itself. With <c>--quiet</c> what
    /// it says is the error, after trying the act that may run <see cref="StageWaitAct.Unattended"/>. A demonstration never asks.
    /// It is given the path of the package; to read it, <see cref="StageSetup.OpenPackage"/>: the file may not be there yet.
    /// </summary>
    public Func<string, StageWait?>? Before { get; init; }
    /// <summary>
    /// What this PC lacks for the app, in words, or null: a processor, a component of Windows. Asked once before the
    /// window opens, so it must be quick; the Setup then only says it. For what the person can solve meanwhile,
    /// <see cref="Before"/>. A demonstration never asks. That Windows 11 is needed is already checked.
    /// </summary>
    public Func<string?>? Check { get; init; }
    /// <summary>
    /// What is left to do after a real install that ended well, or null: removing the installation of another installer
    /// that this one replaces, so that only one version stays. An act that may run <see cref="StageWaitAct.Unattended"/>
    /// is part of installing, also with <c>--quiet</c>: the welcome page has to say it (<see cref="Facts"/>). What could
    /// not be done, or needs permission, is on the last page with its button, and with <c>--quiet</c> on the line of the
    /// result. It runs off the window's thread. A demonstration never asks.
    /// </summary>
    public Func<StageWait?>? After { get; init; }
    /// <summary>
    /// Keeps the chosen style for the app, after a real install that ended well and only then: a demonstration, a
    /// cancelled or a failed install write nothing. Null: the style is only the Setup's, and the last page does not
    /// promise that the app opens with it; <see cref="Question"/> should not either.
    /// </summary>
    public Action<StageStyle>? Keep { get; init; }
}
