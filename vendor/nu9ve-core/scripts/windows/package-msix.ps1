# Arma el MSIX por usuario de una app de la suite (windows-app-v1 §9) y, si se pide, su Setup con identidad. Lo usa
# el script propio de cada app, que sólo pasa sus rutas y su nombre; aquí no hay nombre de ninguna app.
#
# Qué hace, en orden:
#   1. Versión: <Version de -VersionFile (x.y.z)>.<revisión>, o -Version x.y.z. La revisión sólo sube: la última queda
#      en <Dist>\last-revision.txt y un -Revision menor o igual se rechaza (Windows no instala encima la misma versión
#      ni una menor). Con -Identity (el Name de <Identity> del manifiesto) mira además la versión instalada de ese
#      paquete (Get-AppxPackage, sólo lectura): si es la misma base con una revisión que el contador no conoce (dist se
#      borró, o se empaquetó en otra carpeta), sigue desde ella; si es una base más nueva, avisa.
#   2. La app en <Dist>\stage: dotnet publish de -Project (Release, win-x64, autocontenido como lo declara la app), o una
#      copia de -Built, la carpeta de una app que construyó otra herramienta (Tauri, por ejemplo). Va entera al paquete:
#      sólo debe tener lo que la app necesita, no la carpeta de trabajo del compilador.
#   3. Lo que va junto al ejecutable: -Include «origen=destino» (el motor, una DLL), -Assets (logos del MSIX que deja
#      make-icons.ps1) en Assets\ y -Icons (<variante>\app.ico de nu9ve-icon-v1 §6) en Assets\icons\<variante>\. Lo que
#      falta se avisa; el paquete sale igual.
#   4. Manifiesto: -Manifest con {{VERSION}} y {{PUBLISHER}} llenos; <Executable>.pri pasa a resources.pri con los
#      logos de Assets\ registrados (index-assets.ps1); una app de -Built sin .pri recibe uno nuevo. Cada
#      Assets\… que nombra el manifiesto debe estar en stage (tal cual o con calificador, .scale-200, .targetsize-24…):
#      si falta alguno se detiene y dice cuáles, antes de que makeappx lo rechace con un error opaco.
#   5. makeappx: <Dist>\<Name>-<versión>-x64.msix con -Sign, <Dist>\unsigned\… con -NoSign, para que nada que tome
#      el paquete más nuevo de <Dist> (el Setup, release.ps1) tome uno sin firmar. Con -Sign firma con el certificado de desarrollo de la suite (`CN=nu9ve dev (local)`): lo crea en
#      CurrentUser\My si no existe y exporta su parte pública a <Dist>\nu9ve-dev.cer.
#   6. Con -SetupProject publica el Setup en <Dist>\setup. Si su proyecto importa Nu9ve.Stage\SetupPayload.targets, con
#      -Sign sale un solo .exe que lleva pegado al final el paquete, y dentro su SHA-256 y, con un certificado de desarrollo, su parte
#      pública. Si no lo importa, sale una carpeta que instala el paquete que tenga al lado.
# Confiar en el certificado es otro paso, como administrador y una sola vez por equipo: trust-dev-cert.ps1.
#
# Uso (desde la raíz de la app, normalmente a través de su propio script):
#   powershell -NoProfile -File <core>\scripts\windows\package-msix.ps1 -Name app -Executable App `
#     -Project apps\windows\App\App.csproj -Manifest apps\windows\Package\AppxManifest.template.xml `
#     -VersionFile apps\windows\Directory.Build.props (-NoSign | -Sign) [-Identity org.app] [-Revision N] [-SkipBuild] `
#     [-Include 'engine\target\release\x.dll=x.dll'] [-Assets build\icons\app\bender\msix] [-Icons build\icons\app] `
#     [-SetupProject apps\windows\App.Setup\App.Setup.csproj] [-Publish '-p:Algo=1']
#   Una app que no es de .NET: -Built <carpeta con App.exe> en lugar de -Project.
param(
    [Parameter(Mandatory = $true)][string]$Name,
    [Parameter(Mandatory = $true)][string]$Executable,
    [string]$Project = '',
    [string]$Built = '',
    [Parameter(Mandatory = $true)][string]$Manifest,
    [string]$VersionFile = '',
    [string]$Version = '',
    [int]$Revision = 0,
    [string]$Identity = '',
    [switch]$SkipBuild,
    [switch]$NoSign,
    [switch]$Sign,
    [string[]]$Include = @(),
    [string]$Assets = '',
    [string]$Icons = '',
    [string]$SetupProject = '',
    [string[]]$Publish = @(),
    [string]$Dist = (Join-Path (Get-Location) 'dist\windows'),
    [string]$Subject = 'CN=nu9ve dev (local)'
)
$ErrorActionPreference = 'Stop'
if (-not $NoSign -and -not $Sign) { throw 'Elige -NoSign (sólo empaquetar y validar el manifiesto) o -Sign (firmar con el certificado de desarrollo).' }
if ($NoSign -and $Sign) { throw '-NoSign y -Sign juntos no tienen sentido: elige uno.' }
if (($Project -eq '') -eq ($Built -eq '')) { throw 'Pasa -Project (una app de .NET) o -Built (la carpeta de una ya construida), y sólo uno.' }
New-Item -ItemType Directory -Force -Path $Dist | Out-Null
$Dist = (Resolve-Path $Dist).Path
$stage = Join-Path $Dist 'stage'

