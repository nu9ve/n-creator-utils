# Registra los logos del MSIX en el índice de recursos del paquete (resources.pri). Windows sólo encuentra las
# variantes de un logo (.targetsize-24_altform-unplated, .scale-200…) por ese índice: copiadas en Assets\ y sin
# registrar, la barra de tareas usa el logo simple, más chico y sobre una placa del color de acento
# (nu9ve-icon-v1 §4). El .pri que deja el publish de WinUI sólo trae los recursos que el proyecto declara, y los logos
# se generan al empaquetar.
#
# Toma <Stage>\<Executable>.pri y todos los .png de <Stage>\Assets, y escribe <Stage>\resources.pri con el mismo
# nombre de mapa. Comprueba el resultado: nada de lo que traía el original falta y cada variante quedó registrada. Lo
# usa package-msix.ps1; una app con su propio empaquetado lo llama en lugar de copiar el .pri.
#
# Una app que no es WinUI no trae .pri: con -New el índice se crea desde cero, sólo con los logos, y su mapa se llama como
# el paquete (el Name de <Identity> de <Stage>\AppxManifest.xml). Sin -New, que falte se dice: en una app de WinUI es un
# error del publish.
#
# Uso: powershell -NoProfile -File <core>\scripts\windows\index-assets.ps1 -Stage dist\windows\stage -Executable App [-New]
param(
    [Parameter(Mandatory = $true)][string]$Stage,
    [Parameter(Mandatory = $true)][string]$Executable,
    [switch]$New
)
$ErrorActionPreference = 'Stop'
$Stage = (Resolve-Path $Stage).Path
$source = Join-Path $Stage "$Executable.pri"
$target = Join-Path $Stage 'resources.pri'
if ($New -and (Test-Path $source)) { throw "Ya hay $Executable.pri en ${Stage}: sin -New se conservan sus recursos." }
if (-not $New -and -not (Test-Path $source)) { throw "No hay $Executable.pri en ${Stage}: el publish de WinUI lo genera; sin él la ventana no encuentra sus recursos." }

$kits = 'C:\Program Files (x86)\Windows Kits\10\bin'
$makepri = Get-ChildItem $kits -Directory -Filter '10.*' -ErrorAction SilentlyContinue |
    Sort-Object { [version]$_.Name } -Descending |
    ForEach-Object { Join-Path $_.FullName 'x64\makepri.exe' } |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $makepri) { throw "No encuentro makepri.exe en $kits\10.*\x64. Instala el Windows SDK (10.0.22000 o más nuevo)." }

# «targetsize-24, alternateform-unplated» sin importar el orden ni las mayúsculas.
function Join-Qualifiers([string[]]$List) { return (@($List | Where-Object { $_ } | ForEach-Object { $_.Trim().ToLowerInvariant() }) | Sort-Object) -join ',' }

# El mapa de un .pri, todos sus recursos («uri|calificadores») y, aparte, los archivos de Assets\ («nombre|calificadores»).
function Read-Pri([string]$Path, [string]$Dump) {
    & $makepri dump /if $Path /of $Dump /dt basic /o | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "makepri no pudo leer $Path." }
    [xml]$xml = Get-Content $Dump -Raw -Encoding UTF8
    $entries = New-Object 'System.Collections.Generic.HashSet[string]'
    $assets = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($resource in $xml.SelectNodes('//NamedResource')) {
        $uri = $resource.GetAttribute('uri').ToLowerInvariant()
        $asset = if ($uri -match '^ms-resource://[^/]+/files/assets/([^/]+)$') { $Matches[1] } else { '' }
        foreach ($candidate in $resource.SelectNodes('Candidate')) {
            $qualifiers = $candidate.GetAttribute('qualifiers')
            [void]$entries.Add("$uri|$($qualifiers.ToLowerInvariant())")
            if ($asset) { [void]$assets.Add("$asset|$(Join-Qualifiers $qualifiers.Split(','))") }
        }
    }
    return @{ Map = $xml.SelectSingleNode('//ResourceMap[@primary="true"]').GetAttribute('name'); Entries = $entries; Assets = $assets }
}

