using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nuun.Core.Theme;
using Nuun.Platform;
using Nuun.Settings;

namespace Nuun;

/// <summary>
/// The app's life on Windows (windows-app-v1 §8): one window, its icon in the notification area, notices and the
/// `nuun://` links. Closing the window, pausing, stopping and quitting are four different things: the X hides the
/// window while something runs (or when Ajustes asks to stay in the notification area) and never stops a copy in
/// silence; «Salir», in the tray's menu, pauses a running copy at a recoverable point and then quits.
/// </summary>
public partial class App : Application
{
    MainWindow? window;
    TrayIcon? tray;
    bool quitting;
    bool leaving;
    bool toldStillWorking;

    public App()
    {
        InitializeComponent();
        UnhandledException += (_, e) =>
        {
            // Keep the window alive; the engine owns durable state. Last error for diagnosis, no media data.
            e.Handled = true;
            Storage.Write("last-ui-error.txt", $"{DateTimeOffset.UtcNow:O}\n{e.Exception}\n");
            window?.State.Report(e.Exception.Message);
        };
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // The words first: every page asks Loc while it builds (Ajustes → Idioma; a change applies on the next launch).
        Nuun.Core.Localization.Loc.Initialize(Nuun.Settings.AppPreferences.Language);
        // Tooltips and the Ctrl+/ panel read the shortcuts in that language (Program set the Spanish catalog before Loc).
        Nu9ve.WinUI.Controls.UI.Shortcuts = Nuun.Core.Shell.ShortcutCatalog.Find;
        // Theme brushes exist before the window resolves them. Application.Resources is not ready in the constructor.
        ThemeService.Current.Install(Resources, NuunTheme.Defaults);
        if (Storage.IsQa && ThemeSkinInfo.FromId(Program.RequestedSkin) is { } skin)
            ThemeService.Current.Update(ThemeService.Current.Preferences with { Skin = skin });
        // nu9ve-notifications-v1 §4: a click opens the exact place; installed before the window so it works with nüün closed.
        Notifier.Install(target => Activation.Post(new Arrival(target)));
        var shell = window = new MainWindow();
        Activation.Attach(shell);
        // A second launch, a `nuun://` link or a notice for the running instance (Program redirects them here).
        AppInstance.GetCurrent().Activated += (_, e) => shell.DispatcherQueue.TryEnqueue(() => Arrive(e));
        // QA captures never touch the person's notification area or audio.
        if (!Storage.IsQa) tray = new TrayIcon(shell, Quit);
        shell.State.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName is nameof(AppState.Busy) or nameof(AppState.Operation) or nameof(AppState.Progress) or nameof(AppState.Snapshot))
                tray?.Update();
        };
        // The chosen icon (Bender or Original) also goes to the notification area.
        ThemeService.Current.Changed += _ => tray?.Update();
        shell.AppWindow.Closing += OnClosing;
        shell.Closed += (_, _) => Shutdown();
        Sounds.Attach();
        shell.Activate();
    }

    void Arrive(AppActivationArguments activation)
    {
        if (Activation.Read(activation, []) is { } arrival) Activation.Go(arrival);
        // A plain second launch shows the window as it was (Mac `applicationShouldHandleReopen`).
        else Activation.Show();
    }

    /// <summary>
    /// The window's X. With work running, or with «Seguir en el área de notificación» on, the window hides and nüün
    /// stays in the notification area; the work goes on and its end arrives as a notice.
    /// </summary>
    void OnClosing(AppWindow sender, AppWindowClosingEventArgs e)
    {
        if (leaving || window is not { } shell || tray is not { Shown: true }) return;
        var state = shell.State;
        var working = state.Busy || state.Operation is not null || quitting;
        if (!working && !AppPreferences.KeepInTray) return;
        e.Cancel = true;
        shell.HideToTray();
        tray.Update();
        if (working && !toldStillWorking)
        {
            toldStillWorking = true;
            Notifier.Show(Nuun.Core.Localization.Loc.T("nüün sigue trabajando"),
                Nuun.Core.Localization.Loc.T("La ventana se cerró y la operación continúa. Ábrela o cancélala desde el ícono del área de notificación."), "open");
        }
    }

    /// <summary>
    /// «Salir»: a running copy pauses at its next recoverable point (what is copied stays verified, nothing is cleaned)
    /// and nüün quits when it has stopped; an action that cannot pause is waited for.
    /// </summary>
    void Quit()
    {
        if (window is not { } shell || quitting) return;
        var state = shell.State;
        if (!state.Busy && state.Operation is null) { Leave(); return; }
        if (state.Busy) state.Cancel();
        quitting = true;
        var timer = shell.DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(250);
        timer.Tick += (t, _) =>
        {
            if (state.Busy || state.Operation is not null) return;
            t.Stop();
            Leave();
        };
        timer.Start();
    }

    /// <summary>
    /// Something runs that a restart would cut: a copy, an engine action, or a «Poner al día» run applying. Ajustes →
    /// Idioma keeps «Reiniciar nüün» off while it is true.
    /// </summary>
    public static bool Working =>
        Current is App { window: { } shell }
        && (shell.State.Busy || shell.State.Operation is not null
            || Nuun.Pages.FlowRun.CatchUpState.Run is { Stage: Nuun.Pages.FlowRun.RunStage.Applying });

    /// <summary>
    /// Ajustes → Idioma «Reiniciar nüün ahora» (Mac `LanguageSettings`): starts this same executable again and quits this
    /// one, only with nothing running. The instance key is released first, so the new process becomes the main window
    /// instead of redirecting back here. False when it could not start (nothing changes then).
    /// </summary>
    public static bool Restart()
    {
        if (Current is not App { window: not null } app || Working || app.quitting) return false;
        if (Environment.ProcessPath is not { Length: > 0 } executable) return false;
        try { AppInstance.GetCurrent().UnregisterKey(); }
        catch (System.Runtime.InteropServices.COMException) { /* Not registered (QA): nothing to release. */ }
        try
        {
            using var started = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(executable)
            {
                UseShellExecute = false, WorkingDirectory = AppContext.BaseDirectory,
            });
            if (started is null) return StayMain();
        }
        catch (System.ComponentModel.Win32Exception error)
        {
            Storage.Write("last-restart-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
            return StayMain();
        }
        app.Leave();
        return true;
    }

    /// <summary>The restart did not start: this process takes the instance key back (Program.InstanceKey), so a second launch still comes here.</summary>
    static bool StayMain()
    {
        if (!Storage.IsQa) _ = AppInstance.FindOrRegisterForKey("nuun-main-window");
        return false;
    }

    void Leave()
    {
        leaving = true;
        // Window.Close does not raise AppWindow.Closing: the frame of the mode on screen is kept here.
        window?.RememberFrame();
        Shutdown();
        window?.Close();
        Exit();
    }

    /// <summary>The icon leaves the notification area and notices stop looking for this process.</summary>
    void Shutdown()
    {
        tray?.Dispose();
        tray = null;
        Notifier.Uninstall();
    }
}
