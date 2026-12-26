# Arma el release de Windows de una app de la suite tal como lo bajaría alguien (windows-app-v1 §9). Con un Setup de un solo
# archivo (package-msix.ps1 con SetupPayload.targets) es ese .exe, <App>Setup-<versión>-windows-x64.exe: lleva dentro el
# paquete y no necesita nada al lado. Con un Setup en carpeta, una carpeta y su .zip con
#   Setup\<App>Setup.exe     el Setup con identidad y su runtime (instala con doble clic el paquete de la carpeta de arriba)
#   <nombre>-<versión>-x64.msix  el paquete firmado
#   nu9ve-dev.cer            sólo con el certificado de desarrollo: su parte pública, que el Setup ofrece confiar
#   LEEME.txt                qué es cada cosa y cómo instalar
#   SHA256SUMS.txt           para comprobar que nada cambió en el camino
# Junto al .exe o al .zip deja su .sha256 y el manifiesto <producto>-<versión>-windows.json (prácticas §2.2), que escribe
# nu9ve_release.py con «py -3»: la app fija scripts/nu9ve_release.py en vendor/nu9ve-core.paths. La versión es la del
# paquete sin su revisión (la cuarta cifra), la misma que en la Mac. La firma se lee del Setup: con un certificado de
# desarrollo todo dice que es una versión de prueba, y nu9ve_release.py se niega a publicarla.
# No publica nada: deja todo en <Dist>\release. Subirlo es otro paso (nu9ve_release.py upload). Lo usa el script propio de cada app
# después de package-msix.ps1 -Sign con su Setup.
#
# Uso: powershell -NoProfile -File <core>\scripts\windows\release.ps1 -Name app -Title "App" -DataFolder '%LOCALAPPDATA%\App' [-Product app] [-BuildDate 2026-12-14T09:30:00Z] [-Dist dist\windows]
#   -Product es la clave del producto (-Name en minúsculas si falta) y -BuildDate, la fecha estampada en la build (la
#   del paquete si falta).
param(
    [Parameter(Mandatory = $true)][string]$Name,
    [Parameter(Mandatory = $true)][string]$Title,
    [string]$DataFolder = '',
    [string]$Product = $Name.ToLowerInvariant(),
    [string]$BuildDate = '',
    [string]$Dist = (Join-Path (Get-Location) 'dist\windows')
)
$ErrorActionPreference = 'Stop'
$Dist = (Resolve-Path $Dist).Path
$msix = Get-ChildItem $Dist -Filter "$Name-*-x64.msix" | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
if (-not $msix) { throw "No hay ningún $Name-*-x64.msix en ${Dist}: empaqueta primero con package-msix.ps1 -Sign." }
$manifestTool = Join-Path (Split-Path -Parent $PSScriptRoot) 'nu9ve_release.py'
if (-not (Test-Path $manifestTool)) { throw "Falta ${manifestTool}: agrega scripts/nu9ve_release.py a vendor/nu9ve-core.paths y vuelve a fijar el core." }
$version = $msix.BaseName -replace "^$([regex]::Escape($Name))-", '' -replace '-x64$', '' -replace '^(\d+\.\d+\.\d+)\.\d+$', '$1'
$setupFolder = Join-Path $Dist 'setup'
$setupExe = Get-ChildItem $setupFolder -Filter '*Setup.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $setupExe) { throw "Falta el Setup en ${setupFolder}: empaqueta con su -SetupProject." }

# Who signed it: a certificate that issued itself is the development one, whatever this PC trusts.
$signature = Get-AuthenticodeSignature $setupExe.FullName
if (-not $signature.SignerCertificate -or $signature.Status -eq 'HashMismatch') { throw "$($setupExe.Name) no está firmado, o cambió después de firmarse ($($signature.Status))." }
$development = $signature.SignerCertificate.Subject -eq $signature.SignerCertificate.Issuer
if (-not $development -and $signature.Status -ne 'Valid') { throw "Windows no acepta la firma de $($setupExe.Name): $($signature.StatusMessage)" }
$certificate = Join-Path $Dist 'nu9ve-dev.cer'
if ($development -and -not (Test-Path $certificate)) { throw "Falta ${certificate}: el paquete no se firmó (package-msix.ps1 -Sign)." }

