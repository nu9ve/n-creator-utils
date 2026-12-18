using System.Runtime.InteropServices;
using Microsoft.Win32;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nuun.Core.Localization;
using Nuun.Settings;

namespace Nuun.Platform;

/// <summary>What a view reports (nu9ve-sound-v1 §2); the gesture and the channel are decided here.</summary>
public enum SoundCue { TabMove, WindowOpen, JobFailed, JobSucceeded, SpaceEntered }

/// <summary>
/// nu9ve-sound-v1 in nüün for Windows, the pair of the Mac's `NuunSounds`: the views report what happened
/// (<see cref="Play"/>), the saved settings and the moment decide (§6), and a file of the voice of the skin plays.
/// </summary>
/// <remarks>
/// <para>The core has no `InterfaceSounds` for Windows yet, so the rules of §6 live here, in the order of
/// `sound-examples.py` `decide`: off; recording (no producer on Windows yet, so never); and, for the interface and
/// the results, the system's sound scheme off, then the background (except a long action ending).</para>
/// <para>The sound itself is path A of §4: a pack of files, `Assets\sounds\&lt;voice&gt;\&lt;gesture&gt;*.wav`, exported
/// from the suite's engine. The pack does not exist yet: without it the interface is silent and a long action's end
/// uses the system's own sound for that event (its scheme, its volume). With a pack, a 16-bit PCM file is scaled to
/// `volume × channel` and played from memory (`PlaySound`), the simplest low-latency path with no new dependency.</para>
/// <para>On and off is `app.interfaceSounds` in the theme record (it survives reinstalling, §7); the volume and the
/// mix are in <see cref="AppPreferences"/>. Nothing sounds before <see cref="Attach"/>, which QA never calls.</para>
/// </remarks>
public static class Sounds
{
    static readonly object gate = new();
    static bool attached;
    static nint playing;
    static string skin = "";
    static readonly Dictionary<string, int> turns = [];
    static readonly Dictionary<string, byte[]> files = [];

    /// <summary>Raised when muting changes (the tray menu says it in its title).</summary>
    public static event Action? MutedChanged;

    /// <summary>
    /// True when the person muted the interface sounds. The record keeps `interfaceSounds`; the suite's default is on
    /// (§7), and a record without the key reads as the app's default.
    /// </summary>
    public static bool Muted => !ThemeService.Current.Preferences.InterfaceSounds;

    /// <summary>
    /// Opens nothing: it only allows sounding from now on and follows the skin (a new skin sounds `shift` in its own
    /// voice, §3). After the first window, never in QA.
    /// </summary>
    public static void Attach()
    {
        if (attached || Storage.IsQa) return;
        attached = true;
        skin = ThemeService.Current.Preferences.SkinId;
        ThemeService.Current.Changed += _ =>
        {
            var now = ThemeService.Current.Preferences.SkinId;
            if (now == skin) return;
            skin = now;
            Play(SoundCue.SpaceEntered);
        };
    }

    /// <summary>«Silenciar sonidos» of the tray, Ctrl+Alt+S and Ajustes: durable, in the theme record.</summary>
    public static void ToggleMuted()
    {
        var theme = ThemeService.Current;
        theme.Update(theme.Preferences with { InterfaceSounds = !theme.Preferences.InterfaceSounds });
        MutedChanged?.Invoke();
    }

    static int playback;

    /// <summary>
    /// A view that plays media says when it starts and stops (the Mac's `PlaybackRegistry`): with «Callar al reproducir»
    /// on, the interface and the results are quiet meanwhile (§6). Counted, so two players overlap safely. UI thread.
    /// </summary>
    public static void Playback(bool playing) => playback = Math.Max(0, playback + (playing ? 1 : -1));

    /// <summary>The menu title that says the state (§7).</summary>
    public static string MuteTitle => Loc.T(Muted ? "Activar sonidos" : "Silenciar sonidos");

    /// <summary>A view's signal. Safe from any thread; it never throws.</summary>
    public static void Play(SoundCue cue)
    {
        if (!attached || Muted) return;
        // §6: playing a voice note quiets the interface and the results only if the person chose it.
        if (playback > 0 && AppPreferences.QuietWhilePlaying) return;
        var result = cue is SoundCue.JobFailed or SoundCue.JobSucceeded;
        // §6: in the background only the end of a long action sounds.
        if (!result && !Win32.AppInFront()) return;
        // §6: the system's scheme «Sin sonidos» quiets the interface and the results.
        if (SystemSchemeSilent) return;
        var level = AppPreferences.SoundVolume * AppPreferences.SoundLevel(result ? "alerts" : "interface");
        if (level <= 0) return;
        try
        {
            if (Sample(cue, level) is { } sample) PlayMemory(sample);
            else if (result) Win32.PlaySoundAlias(cue == SoundCue.JobFailed ? "SystemHand" : "SystemAsterisk", 0,
                Win32.SND_ALIAS | Win32.SND_ASYNC | Win32.SND_NODEFAULT);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or DllNotFoundException or EntryPointNotFoundException)
        {
            // A sound that cannot play is no reason to interrupt anything.
        }
    }

