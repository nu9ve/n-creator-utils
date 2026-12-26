# Arma el release de nüün para Windows tal como lo bajaría alguien, con el script común de la suite: un solo
# NuunSetup-<versión>-windows-x64.exe, su .sha256 y el manifiesto nuun-<versión>-windows.json.
#
# Uso: powershell -NoProfile -File scripts\windows\release.ps1 [-SkipPackage] [-Revision N]
#   Sin -SkipPackage corre antes package-msix.ps1 (motor, cliente, MSIX firmado y Setup).
# No publica nada: deja todo en dist\windows\release. Subirlo es otro paso, a mano.
param([switch]$SkipPackage, [int]$Revision = 0)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
if (-not $SkipPackage) { & (Join-Path $PSScriptRoot 'package-msix.ps1') -Revision $Revision }
Push-Location $repo
try { & 'vendor\nu9ve-core\scripts\windows\release.ps1' -Name nuun -Title 'nüün' -DataFolder '%LOCALAPPDATA%\nuun' } finally { Pop-Location }