# The newest Windows SDK that has makeappx (its version folder changes with each SDK).
$kits = 'C:\Program Files (x86)\Windows Kits\10\bin'
$kit = Get-ChildItem $kits -Directory -Filter '10.*' -ErrorAction SilentlyContinue |
    Sort-Object { [version]$_.Name } -Descending |
    ForEach-Object { Join-Path $_.FullName 'x64' } |
    Where-Object { Test-Path (Join-Path $_ 'makeappx.exe') } | Select-Object -First 1
if (-not $kit) { throw "No encuentro makeappx.exe en $kits\10.*\x64. Instala el Windows SDK (10.0.22000 o más nuevo)." }

# 1. Monotonic version.
if ($Version -eq '') {
    if ($VersionFile -eq '' -or -not (Test-Path $VersionFile)) { throw 'Pasa -Version x.y.z o -VersionFile con un <Version>x.y.z</Version>.' }
    [xml]$props = Get-Content $VersionFile -Encoding UTF8
    $Version = @($props.Project.PropertyGroup | Where-Object { $_.Version } | Select-Object -First 1)[0].Version
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "La versión base («$Version») debe tener tres números (x.y.z)." }
$counter = Join-Path $Dist 'last-revision.txt'
$last = if (Test-Path $counter) { [int](Get-Content $counter | Select-Object -First 1) } else { 0 }

# The installed package of this identity, read only: a revision the counter does not know raises the floor.
function Get-InstalledFloor([string]$Base, [int]$Last) {
    if ($Identity -eq '') { return $Last }
    try {
        $installed = @(Get-AppxPackage -Name $Identity) | Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1
    } catch {
        Write-Warning "No pude leer los paquetes instalados ($($_.Exception.Message)): la revisión sale del contador ($Last)."
        return $Last
    }
    if (-not $installed) { return $Last }
    $have = [version]$installed.Version
    $haveBase = New-Object Version $have.Major, $have.Minor, $have.Build
    $want = [version]$Base
    if ($haveBase -gt $want) {
        Write-Warning "Está instalada la $($installed.Version) de $Identity, más nueva que $Base. Windows no instala una versión menor encima: desinstálala antes de instalar este paquete."
        return $Last
    }
    if ($haveBase -eq $want -and $have.Revision -gt $Last) {
        # Write-Host: what a function writes to the output is part of what it returns.
        Write-Host "Instalada la $($installed.Version) y el contador decía ${Last}: la revisión sigue en $($have.Revision + 1)."
        return $have.Revision
    }
    return $Last
}

$last = Get-InstalledFloor $Version $last
if ($Revision -le 0) { $Revision = $last + 1 }
elseif ($Revision -le $last) { throw "La revisión $Revision no sube: la última fue $last (contador o paquete instalado). Windows no instala encima la misma versión ni una menor." }
if ($Revision -gt 65535) { throw "La revisión $Revision pasa de 65535, el máximo de una parte de la versión del paquete." }
$full = "$Version.$Revision"
Write-Output "$Name $full"