    /// <summary>
    /// «Sin sonidos» in Windows' sound scheme (HKCU\AppEvents\Schemes = `.None`): Ajustes explains why nüün is quiet.
    /// </summary>
    public static bool SystemSchemeSilent
    {
        get
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(@"AppEvents\Schemes");
                return key?.GetValue(null) is string scheme && scheme == ".None";
            }
            catch (Exception error) when (error is System.Security.SecurityException or IOException or UnauthorizedAccessException)
            {
                return false;
            }
        }
    }

    // ---------- The pack (path A) ----------

    /// <summary>The voice of the skin (§3): Cristal light or dark, Macintosh pixel, Windows 9x win99 and so on.</summary>
    static string Voice()
    {
        var roles = ThemeService.Current.Roles;
        return roles.Skin switch
        {
            ThemeSkin.ClassicMac => "pixel",
            ThemeSkin.Win9x => "win99",
            ThemeSkin.Terminal => "matrix",
            ThemeSkin.Gothic => "sangre",
            _ => roles.Dark ? "dark" : "light",
        };
    }

    static string Gesture(SoundCue cue) => cue switch
    {
        SoundCue.TabMove => "tab",
        SoundCue.WindowOpen => "open",
        SoundCue.SpaceEntered => "shift",
        SoundCue.JobFailed => "error",
        _ => "success",
    };

    /// <summary>The next take of the gesture in the voice (round robin over its variants), scaled to <paramref name="level"/>.</summary>
    static byte[]? Sample(SoundCue cue, double level)
    {
        var root = Path.Combine(AppContext.BaseDirectory, "Assets", "sounds");
        if (!Directory.Exists(root)) return null;
        var gesture = Gesture(cue);
        foreach (var voice in new[] { Voice(), "light" })
        {
            var folder = Path.Combine(root, voice);
            if (!Directory.Exists(folder)) continue;
            var takes = Directory.GetFiles(folder, gesture + "*.wav").Order(StringComparer.Ordinal).ToArray();
            if (takes.Length == 0) continue;
            string file;
            lock (gate)
            {
                var key = voice + "/" + gesture;
                var turn = turns.GetValueOrDefault(key);
                turns[key] = turn + 1;
                file = takes[turn % takes.Length];
            }
            var bytes = Read(file);
            return bytes is null ? null : Scaled(bytes, Math.Clamp(level, 0, 1));
        }
        return null;
    }

    static byte[]? Read(string file)
    {
        lock (gate)
        {
            if (files.TryGetValue(file, out var cached)) return cached;
        }
        var info = new FileInfo(file);
        // A pack's files are short; anything large is not one of them.
        if (!info.Exists || info.Length > 4 * 1024 * 1024) return null;
        var bytes = File.ReadAllBytes(file);
        lock (gate) files[file] = bytes;
        return bytes;
    }

    /// <summary>A copy of a RIFF/WAVE 16-bit PCM file with its samples scaled; other formats play as they are.</summary>
    static byte[] Scaled(byte[] wave, double gain)
    {
        var copy = (byte[])wave.Clone();
        if (gain >= 0.999 || copy.Length < 12 || copy[0] != 'R' || copy[8] != 'W') return copy;
        var position = 12;
        var pcm16 = false;
        while (position + 8 <= copy.Length)
        {
            var id = System.Text.Encoding.ASCII.GetString(copy, position, 4);
            var size = BitConverter.ToInt32(copy, position + 4);
            var start = position + 8;
            if (size < 0 || start + size > copy.Length) break;
            if (id == "fmt " && size >= 16)
                pcm16 = BitConverter.ToUInt16(copy, start) == 1 && BitConverter.ToUInt16(copy, start + 14) == 16;
            else if (id == "data" && pcm16)
            {
                for (var i = start; i + 1 < start + size; i += 2)
                {
                    var sample = (short)(copy[i] | copy[i + 1] << 8);
                    var scaled = (short)Math.Clamp(Math.Round(sample * gain), short.MinValue, short.MaxValue);
                    copy[i] = (byte)(scaled & 0xFF);
                    copy[i + 1] = (byte)((scaled >> 8) & 0xFF);
                }
                break;
            }
            position = start + size + (size & 1);
        }
        return copy;
    }

    /// <summary>
    /// `PlaySound` from memory, asynchronous: the buffer must outlive the sound, so the previous one is freed only
    /// after this one replaces it (one sound at a time, as the system plays them).
    /// </summary>
    static void PlayMemory(byte[] sample)
    {
        lock (gate)
        {
            var buffer = Marshal.AllocHGlobal(sample.Length);
            Marshal.Copy(sample, 0, buffer, sample.Length);
            // Stops the previous sound synchronously, so its buffer can go.
            Win32.PlaySoundMemory(0, 0, 0);
            if (playing != 0) Marshal.FreeHGlobal(playing);
            playing = buffer;
            Win32.PlaySoundMemory(buffer, 0, Win32.SND_MEMORY | Win32.SND_ASYNC | Win32.SND_NODEFAULT);
        }
    }
}
