# Los íconos de Windows de una app (nu9ve-icon-v1 §4 y §6), de dos maneras:
#
#   -App <clave> -Out <carpeta>: corre el generador de la suite (brand/scripts/make-icons.py, junto a este script en el
#     core o en su copia fijada) con `py -3 -I`. Deja en <carpeta>\<clave>\<variante>\ icon-1024.png, app.ico y lo
#     demás de §4 que no es de la Mac, y los logos del MSIX en <carpeta>\<clave>\bender\msix\. Necesita Python 3 con
#     Pillow, fontTools y resvg-py (`py -3 -m pip install Pillow fontTools resvg-py`); las fuentes se bajan la primera
#     vez a %LOCALAPPDATA%\nu9ve\brand-fonts. Es lo que usa el paso de empaquetado.
#   -Source <png> -Out <carpeta>: desde un PNG cuadrado grande (otro arte, o la salida copiada de una Mac), con
#     System.Drawing: un app.ico de varias resoluciones (entradas PNG) y los mismos logos del MSIX, en <carpeta>.
#     Si en la carpeta del PNG ya hay un app.ico del generador, -KeepIco lo usa tal cual en vez de rehacerlo.
#     Con -MacTile, el PNG es un icon-1024.png de la suite: se recorta a su loseta, sin el margen ni la sombra que macOS
#     reserva y Windows no (nu9ve-icon-v1 §4). Sin eso, el ícono se ve más chico que los demás en la barra de tareas.
#
# Determinista y sin arte binario guardado: lo generado va a una carpeta fuera de git.
#
# Uso:
#   powershell -NoProfile -File scripts\windows\make-icons.ps1 -App app -Out build\icons
#   powershell -NoProfile -File scripts\windows\make-icons.ps1 -Source build\icons\app\bender\icon-1024.png -MacTile -Out build\icons\app\windows
#   ... -Background '#0B0F12'   (fondo de la loseta ancha y la pantalla de inicio; transparente por omisión)
[CmdletBinding(DefaultParameterSetName = 'Source')]
param(
    [Parameter(Mandatory = $true, ParameterSetName = 'App')][string]$App,
    [Parameter(Mandatory = $true, ParameterSetName = 'Source')][string]$Source,
    [Parameter(Mandatory = $true)][string]$Out,
    [string]$Background = '',
    [Parameter(ParameterSetName = 'Source')][switch]$KeepIco,
    [Parameter(ParameterSetName = 'Source')][switch]$MacTile
)
$ErrorActionPreference = 'Stop'

if ($PSCmdlet.ParameterSetName -eq 'App') {
    $generator = Join-Path $PSScriptRoot '..\..\brand\scripts\make-icons.py'
    if (-not (Test-Path $generator)) { throw "No encuentro el generador en $generator (¿falta brand/scripts en la copia fijada?)." }
    # py -3 es el lanzador de Python en Windows; sin él, el python del PATH. -I: sin el directorio actual ni
    # variables PYTHON* en sys.path, como pide nu9ve-icon-v1 §4.
    $python = @(if (Get-Command py -ErrorAction SilentlyContinue) { 'py', '-3' }
        elseif (Get-Command python -ErrorAction SilentlyContinue) { 'python' }
        else { throw 'No hay Python 3 (ni py ni python en el PATH). Instálalo y añade Pillow, fontTools y resvg-py con pip.' })
    # Ruta absoluta: el generador no sabe de la ubicación de PowerShell.
    $Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
    $arguments = @($python | Select-Object -Skip 1) + @('-I', (Resolve-Path $generator).Path, $App, '--out', $Out)
    if ($Background -ne '') { $arguments += @('--tile-background', $Background) }
    & $python[0] @arguments
    if ($LASTEXITCODE -ne 0) { throw "make-icons.py falló con $App (código $LASTEXITCODE)." }
    $msix = Join-Path $Out "$App\bender\msix"
    if (-not (Test-Path (Join-Path $msix 'Square44x44Logo.png'))) { throw "make-icons.py no dejó los logos del MSIX en $msix." }
    Write-Output "Íconos de $App en $(Join-Path $Out $App); logos del MSIX en $msix"
    return
}

Add-Type -AssemblyName System.Drawing
if (-not (Test-Path $Source)) { throw "No existe $Source. Genera los íconos de la suite (brand/scripts/make-icons.py) o pasa otro PNG." }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$original = [System.Drawing.Image]::FromFile((Resolve-Path $Source).Path)
if ($original.Width -ne $original.Height) { $original.Dispose(); throw "$Source no es cuadrado ($($original.Width)×$($original.Height))." }