# 2. Client.
if (-not $SkipBuild) {
    if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
    if ($Built -ne '') {
        if (-not (Test-Path (Join-Path $Built "$Executable.exe"))) { throw "No hay $Executable.exe en -Built (${Built})." }
        $from = (Resolve-Path $Built).Path.TrimEnd('\')
        if ("$stage\".StartsWith("$from\", [StringComparison]::OrdinalIgnoreCase)) { throw "-Dist queda dentro de -Built (${from}): el paquete se llevaría su propia salida." }
        if ((Test-Path (Join-Path $from 'resources.pri')) -and -not (Test-Path (Join-Path $from "$Executable.pri"))) {
            throw "$from trae resources.pri: llámalo $Executable.pri para que el índice nuevo conserve sus recursos."
        }
        Copy-Item -LiteralPath $from -Destination $stage -Recurse -Force
    } else {
        $arguments = @('publish', $Project, '-c', 'Release', '-r', 'win-x64', '-o', $stage, "-p:FileVersion=$full", "-p:InformationalVersion=$full") + $Publish
        & dotnet @arguments
        if ($LASTEXITCODE -ne 0) { throw 'dotnet publish falló' }
    }
}
if (-not (Test-Path (Join-Path $stage "$Executable.exe"))) { throw "No hay $Executable.exe en ${stage}: corre sin -SkipBuild." }

# 3. What goes beside the executable.
foreach ($pair in $Include) {
    $from, $to = $pair -split '=', 2
    if (-not $to) { throw "-Include espera «origen=destino» («$pair»)." }
    $target = Join-Path $stage $to
    if (Test-Path $from) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
        Copy-Item $from $target -Force
    } else {
        Write-Warning "Falta ${from}: el paquete sale sin $to."
    }
}
if ($Assets -ne '') {
    if (Test-Path $Assets) {
        New-Item -ItemType Directory -Force -Path (Join-Path $stage 'Assets') | Out-Null
        Get-ChildItem $Assets -Filter '*.png' | Copy-Item -Destination (Join-Path $stage 'Assets') -Force
    } else { Write-Warning "Falta ${Assets}: el MSIX no tendrá sus logos (make-icons.ps1)." }
}
if ($Icons -ne '') {
    foreach ($variant in 'bender', 'original') {
        $ico = Join-Path $Icons "$variant\app.ico"
        if (Test-Path $ico) {
            $folder = Join-Path $stage "Assets\icons\$variant"
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            Copy-Item $ico (Join-Path $folder 'app.ico') -Force
        } else {
            Write-Warning "Falta ${ico}: la ventana usa el ícono del ejecutable con la variante $variant (nu9ve-icon-v1 §6)."
        }
    }
}

# 4. Manifest and resources.
$text = (Get-Content $Manifest -Raw -Encoding UTF8).Replace('{{VERSION}}', $full).Replace('{{PUBLISHER}}', $Subject)
if ($text -match '\{\{') { throw 'El manifiesto todavía tiene marcadores {{…}} sin llenar.' }
[System.IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'), $text, (New-Object System.Text.UTF8Encoding $false))
# Los logos con sus variantes, en el índice de recursos: sin eso la barra de tareas les pone una placa.
& (Join-Path $PSScriptRoot 'index-assets.ps1') -Stage $stage -Executable $Executable -New:($Built -ne '' -and -not (Test-Path (Join-Path $stage "$Executable.pri")))

# Every Assets\… the manifest names, present in stage: as is, or with a resource qualifier (Name.scale-200.png,
# Name.targetsize-24_altform-unplated.png) that Windows resolves from the plain name.
# Attributes (Square44x44Logo="Assets\…") and elements (<Logo>Assets\…</Logo>) alike.
$named = [regex]::Matches($text, '[">](Assets\\[^"<]+)["<]') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
$missing = @(foreach ($asset in $named) {
    $path = Join-Path $stage $asset
    if (Test-Path -LiteralPath $path) { continue }
    $folder = Split-Path -Parent $path
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($path)
    $extension = [System.IO.Path]::GetExtension($path)
    $qualified = (Test-Path $folder) -and @(Get-ChildItem -LiteralPath $folder -File |
        Where-Object { $_.Name.StartsWith("$stem.") -and $_.Extension -eq $extension }).Count -gt 0
    if (-not $qualified) { $asset }
})
if ($missing.Count -gt 0) {
    throw ("El manifiesto pide archivos que no están en el paquete: $($missing -join ', '). " +
        'Los logos salen de make-icons.ps1 -App (o -Source) y se pasan con -Assets; sin ellos makeappx rechaza el paquete.')
}

# 5. Pack (and sign).
# Unsigned packages go to their own folder: nothing that takes the newest package of <Dist> may take one of them.
$out = if ($Sign) { $Dist } else { Join-Path $Dist 'unsigned' }
New-Item -ItemType Directory -Force -Path $out | Out-Null
$msix = Join-Path $out "$Name-$full-x64.msix"
& (Join-Path $kit 'makeappx.exe') pack /o /d $stage /p $msix /nv | Select-Object -Last 2
if ($LASTEXITCODE -ne 0) { throw 'makeappx falló' }
Set-Content -Path $counter -Value $Revision

if ($Sign) {
    $cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object { $_.Subject -eq $Subject -and $_.NotAfter -gt (Get-Date) } |
        Sort-Object NotAfter -Descending | Select-Object -First 1
    if (-not $cert) {
        $cert = New-SelfSignedCertificate -Type Custom -Subject $Subject -KeyUsage DigitalSignature `
            -FriendlyName 'nu9ve development package signing' -CertStoreLocation Cert:\CurrentUser\My `
            -NotAfter (Get-Date).AddYears(2) -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
        Write-Output "Certificado de desarrollo creado: $($cert.Thumbprint)"
    }
    Export-Certificate -Cert $cert -FilePath (Join-Path $Dist 'nu9ve-dev.cer') | Out-Null
    & (Join-Path $kit 'signtool.exe') sign /fd SHA256 /sha1 $cert.Thumbprint /s My $msix | Select-Object -Last 1
    if ($LASTEXITCODE -ne 0) { throw 'signtool falló' }
}
Write-Output $msix

# 6. The Setup that installs it (optional: the MSIX also installs with a double click once the certificate is trusted).
if ($SetupProject -ne '') {
    $setup = Join-Path $Dist 'setup'
    if (Test-Path $setup) { Remove-Item -Recurse -Force $setup }
    $arguments = @('publish', $SetupProject, '-c', 'Release', '-r', 'win-x64', '-o', $setup, "-p:Version=$Version", "-p:FileVersion=$full", "-p:InformationalVersion=$full")
    # An unsigned package never goes inside: Windows would not install it.
    $carries = $Sign -and "$(& dotnet msbuild $SetupProject -getProperty:Nu9veSetupPayload)".Trim() -eq 'true'
    if ($carries) {
        $arguments += @("-p:Nu9veSetupPackage=$msix", "-p:Nu9veSetupPackageSha256=$((Get-FileHash $msix -Algorithm SHA256).Hash)")
        # One that signed itself is for development: Windows does not know it and the Setup has to be able to offer it.
        if ($cert.Subject -eq $cert.Issuer) {
            $public = Join-Path $Dist 'nu9ve-dev.cer'
            $arguments += @("-p:Nu9veSetupCertificate=$public", "-p:Nu9veSetupCertificateSha256=$((Get-FileHash $public -Algorithm SHA256).Hash)")
        }
    }
    & dotnet @arguments
    if ($LASTEXITCODE -ne 0) { throw 'dotnet publish del Setup falló' }
    $setupExe = Get-ChildItem $setup -Filter '*Setup.exe' | Select-Object -First 1
    if ($carries) {
        Get-ChildItem $setup -Filter '*.pdb' | Remove-Item
        $loose = @(Get-ChildItem $setup | Where-Object { -not $setupExe -or $_.Name -ne $setupExe.Name })
        if (-not $setupExe -or $loose.Count -gt 0) { throw "El Setup no quedó en un solo archivo *Setup.exe; en $setup hay: $((Get-ChildItem $setup | ForEach-Object { $_.Name }) -join ', ')" }
    }
    if ($carries) {
        # The package goes at the end of the .exe, before the signature, as SetupPayload.cs reads it: up to 7 zeros so
        # the total is a multiple of 8 (signing then adds nothing in between), the package, its length and the mark.
        $whole = [System.IO.File]::Open($setupExe.FullName, 'Append', 'Write')
        try {
            $inside = [System.IO.File]::OpenRead($msix)
            try {
                $whole.Write((New-Object byte[] 8), 0, (8 - ($whole.Position + $inside.Length) % 8) % 8)
                $inside.CopyTo($whole, 1MB)
                $length = [System.BitConverter]::GetBytes([long]$inside.Length)
            } finally { $inside.Dispose() }
            $whole.Write($length, 0, 8)
            $whole.Write([System.Text.Encoding]::ASCII.GetBytes('nu9ve-setup-msix'), 0, 16)
        } finally { $whole.Dispose() }
    }
    if ($Sign) {
        if ($setupExe) {
            & (Join-Path $kit 'signtool.exe') sign /fd SHA256 /sha1 $cert.Thumbprint /s My $setupExe.FullName | Select-Object -Last 1
            if ($LASTEXITCODE -ne 0) { throw 'signtool falló con el Setup' }
            Write-Output "$($setupExe.FullName) ($([math]::Round((Get-Item $setupExe.FullName).Length / 1MB)) MiB$(if ($carries) { ', con el paquete dentro' }))"
        }
    }
}
if ($Sign) { Write-Output 'Si Windows aún no confía en el certificado (una vez por equipo, como administrador): trust-dev-cert.ps1' }
else { Write-Output "Sin firma, en ${out}: sirve para validar el manifiesto. Para instalar, vuelve a empaquetar con -Sign." }
