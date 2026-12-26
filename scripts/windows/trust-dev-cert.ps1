# Confía el certificado de desarrollo de la suite para instalar el MSIX de nüün: el script común
# (vendor\nu9ve-core\scripts\windows\trust-dev-cert.ps1), corrido desde la raíz del repo. Hace falta una vez por equipo y como
# administrador; NuunSetup.exe lo ofrece solo.
# Uso (PowerShell como administrador): powershell -NoProfile -File scripts\windows\trust-dev-cert.ps1 [-Certificate ruta.cer] [-Remove]
param([string]$Certificate = '', [switch]$Remove)
if ($Certificate -ne '') { $Certificate = (Resolve-Path $Certificate).Path }
Push-Location (Resolve-Path (Join-Path $PSScriptRoot '..\..'))
try { & 'vendor\nu9ve-core\scripts\windows\trust-dev-cert.ps1' -Certificate $Certificate -Remove:$Remove } finally { Pop-Location }