if ($MacTile) {
    # La loseta de macOS: 824 sobre 1024, con margen 100 y radio 186.
    $unit = $original.Width / 1024.0; $side = [int][Math]::Round(824 * $unit); $corner = [single](372 * $unit)
    $tile = New-Object System.Drawing.Bitmap $side, $side, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $crop = New-Object System.Drawing.Bitmap $side, $side, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($crop)
    $from = New-Object System.Drawing.RectangleF ([single](100 * $unit)), ([single](100 * $unit)), ([single](824 * $unit)), ([single](824 * $unit))
    $g.DrawImage($original, (New-Object System.Drawing.RectangleF 0, 0, $side, $side), $from, [System.Drawing.GraphicsUnit]::Pixel)
    $g.Dispose()
    $shape = New-Object System.Drawing.Drawing2D.GraphicsPath
    $far = [single]($side - $corner)
    $shape.AddArc(0, 0, $corner, $corner, 180, 90); $shape.AddArc($far, 0, $corner, $corner, 270, 90)
    $shape.AddArc($far, $far, $corner, $corner, 0, 90); $shape.AddArc(0, $far, $corner, $corner, 90, 90); $shape.CloseFigure()
    $brush = New-Object System.Drawing.TextureBrush $crop
    $g = [System.Drawing.Graphics]::FromImage($tile); $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $g.FillPath($brush, $shape)
    $g.Dispose(); $brush.Dispose(); $shape.Dispose(); $crop.Dispose(); $original.Dispose()
    $original = $tile
}

function New-Scaled([int]$Size) {
    $bmp = New-Object System.Drawing.Bitmap $Size, $Size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $g.CompositingQuality = 'HighQuality'
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.DrawImage($original, 0, 0, $Size, $Size)
    $g.Dispose()
    return $bmp
}

function Save-Png($bmp, [string]$Path) { $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose() }

function Save-Wide([int]$W, [int]$H, [string]$Path) {
    $bmp = New-Object System.Drawing.Bitmap $W, $H, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'
    if ($Background -ne '') { $g.Clear([System.Drawing.ColorTranslator]::FromHtml($Background)) }
    else { $g.Clear([System.Drawing.Color]::Transparent) }
    $side = [int]($H * 0.6)
    $g.DrawImage($original, [int](($W - $side) / 2), [int](($H - $side) / 2), $side, $side)
    $g.Dispose(); Save-Png $bmp $Path
}

try {
    # Los mismos logos del MSIX que el generador (MSIX_LOGOS en make-icons.py). Sin los «unplated» Windows achica el
    # ícono y le pone detrás una placa del color de acento de la persona.
    Save-Png (New-Scaled 44) (Join-Path $Out 'Square44x44Logo.png')
    Save-Png (New-Scaled 88) (Join-Path $Out 'Square44x44Logo.scale-200.png')
    Save-Png (New-Scaled 176) (Join-Path $Out 'Square44x44Logo.scale-400.png')
    foreach ($size in 16, 20, 24, 30, 32, 36, 40, 44, 48, 60, 64, 72, 80, 96, 256) {
        foreach ($form in '', '_altform-unplated', '_altform-lightunplated') {
            Save-Png (New-Scaled $size) (Join-Path $Out "Square44x44Logo.targetsize-$size$form.png")
        }
    }
    Save-Png (New-Scaled 150) (Join-Path $Out 'Square150x150Logo.png')
    Save-Png (New-Scaled 300) (Join-Path $Out 'Square150x150Logo.scale-200.png')
    Save-Png (New-Scaled 600) (Join-Path $Out 'Square150x150Logo.scale-400.png')
    Save-Png (New-Scaled 50) (Join-Path $Out 'StoreLogo.png')
    Save-Wide 310 150 (Join-Path $Out 'Wide310x150Logo.png')
    Save-Wide 620 300 (Join-Path $Out 'Wide310x150Logo.scale-200.png')
    Save-Wide 620 300 (Join-Path $Out 'SplashScreen.png')

    $ico = Join-Path $Out 'app.ico'
    $beside = Join-Path (Split-Path -Parent (Resolve-Path $Source).Path) 'app.ico'
    if ($KeepIco -and (Test-Path $beside)) {
        Copy-Item $beside $ico -Force
    } else {
        # Multi-resolution .ico with PNG entries.
        $sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
        $images = foreach ($size in $sizes) {
            $bmp = New-Scaled $size; $ms = New-Object System.IO.MemoryStream
            $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); , $ms.ToArray()
        }
        $stream = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $stream
        $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
        $offset = 6 + 16 * $sizes.Count
        for ($i = 0; $i -lt $sizes.Count; $i++) {
            $dim = if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] }
            $w.Write([byte]$dim); $w.Write([byte]$dim); $w.Write([byte]0); $w.Write([byte]0)
            $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$images[$i].Length); $w.Write([uint32]$offset)
            $offset += $images[$i].Length
        }
        foreach ($img in $images) { $w.Write($img) }
        $w.Flush(); [System.IO.File]::WriteAllBytes($ico, $stream.ToArray())
    }
}
finally { $original.Dispose() }
Write-Output "Íconos en $Out"
