using Nu9ve.Shell;
using Nuun.Core.Localization;
using Windows.Management.Deployment;

namespace Nuun.Setup;

/// <summary>What an install ended in; <see cref="HResult"/> is Windows' code when it failed (0 otherwise).</summary>
public sealed record InstallResult(int Code, string Message, int HResult = 0);

/// <summary>
/// The honest part of the Setup: it installs with Windows' package API (the same as Add-AppxPackage), reports the
/// real deployment percentage, can be cancelled, and explains failures in words. Nothing else is installed.
/// </summary>
public static class Installer
{
    public static async Task<InstallResult> InstallAsync(string package, IProgress<double>? progress, CancellationToken cancellation)
    {
        var manager = new PackageManager();
        var options = new AddPackageOptions { ForceUpdateFromAnyVersion = false };
        var operation = manager.AddPackageByUriAsync(new Uri(Path.GetFullPath(package)), options);
        operation.Progress = (_, value) => progress?.Report(value.percentage / 100.0);
        using var registration = cancellation.Register(() => operation.Cancel());
        try
        {
            var result = await operation;
            return result.IsRegistered
                ? new(InstallerExit.Installed, Loc.T("nüün está instalado. Se desinstala desde Configuración → Aplicaciones."))
                : new(InstallerExit.Failed, Explain(result.ExtendedErrorCode?.HResult ?? 0, result.ErrorText), result.ExtendedErrorCode?.HResult ?? 0);
        }
        catch (TaskCanceledException) { return new(InstallerExit.Cancelled, Loc.T("Instalación cancelada. No quedó nada a medias: Windows revierte el paquete.")); }
        catch (OperationCanceledException) { return new(InstallerExit.Cancelled, Loc.T("Instalación cancelada. No quedó nada a medias: Windows revierte el paquete.")); }
        catch (Exception error) { return new(InstallerExit.Failed, Explain(error.HResult, error.Message), error.HResult); }
    }

    /// <summary>The package is signed by a certificate this Windows does not trust yet.</summary>
    public static bool Untrusted(int hresult) => unchecked((uint)hresult) is 0x800B0109 or 0x800B010A;

    /// <summary>
    /// The public part of nu9ve's signing certificate that a release carries beside its package (`nu9ve-dev.cer`), or
    /// null. Only that file, next to the package being installed, is ever offered for trust.
    /// </summary>
    public static string? CertificateBeside(string package)
    {
        var folder = Path.GetDirectoryName(Path.GetFullPath(package));
        var certificate = folder is null ? null : Path.Combine(folder, "nu9ve-dev.cer");
        return certificate is not null && File.Exists(certificate) ? certificate : null;
    }

    /// <summary>
    /// Trusts <paramref name="certificate"/> for packages (LocalMachine\TrustedPeople, the same as
    /// `scripts\windows\trust-dev-cert.ps1`). Windows asks the person for administrator permission (UAC); declining it
    /// returns false and nothing changes. The Setup itself never runs as administrator.
    /// </summary>
    public static async Task<bool> TrustAsync(string certificate)
    {
        var command = $"Import-Certificate -FilePath '{certificate.Replace("'", "''")}' -CertStoreLocation Cert:\\LocalMachine\\TrustedPeople | Out-Null";
        var encoded = Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(command));
        var start = new System.Diagnostics.ProcessStartInfo("powershell.exe", $"-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand {encoded}")
        {
            UseShellExecute = true,
            Verb = "runas",
            WindowStyle = System.Diagnostics.ProcessWindowStyle.Hidden,
        };
        try
        {
            using var process = System.Diagnostics.Process.Start(start);
            if (process is null) return false;
            await process.WaitForExitAsync();
            return process.ExitCode == 0;
        }
        catch (System.ComponentModel.Win32Exception) { return false; } // 1223: the person declined the permission prompt.
    }

    /// <summary>
    /// The newest `nuun-*.msix` beside the Setup (a release folder: NuunSetup.exe, the package and the certificate),
    /// so a double click installs it without `--package`.
    /// </summary>
    public static string? PackageBeside(string folder) =>
        Directory.Exists(folder)
            ? Directory.GetFiles(folder, "nuun-*.msix").OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault()
            : null;

    /// <summary>The common failures of a development MSIX, in words (windows-app-v1 §9).</summary>
    public static string Explain(int hresult, string? detail) => unchecked((uint)hresult) switch
    {
        0x800B0109 or 0x800B010A => Loc.T("Windows no confía en el certificado del paquete. Una sola vez, en PowerShell como administrador y desde el repo: powershell -File scripts\\windows\\trust-dev-cert.ps1. Después vuelve a instalar."),
        0x800B0100 => Loc.T("El paquete no está firmado. Empaquétalo con scripts\\windows\\package-msix.ps1 -Sign."),
        0x80073CF0 => Loc.T("Windows no pudo abrir el paquete: el archivo no es un MSIX completo o está dañado."),
        0x80073CFB => Loc.T("Ya hay instalada una versión igual o más nueva de nüün. Empaqueta otra vez: la revisión sube sola."),
        0x80073D02 => Loc.T("nüün está abierto. Ciérralo y vuelve a intentar; el instalador no lo cierra por ti."),
        0x80073CF3 => Loc.T("Falta una dependencia del paquete (Windows App Runtime)."),
        _ => Loc.F("No se pudo instalar: {0} (0x{1:X8}).", detail ?? Loc.T("error desconocido"), hresult),
    };
}
