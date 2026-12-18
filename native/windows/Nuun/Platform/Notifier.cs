using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;
using Nu9ve.WinUI;
using Nuun.Core.Localization;

namespace Nuun.Platform;

/// <summary>
/// nu9ve-notifications-v1 for nüün on Windows (`AppNotificationManager`), the pair of the Mac's `NuunNotices`: what
/// nüün tells the system goes through here, with the contract's limits (30 an hour, then held and counted; nothing
/// while nüün is in front, §2) and observed text cleaned before it leaves the app (§4).
/// </summary>
/// <remarks>
/// <para>A click opens the exact place: the notice carries its <c>target</c> (`library:activity`, `ingest:result`,
/// `home`, `flows:finals`…), which <see cref="Activation.Go"/> understands. With nüün running the click arrives as
/// <see cref="AppNotificationManager.NotificationInvoked"/>; with nüün closed it starts the app, which reads it from
/// its activation (<see cref="Activation.FromArguments"/>).</para>
/// <para>Packaged, the COM activator is declared in the MSIX (Package\AppxManifest.template.xml); from a build folder
/// `Register` declares it for this user. Nothing shows under QA.</para>
/// </remarks>
public static class Notifier
{
    const int PerHour = 30;
    const int TitleLimit = 100;
    const int BodyLimit = 300;
    static readonly object gate = new();
    static readonly Queue<DateTimeOffset> sent = new();
    static int held;
    static bool registered;
    static Action<string>? opened;

    /// <summary>
    /// Before the first window: a click while nüün runs goes to <paramref name="open"/> (on the UI thread, by the
    /// caller's choice). Returns false when the system has no notifications for this process; then nothing shows.
    /// </summary>
    public static bool Install(Action<string> open)
    {
        // The first call App makes after ThemeService.Install and before the window: the skinned controls go in here,
        // so their dictionary is in place (and its handler first in line) before any window exists. It belongs in
        // App.OnLaunched right after ThemeService.Install; until App calls it there, this is that point.
        Nuun.Theming.SkinControls.Install();
        if (registered || Storage.IsQa) return registered;
        opened = open;
        try
        {
            AppNotificationManager.Default.NotificationInvoked += (_, e) => opened?.Invoke(TargetOf(e.Arguments));
            AppNotificationManager.Default.Register();
            registered = true;
        }
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or InvalidOperationException or UnauthorizedAccessException)
        {
            Storage.Write("last-notification-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
            registered = false;
        }
        return registered;
    }

    /// <summary>On «Salir»: a click after nüün closed starts it again instead of looking for this process.</summary>
    public static void Uninstall()
    {
        if (!registered) return;
        try { AppNotificationManager.Default.Unregister(); }
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or InvalidOperationException) { }
        registered = false;
    }

    /// <summary>
    /// Offers one notice. Never while nüün is in front: the person already sees it (§2). Past 30 in the last hour it is
    /// held and counted, and the next one that goes out says how many were held.
    /// </summary>
    public static void Show(string title, string body, string? target = null)
    {
        if (!registered || Win32.AppInFront()) return;
        string line;
        lock (gate)
        {
            var now = DateTimeOffset.UtcNow;
            while (sent.Count > 0 && now - sent.Peek() > TimeSpan.FromHours(1)) sent.Dequeue();
            if (sent.Count >= PerHour)
            {
                held++;
                return;
            }
            sent.Enqueue(now);
            var clean = Clean(body.Length == 0 ? title : body, BodyLimit);
            line = held == 0 ? clean : clean + "\n" + Loc.Count(held, "{0} aviso retenido en la última hora.", "{0} avisos retenidos en la última hora.");
            held = 0;
        }
        try
        {
            var builder = new AppNotificationBuilder()
                .AddArgument("target", Clean(target ?? "home", 120))
                .AddText(Clean(title, TitleLimit))
                .AddText(line);
            // §7: silencing also quiets the sound of the notices.
            if (Sounds.Muted) builder.MuteAudio();
            AppNotificationManager.Default.Show(builder.BuildNotification());
        }
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or InvalidOperationException or ArgumentException)
        {
            Storage.Write("last-notification-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
        }
    }

    /// <summary>The target a notice carried; «home» when it carried none.</summary>
    public static string TargetOf(IDictionary<string, string>? arguments) =>
        arguments is not null && arguments.TryGetValue("target", out var target) && target.Length > 0 ? target : "home";

    /// <summary>
    /// Visible text within its bound (§4): no control or bidirectional characters, whitespace folded, cut with «…».
    /// </summary>
    public static string Clean(string text, int limit)
    {
        var builder = new System.Text.StringBuilder(Math.Min(text.Length, limit + 1));
        var space = false;
        foreach (var c in text)
        {
            if (char.IsControl(c) || c is >= '\u200B' and <= '\u200F' or >= '\u202A' and <= '\u202E' or >= '\u2066' and <= '\u2069' or '\uFEFF')
            {
                space = builder.Length > 0;
                continue;
            }
            if (char.IsWhiteSpace(c)) { space = builder.Length > 0; continue; }
            if (space) { builder.Append(' '); space = false; }
            builder.Append(c);
        }
        var result = builder.ToString();
        return result.Length <= limit ? result : result[..(limit - 1)] + "…";
    }
}
