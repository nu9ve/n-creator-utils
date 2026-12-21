using System.Diagnostics;
using System.Runtime.InteropServices;
using Nu9ve.Shell;
using Windows.Management.Deployment;

namespace Nu9ve.WinUI.Setup;

/// <summary>What an install ended in; <see cref="HResult"/> is Windows' code when it failed (0 otherwise).</summary>
public sealed record InstallResult(int Code, string Message, int HResult = 0);

/// <summary>
/// The honest part of a suite Setup (windows-app-v1 §9): it installs with Windows' package API, the same as
/// Add-AppxPackage, reports the real deployment percentage, can be cancelled, and explains failures in words
/// (<see cref="InstallerTexts"/>). Nothing else is installed. The only step that needs administrator permission,
/// trusting the development certificate, is <see cref="TrustAsync"/>, and Windows asks the person for it.
/// </summary>
public static class PackageInstaller
{
    public static async Task<InstallResult> InstallAsync(string package, InstallerVoice voice, IProgress<double>? progress, CancellationToken cancellation)
    {
        var manager = new PackageManager();
        var options = new AddPackageOptions { ForceUpdateFromAnyVersion = false };
        try
        {
            var operation = manager.AddPackageByUriAsync(new Uri(Path.GetFullPath(package)), options);
            operation.Progress = (_, value) => progress?.Report(value.percentage / 100.0);
            using var registration = cancellation.Register(() => operation.Cancel());
            var result = await operation;
            var code = result.ExtendedErrorCode?.HResult ?? 0;
            return result.IsRegistered
                ? new(InstallerExit.Installed, InstallerTexts.Installed(voice))
                : new(InstallerExit.Failed, InstallerTexts.Explain(code, result.ErrorText, voice), code);
        }
        catch (OperationCanceledException) { return Cancelled; }
        catch (COMException) when (cancellation.IsCancellationRequested) { return Cancelled; }
        catch (Exception error) when (error is COMException or IOException or UnauthorizedAccessException or ArgumentException)
        {
            return new(InstallerExit.Failed, InstallerTexts.Explain(error.HResult, error.Message, voice), error.HResult);
        }
    }

    static InstallResult Cancelled => new(InstallerExit.Cancelled, InstallerTexts.Cancelled);

    /// <summary>The version of the package <paramref name="identityName"/> installed for this person, or null (read-only).</summary>
    public static string? InstalledVersion(string identityName)
    {
        try
        {
            var found = new PackageManager().FindPackagesForUser(string.Empty)
                .Where(p => p.Id.Name == identityName)
                .Select(p => p.Id.Version)
                .OrderByDescending(v => (v.Major, v.Minor, v.Build, v.Revision))
                .ToList();
            if (found.Count == 0) return null;
            var v = found[0];
            return $"{v.Major}.{v.Minor}.{v.Build}.{v.Revision}";
        }
        catch (Exception error) when (error is UnauthorizedAccessException or COMException) { return null; }
    }

    /// <summary>Opens the installed app from its entry in the app list, the same as Inicio. False when it could not.</summary>
    public static async Task<bool> OpenAsync(string identityName)
    {
        try
        {
            var package = new PackageManager().FindPackagesForUser(string.Empty).FirstOrDefault(p => p.Id.Name == identityName);
            if (package is null) return false;
            var entries = await package.GetAppListEntriesAsync();
            return entries.Count > 0 && await entries[0].LaunchAsync();
        }
        catch (Exception error) when (error is UnauthorizedAccessException or COMException) { return false; }
    }

    /// <summary>
    /// Trusts <paramref name="certificate"/> for packages in <c>LocalMachine\TrustedPeople</c>, the same as the suite's
    /// <c>trust-dev-cert.ps1</c>. It runs PowerShell elevated for that one command, so Windows asks the person (UAC);
    /// declining returns false and nothing changes. The Setup itself never runs elevated.
    /// </summary>
    public static async Task<bool> TrustAsync(string certificate)
    {
        var command = $"Import-Certificate -FilePath '{certificate.Replace("'", "''")}' -CertStoreLocation Cert:\\LocalMachine\\TrustedPeople | Out-Null";
        var encoded = Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(command));
        var start = new ProcessStartInfo("powershell.exe", $"-NoProfile -NonInteractive -EncodedCommand {encoded}")
        {
            UseShellExecute = true,
            Verb = "runas",
            WindowStyle = ProcessWindowStyle.Hidden,
        };
        try
        {
            using var process = Process.Start(start);
            if (process is null) return false;
            await process.WaitForExitAsync();
            return process.ExitCode == 0;
        }
        catch (System.ComponentModel.Win32Exception) { return false; } // 1223: the person declined the permission prompt.
    }
}
