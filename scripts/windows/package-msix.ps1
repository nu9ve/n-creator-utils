# Arma el MSIX de nüün para Windows y, si se pide, el Setup con identidad que lo instala.
# origen: nove scripts/windows/package-msix.ps1 (revisión monotónica, manifiesto + resources.pri, makeappx, signtool).
#
# Qué hace, en orden:
#   1. Versión: <Version de native\windows\Directory.Build.props>.<revisión>. La revisión sólo sube: la última queda
#      en dist\windows\last-revision.txt y un -Revision menor o igual se rechaza (Windows no instala encima un
#      paquete con la misma versión o una menor).
#   2. Motor (engine\nuun-engine.exe, cargo --release) y cliente (dotnet publish) en dist\windows\stage.
#   3. Íconos por variante y la marca de la barra (nu9ve-icon-v1 §6): Assets\icons\bender|original\app.ico y
#      bender\mark.png. Los genera aquí el core (`py -3 -I vendor\nu9ve-core\brand\scripts\make-icons.py`, con Pillow,
#      fontTools y resvg-py) en build\icons\nuun; -Icons toma en su lugar los de otra carpeta. Sin ellos el paquete
#      sale igual, con el ícono del ejecutable, y lo avisa.
#   4. Manifiesto (Package\AppxManifest.template.xml): identidad, protocolo nuun://, avisos con activación COM.
#   5. makeappx; con -Sign, firma con el certificado de desarrollo `CN=nu9ve dev (local)` (lo crea en CurrentUser\My
#      si no existe y exporta su parte pública a dist\windows\nu9ve-dev.cer).
#   6. Con -Setup, publica NuunSetup.exe en dist\windows\setup.
# Confiar en el certificado es otro paso, como administrador y una sola vez: scripts\windows\trust-dev-cert.ps1.
#
# Uso: powershell -File scripts\windows\package-msix.ps1 (-NoSign | -Sign) [-Revision N] [-SkipBuild] [-Icons carpeta] [-Setup]
param([int]$Revision = 0, [switch]$SkipBuild, [switch]$NoSign, [switch]$Sign, [string]$Icons = '', [switch]$Setup)
$ErrorActionPreference = 'Stop'
$repo = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$dist = Join-Path $repo 'dist\windows'
$stage = Join-Path $dist 'stage'
$subject = 'CN=nu9ve dev (local)'
if (-not $NoSign -and -not $Sign) { throw 'Elige -NoSign (sólo empaquetar) o -Sign (firmar con el certificado de desarrollo).' }
if ($NoSign -and $Sign) { throw '-NoSign y -Sign juntos no tienen sentido: elige uno.' }
New-Item -ItemType Directory -Force -Path $dist | Out-Null

# The newest Windows SDK that has makeappx (the version folder changes with each SDK).
$kits = 'C:\Program Files (x86)\Windows Kits\10\bin'
$kit = Get-ChildItem $kits -Directory -Filter '10.*' -ErrorAction SilentlyContinue |
    Sort-Object { [version]$_.Name } -Descending |
    ForEach-Object { Join-Path $_.FullName 'x64' } |
    Where-Object { Test-Path (Join-Path $_ 'makeappx.exe') } | Select-Object -First 1
if (-not $kit) { throw "No encuentro makeappx.exe en $kits\10.*\x64. Instala el Windows SDK (10.0.22000 o más nuevo)." }

# 1. Monotonic version.
$counter = Join-Path $dist 'last-revision.txt'
$last = if (Test-Path $counter) { [int](Get-Content $counter | Select-Object -First 1) } else { 0 }
if ($Revision -le 0) { $Revision = $last + 1 }
elseif ($Revision -le $last) { throw "La revisión $Revision no sube: la última fue $last. Windows no instala encima la misma versión ni una menor." }
if ($Revision -gt 65535) { throw "La revisión $Revision pasa de 65535, el máximo de una parte de la versión del paquete." }
[xml]$props = Get-Content (Join-Path $repo 'native\windows\Directory.Build.props')
$base = ($props.Project.PropertyGroup | Where-Object { $_.Version } | Select-Object -First 1).Version
if ($base -notmatch '^\d+\.\d+\.\d+$') { throw "La Version de Directory.Build.props («$base») debe tener tres números (x.y.z)." }
$version = "$base.$Revision"
Write-Output "nüün $version"

