# Arma el MSIX de nüün y NuunSetup.exe, el instalador de un solo archivo que lo lleva dentro, con el script común de la
# suite (vendor\nu9ve-core\scripts\windows\package-msix.ps1).
#   1. Íconos (el generador del core, en build\icons\nuun) y motor (cargo build --release, engine\nuun-engine.exe).
#   2. El script común: publica la app, llena el manifiesto, registra los logos, empaqueta y firma en
#      dist\windows\nuun-<versión>.<revisión>-x64.msix. La versión sale de native\windows\Directory.Build.props; la
#      revisión sólo sube, también sobre la instalada.
#   3. El mismo script publica el Setup en dist\windows\setup: un solo .exe con el paquete, su SHA-256 y la parte pública
#      del certificado, que la persona puede confiar desde el Setup.
# Firma con el certificado de desarrollo de la suite, CN=nu9ve dev (local), que el script común crea en CurrentUser\My si no
# existe. No pide administrador: confiar en él es otro paso (el Setup lo ofrece, o trust-dev-cert.ps1).
#
# Uso: powershell -NoProfile -File scripts\windows\package-msix.ps1 [-NoSign] [-Revision N] [-SkipEngine] [-SkipBuild] [-SkipSetup]
#   -SkipEngine empaqueta el motor que ya está en engine\target\release; -SkipBuild, todo dist\windows\stage.
#   -NoSign sólo valida el manifiesto, en dist\windows\unsigned: Windows no instala ese paquete, y no hay Setup.
param([switch]$NoSign, [int]$Revision = 0, [switch]$SkipEngine, [switch]$SkipBuild, [switch]$SkipSetup)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
# rustup deja cargo en ~\.cargo\bin, que una terminal nueva no siempre tiene en el PATH.
$cargoBin = Join-Path $env:USERPROFILE '.cargo\bin'
if (-not (Get-Command cargo -ErrorAction SilentlyContinue) -and (Test-Path (Join-Path $cargoBin 'cargo.exe'))) { $env:PATH = "$cargoBin;$env:PATH" }

Push-Location $repo
try {
    if (-not $SkipBuild) {
        & 'vendor\nu9ve-core\scripts\windows\make-icons.ps1' -App nuun -Out build\icons
        if (-not $SkipEngine) {
            Push-Location engine
            try { cargo build --release --offline; if ($LASTEXITCODE -ne 0) { throw 'cargo build falló' } } finally { Pop-Location }
        }
        # Sin motor la ventana abre la maqueta: eso no se instala.
        if (-not (Test-Path 'engine\target\release\nuun-engine.exe')) { throw 'Falta el motor: engine\target\release\nuun-engine.exe' }
    }
    $package = @{
        Name = 'nuun'; Executable = 'Nuun'; Project = 'native\windows\Nuun\Nuun.csproj'; Identity = 'app.nu9ve.media'
        Manifest = 'native\windows\Package\AppxManifest.template.xml'; VersionFile = 'native\windows\Directory.Build.props'
        Assets = 'build\icons\nuun\bender\msix'; Revision = $Revision; SkipBuild = $SkipBuild; Dist = Join-Path $repo 'dist\windows'
    }
    if ($NoSign) { $package.NoSign = $true } else { $package.Sign = $true }
    if (-not $NoSign -and -not $SkipSetup) { $package.SetupProject = 'native\windows\Nuun.Setup\Nuun.Setup.csproj' }
    & 'vendor\nu9ve-core\scripts\windows\package-msix.ps1' @package
} finally { Pop-Location }
