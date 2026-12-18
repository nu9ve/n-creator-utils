using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;

namespace Nuun;

// origen: nove apps/windows/Nove/Program.cs (Main propio, redirección de instancia antes de XAML).
// Un ejecutable, varios roles (windows-app-v1 §8): hoy la ventana con su ícono en el área de notificación;
// `--page` abre una vista concreta (capturas de QA con NUUN_QA_ROOT) y `nuun://show?…` abre donde apunta (con
// paquete lo declara el MSIX; sin paquete se registra por usuario al abrir, ProtocolRegistration).
public static class Program
{
    const string InstanceKey = "nuun-main-window";

    /// <summary>
    /// `--page ingest|flows|library|about`, or `settings` for the Ajustes window (QA and shortcuts from outside); also
    /// the page a `nuun://show` link or a notice opens on a cold start.
    /// </summary>
    public static string? RequestedPage { get; private set; }
    /// <summary>`--skin win9x` etc., only with NUUN_QA_ROOT: QA captures of every skin without touching preferences.</summary>
    public static string? RequestedSkin { get; private set; }
    /// <summary>`--mode compact|full|processing` (`--compact` still means compact): the window opens in that mode.</summary>
    public static Nuun.Core.Shell.WindowMode RequestedMode { get; private set; } = Nuun.Core.Shell.WindowMode.Full;
    /// <summary>`--maqueta`: fixture data even with an engine next to the app (demos, QA captures of every skin).</summary>
    public static bool RequestedMaqueta { get; private set; }

    [STAThread]
    static int Main(string[] args)
    {
        WinRT.ComWrappersSupport.InitializeComWrappers();
#if NUUN_DEVELOPMENT
        Nu9ve.WinUI.Storage.Configure("nuun", "NUUN_QA_ROOT", developmentBuild: true);
#else
        Nu9ve.WinUI.Storage.Configure("nuun", "NUUN_QA_ROOT", developmentBuild: false);
#endif
        Nu9ve.WinUI.Controls.UI.Shortcuts = id => Nuun.Core.Shell.ShortcutCatalog.All.FirstOrDefault(s => s.Id == id);
        RequestedPage = Value(args, "--page");
        RequestedSkin = Value(args, "--skin");
        RequestedMode = Value(args, "--mode") switch
        {
            "compact" => Nuun.Core.Shell.WindowMode.Compact,
            "processing" => Nuun.Core.Shell.WindowMode.Processing,
            "selection" => Nuun.Core.Shell.WindowMode.Selection,
            _ when args.Contains("--compact") => Nuun.Core.Shell.WindowMode.Compact,
            _ => Nuun.Core.Shell.WindowMode.Full,
        };
        RequestedMaqueta = args.Contains("--maqueta");
        // QA runs are separate instances so a capture never steals the user's window.
        if (!Nu9ve.WinUI.Storage.IsQa && RedirectToExisting(InstanceKey)) return 0;
        // Without a package nobody declares `nuun://`: register it for this user (the MSIX declares its own).
        Nuun.Platform.ProtocolRegistration.EnsureForThisUser();
        // A cold start by a `nuun://show` link or a notice opens where it points (the running instance gets the
        // same through AppInstance.Activated, in App).
        if (Nuun.Platform.Activation.Prepare(Nuun.Platform.Activation.Read(AppInstance.GetCurrent().GetActivatedEventArgs(), args)) is { } page)
            RequestedPage = page;
        Application.Start(init =>
        {
            SynchronizationContext.SetSynchronizationContext(new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            try { _ = new App(); }
            catch (Exception error)
            {
                // A failure before the first window has nowhere to show: keep it for diagnosis (no media data).
                Nu9ve.WinUI.Storage.Write("last-start-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
                throw;
            }
        });
        return 0;
    }

    static string? Value(string[] args, string name)
    {
        var index = Array.IndexOf(args, name);
        return index >= 0 && index + 1 < args.Length ? args[index + 1] : null;
    }

    static bool RedirectToExisting(string key)
    {
        var main = AppInstance.FindOrRegisterForKey(key);
        if (main.IsCurrent) return false;
        var activation = AppInstance.GetCurrent().GetActivatedEventArgs();
        using var done = new ManualResetEventSlim();
        Task.Run(async () =>
        {
            try { await main.RedirectActivationToAsync(activation); }
            finally { done.Set(); }
        });
        done.Wait(TimeSpan.FromSeconds(10));
        return true;
    }
}