# 2-3. Engine, client and the icons of each variant.
$generate = $Icons -eq ''
if ($generate) { $Icons = Join-Path $repo 'build\icons\nuun' }
if (-not $SkipBuild) {
    if ($generate -and (Get-Command py -ErrorAction SilentlyContinue)) {
        py -3 -I (Join-Path $repo 'vendor\nu9ve-core\brand\scripts\make-icons.py') nuun --out (Join-Path $repo 'build\icons')
        if ($LASTEXITCODE -ne 0) { Write-Warning 'El generador de íconos falló: el paquete lleva los que haya en build\icons\nuun.' }
    }
    if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
    # Rust engine first, so the publish bundles engine\nuun-engine.exe. Without cargo the package is the maqueta.
    if (Get-Command cargo -ErrorAction SilentlyContinue) {
        Push-Location (Join-Path $repo 'engine')
        try { cargo build --release --offline; if ($LASTEXITCODE -ne 0) { throw 'cargo build falló' } } finally { Pop-Location }
    } else {
        Write-Warning 'Sin cargo: el paquete sale sin motor y la ventana abre la maqueta.'
    }
    dotnet publish (Join-Path $repo 'native\windows\Nuun\Nuun.csproj') -c Release -r win-x64 -o $stage `
        -p:FileVersion=$version -p:InformationalVersion=$version "-p:NuunIcons=$Icons"
    if ($LASTEXITCODE -ne 0) { throw 'dotnet publish falló' }
}
if (-not (Test-Path (Join-Path $stage 'Nuun.exe'))) { throw "No hay Nuun.exe en ${stage}: corre sin -SkipBuild." }
if (-not (Test-Path (Join-Path $stage 'engine\nuun-engine.exe'))) { Write-Warning 'El paquete no lleva engine\nuun-engine.exe: abrirá la maqueta.' }
foreach ($variant in 'bender', 'original') {
    if (-not (Test-Path (Join-Path $stage "Assets\icons\$variant\app.ico"))) {
        Write-Warning ("Falta Assets\icons\$variant\app.ico: la ventana y el área de notificación usan el ícono del ejecutable. " +
            'Instala Python 3 con Pillow, fontTools y resvg-py (py -3 -m pip install Pillow fontTools resvg-py) y vuelve a ' +
            'empaquetar, o pasa con -Icons la carpeta de otra máquina.')
    }
}

# 4. Manifest and resources.
$manifest = (Get-Content (Join-Path $repo 'native\windows\Package\AppxManifest.template.xml') -Raw -Encoding UTF8).
    Replace('{{VERSION}}', $version).Replace('{{PUBLISHER}}', $subject)
if ($manifest -match '\{\{') { throw 'El manifiesto todavía tiene marcadores {{…}} sin llenar.' }
[System.IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'), $manifest, (New-Object System.Text.UTF8Encoding $false))
$pri = Join-Path $stage 'Nuun.pri'
if (Test-Path $pri) { Copy-Item $pri (Join-Path $stage 'resources.pri') -Force }
else { throw "No hay Nuun.pri en ${stage}: el publish de WinUI lo genera; sin él la ventana no encuentra sus recursos." }

# 5. Pack (and sign).
$msix = Join-Path $dist "nuun-$version-x64.msix"
& (Join-Path $kit 'makeappx.exe') pack /o /d $stage /p $msix /nv | Select-Object -Last 2
if ($LASTEXITCODE -ne 0) { throw 'makeappx falló' }
Set-Content -Path $counter -Value $Revision

if ($Sign) {
    $cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object { $_.Subject -eq $subject -and $_.NotAfter -gt (Get-Date) } |
        Sort-Object NotAfter -Descending | Select-Object -First 1
    if (-not $cert) {
        $cert = New-SelfSignedCertificate -Type Custom -Subject $subject -KeyUsage DigitalSignature `
            -FriendlyName 'nu9ve development package signing' -CertStoreLocation Cert:\CurrentUser\My `
            -NotAfter (Get-Date).AddYears(2) -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
        Write-Output "Certificado de desarrollo creado: $($cert.Thumbprint)"
    }
    Export-Certificate -Cert $cert -FilePath (Join-Path $dist 'nu9ve-dev.cer') | Out-Null
    & (Join-Path $kit 'signtool.exe') sign /fd SHA256 /sha1 $cert.Thumbprint /s My $msix | Select-Object -Last 1
    if ($LASTEXITCODE -ne 0) { throw 'signtool falló' }
}
Write-Output $msix

# 6. The Setup that installs it (optional; the MSIX also installs with a double click or Add-AppxPackage).
$setupExe = Join-Path $dist 'setup\NuunSetup.exe'
if ($Setup) {
    dotnet publish (Join-Path $repo 'native\windows\Nuun.Setup\Nuun.Setup.csproj') -c Release -r win-x64 -o (Join-Path $dist 'setup') `
        -p:FileVersion=$version -p:InformationalVersion=$version
    if ($LASTEXITCODE -ne 0) { throw 'dotnet publish del Setup falló' }
}
if ($Sign) {
    Write-Output 'Si Windows aún no confía en el certificado (una vez, como administrador): powershell -File scripts\windows\trust-dev-cert.ps1'
} else {
    Write-Output 'Sin firma: sirve para validar el manifiesto. Para instalar, vuelve a empaquetar con -Sign.'
}
if (Test-Path $setupExe) { Write-Output "Setup: `"$setupExe`" --package `"$msix`"" }
else { Write-Output "Setup: empaqueta con -Setup y abre dist\windows\setup\NuunSetup.exe --package `"$msix`"" }
