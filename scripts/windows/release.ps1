# Arma un release de nüün para Windows tal como lo bajaría alguien: una carpeta y su .zip con
#   Setup\NuunSetup.exe    el instalador con su runtime (instala con doble clic el paquete de la carpeta de arriba)
#   nuun-<versión>-x64.msix el paquete firmado con el certificado de desarrollo de nu9ve
#   nu9ve-dev.cer          la parte pública de ese certificado: el Setup ofrece confiar en él si Windows no lo conoce
#   LEEME.txt              qué es cada cosa y cómo instalar
#   SHA256SUMS.txt         para comprobar que nada cambió en el camino
# origen: curado scripts/windows-release.ts (el instalador y su SHA-256 al lado).
#
# Uso: powershell -File scripts\windows\release.ps1 [-SkipPackage] [-Revision N]
#   Sin -SkipPackage corre antes package-msix.ps1 -Sign -Setup (motor con cargo --release, cliente y MSIX firmado).
# No publica nada: deja todo en dist\windows\release. Subirlo a GitHub Releases es otro paso, a mano.
param([switch]$SkipPackage, [int]$Revision = 0)
$ErrorActionPreference = 'Stop'
$repo = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$dist = Join-Path $repo 'dist\windows'
# rustup deja cargo en ~\.cargo\bin, que una terminal nueva no siempre tiene en el PATH.
$cargoBin = Join-Path $env:USERPROFILE '.cargo\bin'
if ((Test-Path $cargoBin) -and -not (Get-Command cargo -ErrorAction SilentlyContinue)) { $env:PATH = "$cargoBin;$env:PATH" }

if (-not $SkipPackage) {
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'package-msix.ps1'), '-Sign', '-Setup')
    if ($Revision -gt 0) { $arguments += @('-Revision', $Revision) }
    & powershell @arguments
    if ($LASTEXITCODE -ne 0) { throw 'package-msix.ps1 falló' }
}

$msix = Get-ChildItem $dist -Filter 'nuun-*-x64.msix' | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
if (-not $msix) { throw "No hay ningún nuun-*-x64.msix en ${dist}: corre sin -SkipPackage." }
$certificate = Join-Path $dist 'nu9ve-dev.cer'
if (-not (Test-Path $certificate)) { throw 'Falta dist\windows\nu9ve-dev.cer: el paquete no se firmó (package-msix.ps1 -Sign).' }
$version = $msix.BaseName -replace '^nuun-', '' -replace '-x64$', ''
$name = "nuun-$version-windows-x64"
$release = Join-Path $dist "release\$name"
if (Test-Path $release) { Remove-Item -Recurse -Force $release }
New-Item -ItemType Directory -Force -Path $release | Out-Null

# The Setup with its runtime in its own folder (WinUI does not publish it as one file); it finds the package one
# folder up, so the top of the release shows only what a person needs.
$setupFolder = Join-Path $dist 'setup'
if (-not (Test-Path (Join-Path $setupFolder 'NuunSetup.exe'))) { throw 'Falta dist\windows\setup\NuunSetup.exe: corre sin -SkipPackage (package-msix.ps1 -Setup).' }
Copy-Item -Recurse $setupFolder (Join-Path $release 'Setup')
Get-ChildItem (Join-Path $release 'Setup') -Recurse -Filter '*.pdb' | Remove-Item
$setupNote = 'Setup\NuunSetup.exe'
Copy-Item $msix.FullName $release
Copy-Item $certificate $release

$readme = @"
nüün $version para Windows (x64)

Cómo instalar
  1. Abre $setupNote (doble clic). Encuentra solo el paquete que está en esta carpeta.
  2. Instalar. Si Windows todavía no conoce el certificado de nu9ve, el instalador te lo dice y ofrece
     «Confiar en nu9ve e instalar»: Windows pide permiso de administrador una sola vez.
  3. Abrir nüün. Queda en el menú Inicio y se desinstala desde Configuración → Aplicaciones.

Qué hay aquí
  $setupNote   el instalador
  $($msix.Name)   el paquete de la app (también se instala con doble clic, si ya confías en el certificado)
  nu9ve-dev.cer   la parte pública del certificado con que nu9ve firma este paquete
  SHA256SUMS.txt   las sumas para comprobar los archivos (Get-FileHash -Algorithm SHA256)

Tus datos
  %LOCALAPPDATA%\nuun. Desinstalar no borra el catálogo ni tus preferencias.

Es una versión de prueba: el certificado es de desarrollo, no de una autoridad pública, y SmartScreen puede avisar
al abrir el instalador («Más información» → «Ejecutar de todas formas»).

---

nüün $version for Windows (x64)

Open $setupNote, choose Install; if Windows does not know nu9ve's certificate yet, choose «Trust nu9ve and install»
(one administrator prompt). Uninstall from Settings → Apps. Your data stays in %LOCALAPPDATA%\nuun.
This is a test build signed with a development certificate; SmartScreen may warn when the installer opens.
"@
[System.IO.File]::WriteAllText((Join-Path $release 'LEEME.txt'), $readme, (New-Object System.Text.UTF8Encoding $true))

$sums = Get-ChildItem $release -Recurse -File | Where-Object { $_.Name -ne 'SHA256SUMS.txt' } | ForEach-Object {
    $relative = $_.FullName.Substring($release.Length + 1)
    '{0}  {1}' -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(), $relative
}
[System.IO.File]::WriteAllLines((Join-Path $release 'SHA256SUMS.txt'), [string[]]$sums, (New-Object System.Text.UTF8Encoding $false))

$zip = Join-Path $dist "release\$name.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path (Join-Path $release '*') -DestinationPath $zip
$zipHash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -Path "$zip.sha256" -Value "$zipHash  $name.zip" -Encoding ascii

Write-Output "Release: $release"
Write-Output "Zip:     $zip ($([math]::Round((Get-Item $zip).Length / 1MB, 1)) MiB, SHA-256 $zipHash)"
