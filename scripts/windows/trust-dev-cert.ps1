# Confía el certificado de desarrollo `CN=nu9ve dev (local)` en LocalMachine\TrustedPeople, para instalar el MSIX
# firmado por package-msix.ps1 -Sign. Pide administrador: escribir en LocalMachine lo necesita, y el script lo dice
# en vez de intentarlo a medias. No crea certificados (eso es -Sign) ni toca CurrentUser\My.
# Uso (PowerShell como administrador): powershell -File scripts\windows\trust-dev-cert.ps1 [-Certificate ruta.cer] [-Remove]
param([string]$Certificate = '', [switch]$Remove)
$ErrorActionPreference = 'Stop'
$repo = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$subject = 'CN=nu9ve dev (local)'
$store = 'Cert:\LocalMachine\TrustedPeople'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Error ("Este paso necesita administrador: escribe en $store. " +
        'Abre PowerShell con «Ejecutar como administrador» y vuelve a correr este script. No se cambió nada.')
    exit 1
}

if ($Remove) {
    $found = @(Get-ChildItem $store | Where-Object { $_.Subject -eq $subject })
    if ($found.Count -eq 0) { Write-Output "No hay certificados $subject en $store."; exit 0 }
    foreach ($cert in $found) {
        Remove-Item -Path (Join-Path $store $cert.Thumbprint)
        Write-Output "Quitado $($cert.Thumbprint) de $store."
    }
    exit 0
}

# The public part only: the .cer exported by -Sign, or the newest valid one in CurrentUser\My.
if ($Certificate -eq '') { $Certificate = Join-Path $repo 'dist\windows\nu9ve-dev.cer' }
if (Test-Path $Certificate) {
    $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2((Resolve-Path $Certificate).Path)
} else {
    $cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object { $_.Subject -eq $subject -and $_.NotAfter -gt (Get-Date) } |
        Sort-Object NotAfter -Descending | Select-Object -First 1
    if (-not $cert) {
        Write-Error ("No encuentro el certificado ${subject}: ni $Certificate ni en CurrentUser\My. " +
            'Créalo primero con scripts\windows\package-msix.ps1 -Sign.')
        exit 1
    }
}
if ($cert.Subject -ne $subject) {
    Write-Error "El certificado es de «$($cert.Subject)», no de $subject. No se cambió nada."
    exit 1
}
if ($cert.NotAfter -le (Get-Date)) {
    Write-Error "El certificado $($cert.Thumbprint) venció el $($cert.NotAfter). Crea otro con package-msix.ps1 -Sign."
    exit 1
}

if (Test-Path (Join-Path $store $cert.Thumbprint)) {
    Write-Output "Ya es de confianza: $($cert.Thumbprint) en $store (vence $($cert.NotAfter.ToString('yyyy-MM-dd')))."
    exit 0
}
$target = New-Object Security.Cryptography.X509Certificates.X509Store('TrustedPeople', 'LocalMachine')
$target.Open('ReadWrite')
try { $target.Add($cert) } finally { $target.Close() }
Write-Output "Confiado $($cert.Thumbprint) en $store (vence $($cert.NotAfter.ToString('yyyy-MM-dd')))."
Write-Output 'Para quitarlo: powershell -File scripts\windows\trust-dev-cert.ps1 -Remove (como administrador).'