$work = Join-Path ([System.IO.Path]::GetTempPath()) ('nu9ve-pri-' + [guid]::NewGuid().ToString('N'))
$root = Join-Path $work 'root'
New-Item -ItemType Directory -Force -Path (Join-Path $root 'Assets') | Out-Null
try {
    if ($New) {
        [xml]$manifest = Get-Content (Join-Path $Stage 'AppxManifest.xml') -Raw -Encoding UTF8
        $before = @{ Map = $manifest.DocumentElement.SelectSingleNode('*[local-name()="Identity"]').GetAttribute('Name'); Entries = @(); Assets = New-Object 'System.Collections.Generic.HashSet[string]' }
        if (-not $before.Map) { throw "El AppxManifest.xml de $Stage no dice el Name de su Identity." }
    } else {
        $before = Read-Pri $source (Join-Path $work 'before.xml')
        Copy-Item $source (Join-Path $root "$Executable.pri")
    }
    # Lo que el .pri de la app ya registra no se registra dos veces: makepri rechaza el duplicado.
    $logos = @(Get-ChildItem (Join-Path $Stage 'Assets') -Filter '*.png' -File -ErrorAction SilentlyContinue)
    $expected = @(foreach ($logo in $logos) {
        $parts = $logo.BaseName.Split('.')
        $qualifiers = if ($parts.Count -gt 1) { Join-Qualifiers ($parts[1] -replace 'altform-', 'alternateform-').Split('_') } else { '' }
        $key = "$($parts[0])$($logo.Extension)".ToLowerInvariant() + "|$qualifiers"
        if (-not $before.Assets.Contains($key)) { Copy-Item $logo.FullName (Join-Path $root 'Assets') }
        $key
    })
    $config = Join-Path $work 'priconfig.xml'
    [System.IO.File]::WriteAllText($config, @'
<?xml version="1.0" encoding="UTF-8"?>
<resources targetOsVersion="10.0.0" majorVersion="1">
  <index root="\" startIndexAt="\">
    <default>
      <qualifier name="Language" value="es-MX"/>
      <qualifier name="Contrast" value="standard"/>
      <qualifier name="Scale" value="200"/>
      <qualifier name="HomeRegion" value="001"/>
      <qualifier name="TargetSize" value="256"/>
      <qualifier name="LayoutDirection" value="LTR"/>
      <qualifier name="Theme" value="dark"/>
      <qualifier name="AlternateForm" value=""/>
      <qualifier name="DXFeatureLevel" value="DX9"/>
      <qualifier name="Configuration" value=""/>
      <qualifier name="DeviceFamily" value="Universal"/>
      <qualifier name="Custom" value=""/>
    </default>
    <indexer-config type="folder" foldernameAsQualifier="false" filenameAsQualifier="true" qualifierDelimiter="."/>
    <indexer-config type="PRI"/>
  </index>
</resources>
'@, (New-Object System.Text.UTF8Encoding $false))
    $made = Join-Path $work 'resources.pri'
    $log = & $makepri new /pr $root /cf $config /in $before.Map /of $made /o
    if ($LASTEXITCODE -ne 0) { throw "makepri no pudo registrar los logos:`n$($log -join "`n")" }

    $after = Read-Pri $made (Join-Path $work 'after.xml')
    if ($after.Map -ne $before.Map) { throw "El índice cambió de nombre: $($before.Map) → $($after.Map)." }
    $lost = @($before.Entries | Where-Object { -not $after.Entries.Contains($_) })
    if ($lost.Count -gt 0) { throw "El índice nuevo perdió $($lost.Count) recursos, como $($lost[0])." }
    $missing = @($expected | Where-Object { -not $after.Assets.Contains($_) })
    if ($missing.Count -gt 0) { throw "Estos logos no quedaron en el índice: $($missing -join '; ')." }
    Copy-Item $made $target -Force
    Write-Output "Índice de recursos: $($logos.Count) logos registrados en resources.pri."
} finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
