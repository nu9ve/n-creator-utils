using Nu9ve.Shell;
using Nuun.Core.Localization;
using Windows.Management.Deployment;

namespace Nuun.Setup;

public sealed record InstallResult(int Code, string Message);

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
                : new(InstallerExit.Failed, Explain(result.ExtendedErrorCode?.HResult ?? 0, result.ErrorText));
        }
        catch (TaskCanceledException) { return new(InstallerExit.Cancelled, Loc.T("Instalación cancelada. No quedó nada a medias: Windows revierte el paquete.")); }
        catch (OperationCanceledException) { return new(InstallerExit.Cancelled, Loc.T("Instalación cancelada. No quedó nada a medias: Windows revierte el paquete.")); }
        catch (Exception error) { return new(InstallerExit.Failed, Explain(error.HResult, error.Message)); }
    }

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
