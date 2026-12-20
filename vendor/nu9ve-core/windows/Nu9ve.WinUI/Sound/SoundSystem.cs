using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Microsoft.Win32;
using Nu9ve.Sound;

namespace Nu9ve.WinUI.Sound;

// nu9ve-sound-v1 §6 «Cuándo calla» · origen: SoundEnvironment de swift/Sources/Nu9veSound. Divergencias Windows: «los
// sonidos del sistema» son el esquema de sonido del Panel de control (Sin sonidos = apagados), el lector de pantalla es
// el indicador SPI_GETSCREENREADER que Narrador y los demás lectores encienden, y «en primer plano» es la activación de la
// ventana. Asistente de concentración (no molestar) no se lee: Windows no lo expone a una app sin empaquetar.

/// <summary>What Windows says about sound right now, read when asked.</summary>
public static partial class SoundSystem
{
    const uint GetScreenReader = 0x0046;

    /// <summary>
    /// Whether the person keeps the system's sounds: false when the sound scheme of the Control Panel is «Sin sonidos»
    /// (<c>HKCU\AppEvents\Schemes</c> is <c>.None</c>). A scheme that cannot be read counts as on.
    /// </summary>
    public static bool SystemEffects()
    {
        try
        {
            using var schemes = Registry.CurrentUser.OpenSubKey(@"AppEvents\Schemes");
            return schemes?.GetValue(null) as string != ".None";
        }
        catch (Exception problem) when (problem is System.Security.SecurityException or UnauthorizedAccessException or IOException)
        {
            return true;
        }
    }

    /// <summary>Whether a screen reader (Narrador, NVDA, JAWS) is running.</summary>
    public static bool ScreenReader() => SystemParametersInfo(GetScreenReader, 0, out var on, 0) && on != 0;

    [LibraryImport("user32.dll", EntryPoint = "SystemParametersInfoW")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SystemParametersInfo(uint action, uint param, out int value, uint winIni);
}

/// <summary>
/// Keeps <see cref="InterfaceSounds.Context"/> current for one window: in front or not (its activation), the system's
/// sounds and the screen reader (read again each time the window comes to front). The app says the rest:
/// <see cref="Recording"/> (<c>quiet</c> of nu9ve-recording-v1) and <see cref="Playback"/> (its own media playing).
/// </summary>
public sealed class SoundContextTracker : IDisposable
{
    readonly Window window;
    readonly InterfaceSounds sounds;

    public SoundContextTracker(Window window, InterfaceSounds sounds)
    {
        this.window = window;
        this.sounds = sounds;
        sounds.Context = sounds.Context with { SystemEffects = SoundSystem.SystemEffects(), ScreenReader = SoundSystem.ScreenReader() };
        window.Activated += OnActivated;
    }

    /// <summary>Whether something records now and asks the interface to be quiet.</summary>
    public bool Recording
    {
        get => sounds.Context.Recording;
        set => sounds.Context = sounds.Context with { Recording = value };
    }

    /// <summary>Whether the app plays its own audio or video now.</summary>
    public bool Playback
    {
        get => sounds.Context.Playback;
        set => sounds.Context = sounds.Context with { Playback = value };
    }

    /// <summary>Reads the system's sounds and the screen reader again, after the app hears they may have changed.</summary>
    public void Refresh() =>
        sounds.Context = sounds.Context with { SystemEffects = SoundSystem.SystemEffects(), ScreenReader = SoundSystem.ScreenReader() };

    public void Dispose() => window.Activated -= OnActivated;

    void OnActivated(object sender, WindowActivatedEventArgs args)
    {
        var active = args.WindowActivationState != WindowActivationState.Deactivated;
        sounds.Context = active
            ? sounds.Context with { Active = true, SystemEffects = SoundSystem.SystemEffects(), ScreenReader = SoundSystem.ScreenReader() }
            : sounds.Context with { Active = false };
    }
}