# The .sha256 and the manifest, which nu9ve_release.py uploads with the file.
if ($BuildDate -eq '') { $BuildDate = $msix.LastWriteTimeUtc.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") }
$kind = if ($development) { 'development' } else { 'public' }
function Write-Manifest([string]$Artifact) {
    $arguments = @('-3', '-I', $manifestTool, 'windows', $Artifact, '--product', $Product, '--signature', $kind, '--msix', $msix.FullName, '--built-at', $BuildDate)
    # Only a clean checkout names its commit: anything else would claim a build nobody can repeat.
    $changes = & git status --porcelain --untracked-files=no
    if ($LASTEXITCODE -eq 0 -and -not $changes) { $arguments += @('--build-id', (& git rev-parse HEAD)) }
    else { Write-Warning 'El repo tiene cambios sin commit: el manifiesto sale sin build_id.' }
    & py @arguments
    if ($LASTEXITCODE -ne 0) { throw 'nu9ve_release.py falló' }
}

# A Setup of one file is the release. The version of its .exe is the one of the package it carries.
if (@(Get-ChildItem $setupFolder).Count -eq 1) {
    $full = $msix.BaseName -replace "^$([regex]::Escape($Name))-", '' -replace '-x64$', ''
    if ($setupExe.VersionInfo.FileVersion -ne $full) { throw "$($setupExe.Name) lleva la $($setupExe.VersionInfo.FileVersion) y el paquete más nuevo es la ${full}: vuelve a empaquetar con -SetupProject." }
    $folder = Join-Path $Dist 'release'
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    $file = Join-Path $folder "$($setupExe.BaseName)-$version-windows-x64.exe"
    Copy-Item $setupExe.FullName $file -Force
    Write-Manifest $file
    Write-Output "Release: $file ($([math]::Round((Get-Item $file).Length / 1MB, 1)) MiB, firma $kind)"
    if ($development) { Write-Output 'Es una versión de prueba: SmartScreen puede avisar al abrirla, y nu9ve_release.py no la publica.' }
    return
}

# The Setup with its runtime in its own folder; it finds the package one folder up, so the top of the release shows
# only what a person needs.
$folderName = "$Name-$version-windows-x64"
$release = Join-Path $Dist "release\$folderName"
if (Test-Path $release) { Remove-Item -Recurse -Force $release }
New-Item -ItemType Directory -Force -Path $release | Out-Null
Copy-Item -Recurse $setupFolder (Join-Path $release 'Setup')
Get-ChildItem (Join-Path $release 'Setup') -Recurse -Filter '*.pdb' | Remove-Item
$setupNote = "Setup\$($setupExe.Name)"
Copy-Item $msix.FullName $release
if ($development) { Copy-Item $certificate $release }
$dataLine = if ($DataFolder -ne '') { "  $DataFolder. Desinstalar no borra tus datos ni tus preferencias." } else { '  Desinstalar no borra tus datos.' }

if ($development) {
    $installNote = @"
  2. Instalar. Si Windows todavía no conoce el certificado de nu9ve, el instalador te lo dice y ofrece confiar
     en él: Windows pide permiso de administrador una sola vez.
"@
    $packageNote = 'el paquete de la app (también se instala con doble clic, si ya confías en el certificado)'
    $certificateLine = "`n  nu9ve-dev.cer   la parte pública del certificado con que nu9ve firma este paquete"
    $testNote = @"

Es una versión de prueba: el certificado es de desarrollo, no de una autoridad pública, y SmartScreen puede avisar
al abrir el instalador («Más información» → «Ejecutar de todas formas»).

"@
    $installEnglish = @"
Open $setupNote and choose Install; if Windows does not know nu9ve's certificate yet, the installer offers to trust it
(one administrator prompt). Uninstall from Settings → Apps; your data stays.
This is a test build signed with a development certificate; SmartScreen may warn when the installer opens.
"@
} else {
    $installNote = '  2. Instalar.'
    $packageNote = 'el paquete de la app (también se instala con doble clic)'
    $certificateLine = ''
    $testNote = ''
    $installEnglish = "Open $setupNote and choose Install. Uninstall from Settings → Apps; your data stays."
}

$readme = @"
$Title $version para Windows (x64)

Cómo instalar
  1. Abre $setupNote (doble clic). Encuentra solo el paquete que está en esta carpeta.
$installNote
  3. Abrir $Title. Queda en el menú Inicio y se desinstala desde Configuración → Aplicaciones.

Qué hay aquí
  $setupNote   el instalador
  $($msix.Name)   $packageNote$certificateLine
  SHA256SUMS.txt   las sumas para comprobar los archivos (Get-FileHash -Algorithm SHA256)

Tus datos
$dataLine
$testNote
---

$Title $version for Windows (x64)

$installEnglish
"@
[System.IO.File]::WriteAllText((Join-Path $release 'LEEME.txt'), $readme, (New-Object System.Text.UTF8Encoding $true))

$sums = Get-ChildItem $release -Recurse -File | Where-Object { $_.Name -ne 'SHA256SUMS.txt' } | ForEach-Object {
    $relative = $_.FullName.Substring($release.Length + 1)
    '{0}  {1}' -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(), $relative
}
[System.IO.File]::WriteAllLines((Join-Path $release 'SHA256SUMS.txt'), [string[]]$sums, (New-Object System.Text.UTF8Encoding $false))

$zip = Join-Path $Dist "release\$folderName.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path (Join-Path $release '*') -DestinationPath $zip
Write-Manifest $zip

Write-Output "Release: $release"
Write-Output "Zip:     $zip ($([math]::Round((Get-Item $zip).Length / 1MB, 1)) MiB, firma $kind)"
