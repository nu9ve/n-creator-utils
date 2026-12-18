using Microsoft.Windows.AppLifecycle;
using Microsoft.Windows.AppNotifications;
using Nuun.Core.Localization;
using Nuun.Core.Shell;
using Nuun.Pages;
using Windows.ApplicationModel.Activation;

namespace Nuun.Platform;

/// <summary>
/// Where an arrival takes the window: a `nuun://show` link (the MCP's `show_in_app`), a click on a notice, the tray's
/// menu or a second launch. <see cref="Target"/> uses the words of <see cref="Activation.Go"/>; <see cref="Note"/> is the
/// agent's sentence, shown verbatim and never acted on; <see cref="KeepProcessing"/> leaves a run's progress on
/// screen, as ShowInApp.swift does. <see cref="Request"/> is the whole `nuun://show` request when the arrival is one,
/// so its search text, disk and folder reach the page (<see cref="MainWindow.Open"/>).
/// </summary>
public sealed record Arrival(string Target, string? Note = null, bool KeepProcessing = false, ShowRequest? Request = null);

/// <summary>
/// Takes the window to a place, from inside the app or from outside it (ShowInApp.swift, NuunNotices on Mac). It only
/// changes what is on screen: nothing here starts, plans or cancels anything.
/// </summary>
/// <remarks>
/// Targets: `open` (the window as it was; compact becomes full), `importer` (the compact Ingreso), `home`, `ingest`
/// and `ingest:&lt;part&gt;`, `flows` and `flows:&lt;flow&gt;`, `library:&lt;section&gt;` (projects, files, tray, disks,
/// controllers, activity), `settings` and `settings:&lt;section&gt;`, `about`. Anything else opens Inicio.
/// </remarks>
public static class Activation
{
    static Arrival? pending;

    /// <summary>The main window once it exists.</summary>
    public static MainWindow? Shell { get; private set; }

    /// <summary>
    /// What started this process, read before the first window (Program.Main): a protocol link, a notice or a launch
    /// with a `nuun://` argument. Null for a plain launch.
    /// </summary>
    public static Arrival? Read(AppActivationArguments? activation, string[] arguments)
    {
        switch (activation?.Data)
        {
            case IProtocolActivatedEventArgs protocol:
                return FromLink(protocol.Uri?.AbsoluteUri);
            case AppNotificationActivatedEventArgs notice:
                return new Arrival(Notifier.TargetOf(notice.Arguments));
            case ILaunchActivatedEventArgs launch when launch.Arguments is { Length: > 0 } line:
                return FromLink(line.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault(IsLink)?.Trim('"'));
        }
        return FromLink(arguments.FirstOrDefault(IsLink));
    }

    static bool IsLink(string text) => text.Trim('"').StartsWith(ShowRequest.Scheme + ":", StringComparison.OrdinalIgnoreCase);

    static Arrival? FromLink(string? link) =>
        ShowRequest.Parse(link?.Trim('"')) is { } request ? new Arrival(request.Destination, request.Note, KeepProcessing: true, Request: request) : null;

    /// <summary>
    /// The page a cold start opens for <paramref name="arrival"/> (Program.RequestedPage). What needs the window first
    /// (Ajustes, the agent's note, a search text, a disk or a folder) waits for <see cref="Attach"/>.
    /// </summary>
    public static string? Prepare(Arrival? arrival)
    {
        if (arrival is null) return null;
        var (place, part) = Split(arrival.Target);
        var settings = place == "settings";
        var detail = arrival.Request is { } asked && (asked.Query is not null || asked.Target is not null) ? asked : null;
        pending = settings || detail is not null || arrival.Note is { Length: > 0 }
            ? new Arrival(settings ? arrival.Target : "", arrival.Note, Request: detail)
            : null;
        switch (place)
        {
            case "library":
                if (part is not null) LibraryView.Section = part;
                return "library";
            case "flows":
                if (part is not null) FlowsView.Selection = part;
                return "flows";
            case "ingest" or "about" or "home":
                return place;
            case "importer":
                return "ingest";
            default:
                return null;
        }
    }

    /// <summary>The window exists: arrivals from now on go to it, and what a cold start left waits for its first activation.</summary>
    public static void Attach(MainWindow shell)
    {
        Shell = shell;
        // Started at login (Mac `--background`): the window stays in the notification area until someone opens it. An
        // arrival that brought a place to show (a link, a notice) opens the window as usual.
        if (pending is null) LoginStartup.StartHidden(shell);
        if (pending is null) return;
        void First(object sender, Microsoft.UI.Xaml.WindowActivatedEventArgs e)
        {
            shell.Activated -= First;
            var left = pending;
            pending = null;
            if (left is null) return;
            shell.DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                Note(shell, left.Note);
                if (left.Request is { } request) shell.Open(request);
                else if (left.Target.Length > 0) Go(left.Target);
            });
        }
        shell.Activated += First;
    }

    /// <summary>From any thread: the arrival is handled on the window's thread.</summary>
    public static void Post(Arrival arrival)
    {
        if (Shell is not { } shell) { pending = arrival; return; }
        shell.DispatcherQueue.TryEnqueue(() => Go(arrival));
    }

    /// <summary>Shows the window (from the tray as well) and brings it to the front.</summary>
    public static void Show()
    {
        if (Shell is not { } shell) return;
        shell.AppWindow.Show();
        shell.BringToFront();
    }

    public static void Go(Arrival arrival)
    {
        if (Shell is not { } shell) return;
        // While a run applies, its progress stays on screen: the window only comes forward (ShowInApp.swift).
        if (arrival.KeepProcessing && shell.State.Mode == WindowMode.Processing) { Show(); return; }
        Note(shell, arrival.Note);
        if (arrival.Request is { } request)
        {
            Show();
            shell.Open(request);
        }
        else Go(arrival.Target);
    }

    /// <summary>Takes the window to <paramref name="target"/>. UI thread.</summary>
    public static void Go(string target)
    {
        if (Shell is not { } shell) return;
        Show();
        var (place, part) = Split(target);
        switch (place)
        {
            case "open":
                if (shell.State.Mode == WindowMode.Compact) shell.SetMode(WindowMode.Full);
                break;
            case "importer":
                shell.SetMode(WindowMode.Compact);
                break;
            case "library":
                shell.ShowLibrary(part ?? LibraryView.Section);
                break;
            case "settings":
                shell.OpenSettings(part);
                break;
            case "flows":
                if (part is not null) FlowsView.Selection = part;
                shell.Navigate("flows");
                break;
            case "ingest" or "about":
                shell.Navigate(place);
                break;
            default:
                shell.Navigate("home");
                break;
        }
    }

    static void Note(MainWindow shell, string? note)
    {
        if (note?.Trim() is { Length: > 0 } text) shell.State.Notify(Loc.F("Nota del agente: {0}", text));
    }

    static (string Place, string? Part) Split(string target)
    {
        var colon = target.IndexOf(':');
        return colon < 0 ? (target, null) : (target[..colon], target[(colon + 1)..] is { Length: > 0 } part ? part : null);
    }
}
