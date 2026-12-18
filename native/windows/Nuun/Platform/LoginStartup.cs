using Microsoft.Win32;
using Microsoft.Windows.AppLifecycle;
using Nu9ve.WinUI;
using StartupTask = Windows.ApplicationModel.StartupTask;
using StartupTaskState = Windows.ApplicationModel.StartupTaskState;

namespace Nuun.Platform;

/// <summary>What Ajustes shows for «Abrir nüün al iniciar sesión».</summary>
public enum LoginStartupState
{
    /// <summary>Off, by nüün's switch.</summary>
    Off,
    On,
    /// <summary>Turned off outside nüün (Configuración › Aplicaciones › Inicio, or the Administrador de tareas): only there can it come back.</summary>
    DisabledByUser,
    /// <summary>An administrator's policy decides; the switch shows it and does not move.</summary>
    ByPolicy,
    /// <summary>QA, or the system has no way to say (no package task, a registry that cannot be read).</summary>
    Unavailable,
}

/// <summary>
/// nüün at login, hidden in the notification area (windows-app-v1 §8, «Arranque con la sesión»). The Mac starts at login
/// with `--background` and shows no window (Application.swift); here the same flag, and the same quiet start.
/// </summary>
/// <remarks>
/// <para>With a package it is the MSIX's `StartupTask` (`NuunStartup`, declared disabled in the manifest): it turns on
/// only from Ajustes, Windows removes it on uninstall and the person can turn it off in Configuración › Aplicaciones ›
/// Inicio, after which only they can turn it on again. Started by it, the activation kind is `StartupTask`.</para>
/// <para>Without a package (a development build, a copied folder) it is a value under
/// `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` that runs this executable with `--background`. A value that the
/// Administrador de tareas marked off (`Explorer\StartupApproved\Run`) is the person's decision: nüün says so and never
/// writes that key. Like ProtocolRegistration, another copy of Nuun.exe's value moves to this one when turned on.</para>
/// <para>QA (NUUN_QA_ROOT) never reads nor writes either.</para>
/// </remarks>
public static class LoginStartup
{
    public const string TaskId = "NuunStartup";
    /// <summary>The Mac's flag: start without showing the window.</summary>
    public const string Flag = "--background";
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    const string ValueName = "nuun";

    static bool? startedAtLogin;

    /// <summary>This process was started by the login (the flag or the package's startup task).</summary>
    public static bool StartedAtLogin => startedAtLogin ??= Detect();

    static bool Detect()
    {
        if (Environment.GetCommandLineArgs().Contains(Flag)) return true;
        try { return AppInstance.GetCurrent().GetActivatedEventArgs()?.Kind == ExtendedActivationKind.StartupTask; }
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or InvalidOperationException) { return false; }
    }

    /// <summary>
    /// A login start keeps the window off screen: it is cloaked before App activates it and hidden right after, so
    /// nothing flashes; the icon in the notification area opens it (Activation.Show). Called with the window, before its
    /// first activation (Activation.Attach). Not in QA, where there is no icon to come back from.
    /// </summary>
    public static void StartHidden(MainWindow shell)
    {
        if (!StartedAtLogin || Storage.IsQa) return;
        var handle = WinRT.Interop.WindowNative.GetWindowHandle(shell);
        var cloak = 1;
        _ = Win32.DwmSetWindowAttribute(handle, Win32.DWMWA_CLOAK, ref cloak, sizeof(int));
        void First(object sender, Microsoft.UI.Xaml.WindowActivatedEventArgs e)
        {
            shell.Activated -= First;
            shell.DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                shell.AppWindow.Hide();
                var shown = 0;
                _ = Win32.DwmSetWindowAttribute(handle, Win32.DWMWA_CLOAK, ref shown, sizeof(int));
            });
        }
        shell.Activated += First;
    }

    /// <summary>What the switch shows now.</summary>
    public static async Task<LoginStartupState> StateAsync()
    {
        if (Storage.IsQa) return LoginStartupState.Unavailable;
        if (!ProtocolRegistration.Packaged) return RunState();
        try { return Map((await StartupTask.GetAsync(TaskId)).State); }
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or ArgumentException or InvalidOperationException)
        {
            Storage.Write("last-startup-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
            return LoginStartupState.Unavailable;
        }
    }

    /// <summary>Turns it on or off and says how it ended (a person's or a policy's «off» wins over the switch).</summary>
    public static async Task<LoginStartupState> SetAsync(bool on)
    {
        if (Storage.IsQa) return LoginStartupState.Unavailable;
        if (!ProtocolRegistration.Packaged) return SetRun(on);
        try
        {
            var task = await StartupTask.GetAsync(TaskId);
            if (!on)
            {
                if (task.State == StartupTaskState.Enabled) task.Disable();
                return Map(task.State);
            }
            return task.State == StartupTaskState.Disabled ? Map(await task.RequestEnableAsync()) : Map(task.State);
        }
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or ArgumentException or InvalidOperationException)
        {
            Storage.Write("last-startup-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
            return LoginStartupState.Unavailable;
        }
    }

    static LoginStartupState Map(StartupTaskState state) => state switch
    {
        StartupTaskState.Enabled => LoginStartupState.On,
        StartupTaskState.DisabledByUser => LoginStartupState.DisabledByUser,
        StartupTaskState.DisabledByPolicy or StartupTaskState.EnabledByPolicy => LoginStartupState.ByPolicy,
        _ => LoginStartupState.Off,
    };

    // ---------- Without a package: HKCU\…\Run ----------

    static string? Command => Environment.ProcessPath is { Length: > 0 } executable ? $"\"{executable}\" {Flag}" : null;

    static LoginStartupState RunState()
    {
        try
        {
            using var run = Registry.CurrentUser.OpenSubKey(RunKey);
            if (run?.GetValue(ValueName) is not string current || current != Command) return LoginStartupState.Off;
            return ApprovedOff() ? LoginStartupState.DisabledByUser : LoginStartupState.On;
        }
        catch (Exception error) when (error is UnauthorizedAccessException or IOException or System.Security.SecurityException)
        {
            Storage.Write("last-startup-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
            return LoginStartupState.Unavailable;
        }
    }

    static LoginStartupState SetRun(bool on)
    {
        if (Command is not { } command) return LoginStartupState.Unavailable;
        try
        {
            using var run = Registry.CurrentUser.CreateSubKey(RunKey);
            if (on)
            {
                run.SetValue(ValueName, command, RegistryValueKind.String);
                return ApprovedOff() ? LoginStartupState.DisabledByUser : LoginStartupState.On;
            }
            // Off removes only nüün's own value (any copy of Nuun.exe); someone else's «nuun» stays.
            if (run.GetValue(ValueName) is string current && current.Contains("Nuun.exe", StringComparison.OrdinalIgnoreCase))
                run.DeleteValue(ValueName, throwOnMissingValue: false);
            return LoginStartupState.Off;
        }
        catch (Exception error) when (error is UnauthorizedAccessException or IOException or System.Security.SecurityException)
        {
            Storage.Write("last-startup-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
            return LoginStartupState.Unavailable;
        }
    }

    /// <summary>
    /// The Administrador de tareas keeps its own «off» per Run value: the first byte of the binary value is odd (03, 07)
    /// when the person turned it off there. Read only; that decision is theirs.
    /// </summary>
    static bool ApprovedOff()
    {
        using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey);
        return approved?.GetValue(ValueName) is byte[] { Length: > 0 } flags && (flags[0] & 1) == 1;
    }
}
