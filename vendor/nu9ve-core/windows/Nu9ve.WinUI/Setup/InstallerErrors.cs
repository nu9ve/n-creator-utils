using System.Globalization;
using Nu9ve.Shell;

namespace Nu9ve.WinUI.Setup;

// windows-app-v1 §9: errores en palabras que la persona puede usar. Una sola tabla para todos los Setups de la suite
// (antes divergían); el nombre de la app, el certificado y los scripts entran como parámetros. Puro: lo prueba
// Nu9ve.Setup.Tests en cualquier sistema.

/// <summary>
/// How a Setup names its app in its messages: <paramref name="AppName"/> as the person reads it, the certificate file a
/// release carries beside its package, and the scripts that package and trust it (as the app's repository names them).
/// </summary>
public sealed record InstallerVoice(
    string AppName,
    string CertificateFile = "nu9ve-dev.cer",
    string PackageScript = @"scripts\windows\package-msix.ps1",
    string TrustScript = @"scripts\windows\trust-dev-cert.ps1",
    string DataFolder = "");

/// <summary>The words of a Setup: what failed, in a sentence the person can act on.</summary>
public static class InstallerTexts
{
    // HRESULTs of the deployment API, by name, so the table reads as what happened.
    public const uint CertificateUntrusted = 0x800B0109, CertificateChainUntrusted = 0x800B010A, NotSigned = 0x800B0100;
    public const uint InvalidPackage = 0x80073CF0, HigherVersionInstalled = 0x80073CFB, PackageInUse = 0x80073D02;
    public const uint DependencyMissing = 0x80073CF3, DeploymentFailed = 0x80073CF9, AccessDenied = 0x80070005;

    /// <summary>The package is signed by a certificate this Windows does not trust yet: the one case a Setup offers to fix.</summary>
    public static bool Untrusted(int hresult) => unchecked((uint)hresult) is CertificateUntrusted or CertificateChainUntrusted;

    /// <summary>What <paramref name="hresult"/> means for the person, with Windows' own <paramref name="detail"/> when the table has no entry.</summary>
    public static string Explain(int hresult, string? detail, InstallerVoice voice) => unchecked((uint)hresult) switch
    {
        CertificateUntrusted or CertificateChainUntrusted =>
            $"Windows no confía todavía en el certificado de desarrollo de {voice.AppName}. Se agrega una sola vez, como administrador (es lo mismo que {voice.TrustScript}), y después se vuelve a instalar.",
        NotSigned => $"El paquete no está firmado. Vuelve a empaquetarlo con {voice.PackageScript} -Sign.",
        InvalidPackage => "Windows no pudo abrir el paquete: el archivo no es un MSIX completo o está dañado.",
        HigherVersionInstalled => $"Ya está instalada una versión igual o más nueva de {voice.AppName}. Empaqueta otra vez: la revisión sube sola.",
        PackageInUse => $"La app {voice.AppName} está abierta. Ciérrala y vuelve a intentar; el instalador no la cierra por ti.",
        DependencyMissing => "Falta una dependencia del paquete o entra en conflicto con lo instalado.",
        DeploymentFailed => "Windows no pudo completar la instalación. El detalle está en el Visor de eventos → AppXDeployment-Server.",
        AccessDenied => "Windows negó el acceso al instalar. Si una directiva del equipo bloquea las apps de prueba, la decide quien administra el equipo.",
        _ => $"No se pudo instalar: {(string.IsNullOrWhiteSpace(detail) ? "error desconocido" : detail.Trim())} (0x{hresult:X8}).",
    };

    /// <summary>The message of a finished install: where the app opens, how it uninstalls and that the data stays.</summary>
    public static string Installed(InstallerVoice voice) =>
        $"La app {voice.AppName} quedó instalada. Se abre desde Inicio y se desinstala desde Configuración → Aplicaciones"
        + (voice.DataFolder.Length > 0 ? $"; tus datos en {voice.DataFolder} se conservan." : ".");

    public const string Cancelled = "Instalación cancelada. No quedó nada a medias: Windows revierte el paquete.";

    /// <summary>
    /// The certificate a release carries beside its package (<see cref="InstallerVoice.CertificateFile"/>), or null. Only
    /// that file is ever offered for trust: never one the person did not ship with the package.
    /// </summary>
    public static string? CertificateBeside(string package, InstallerVoice voice)
    {
        var folder = Path.GetDirectoryName(Path.GetFullPath(package));
        var certificate = folder is null ? null : Path.Combine(folder, voice.CertificateFile);
        return certificate is not null && File.Exists(certificate) ? certificate : null;
    }

    /// <summary>Exit code in words, for <c>--quiet</c> output and the log of a script.</summary>
    public static string ExitName(int code) => code switch
    {
        InstallerExit.Installed => "instalado",
        InstallerExit.Failed => "falló",
        InstallerExit.InvalidArguments => "argumentos",
        InstallerExit.Cancelled => "cancelado",
        _ => code.ToString(CultureInfo.InvariantCulture),
    };
}
