# QA visual de nuun en Windows: captura cada skin por pantalla con una raiz de QA aislada (NUUN_QA_ROOT en %TEMP%),
# sin tocar las preferencias del usuario, su area de notificacion, su audio ni ningun disco: la app corre en maqueta.
# Es el par de `--qa-skins` de la app de Mac (macos-app-v1 §10, windows-app-v1 §10). Las capturas son para revisar a
# mano junto a las de la Mac; no reemplazan las del README (docs/development.md#capturas-del-producto).
#
# Pantallas: Inicio, Ingreso, Flujos, las seis subpestanas de Biblioteca (Proyectos, Archivos, Bandeja, Discos,
# Controladores y Actividad) y Ajustes, en sus once secciones (la ventana de Ajustes se captura sola, por su titulo).
# La subpestana y la seccion se eligen como las recuerda la app: window.json en la raiz de QA (librarySection,
# settingsSection), escrito antes de abrirla.
#
# Uso:
#   powershell -NoProfile -File scripts\windows\qa-skins.ps1
#   powershell -NoProfile -File scripts\windows\qa-skins.ps1 -Skins glass,win9x -Screens home,library:tray,settings:appearance
#   powershell -NoProfile -File scripts\windows\qa-skins.ps1 -Compact          (Ingreso compacto, en cada skin)
# Deja las capturas en -Out (por omision, una carpeta nueva bajo %TEMP%\nuun-qa) como <skin>-<pantalla>.png y escribe
# la carpeta al final.
param(
    [string]$Out = (Join-Path $env:TEMP ('nuun-qa\shots-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))),
    [string[]]$Skins = @('glass', 'classicMac', 'win9x', 'terminal', 'gothic'),
    [string[]]$Screens = @(
        'home', 'ingest', 'flows',
        'library:projects', 'library:files', 'library:tray', 'library:disks', 'library:controllers', 'library:activity',
        'settings:profiles', 'settings:disks', 'settings:suite', 'settings:account', 'settings:conversations',
        'settings:ingest', 'settings:capture', 'settings:snapshots', 'settings:appearance', 'settings:language',
        'settings:runtime'),
    [switch]$Compact,
    [string]$Exe = (Join-Path $PSScriptRoot '..\..\native\windows\Nuun\bin\Debug\net10.0-windows10.0.22000.0\win-x64\Nuun.exe'),
    [int]$Width = 1180, [int]$Height = 860,
    [int]$WaitMs = 3500
)
$ErrorActionPreference = 'Stop'

# The build folder moved with the platform (bin\x64\Debug or bin\Debug, by SDK): take the first that exists.
if (-not (Test-Path $Exe)) {
    $fallback = Join-Path $PSScriptRoot '..\..\native\windows\Nuun\bin\x64\Debug\net10.0-windows10.0.22000.0\win-x64\Nuun.exe'
    if (Test-Path $fallback) { $Exe = $fallback }
    else { throw "Build first: dotnet build native\windows\Nuun -c Debug ($Exe)" }
}
$Exe = (Resolve-Path $Exe).Path
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$capture = Join-Path $PSScriptRoot 'capture-window.ps1'
$known = @('home', 'ingest', 'flows', 'library', 'settings')

# Compact is the quick importer: one screen per skin.
if ($Compact) { $Screens = @('ingest') }

$failed = @()
foreach ($skin in $Skins) {
    foreach ($screen in $Screens) {
        $page, $part = $screen -split ':', 2
        if ($known -notcontains $page) { Write-Warning "Pantalla desconocida: $screen"; continue }
        $root = Join-Path $env:TEMP ('nuun-qa\root-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path (Join-Path $root 'ui') | Out-Null
        # What the app remembers decides the subtab and the section it opens on (AppPreferences, window.json).
        $remembered = @{}
        if ($page -eq 'library' -and $part) { $remembered['librarySection'] = $part }
        if ($page -eq 'settings' -and $part) { $remembered['settingsSection'] = $part }
        if ($remembered.Count -gt 0) {
            [System.IO.File]::WriteAllText((Join-Path $root 'ui\window.json'), ($remembered | ConvertTo-Json -Compress),
                (New-Object System.Text.UTF8Encoding $false))
        }
        $env:NUUN_QA_ROOT = $root
        $arguments = @('--skin', $skin, '--page', $page, '--maqueta')
        if ($Compact) { $arguments += @('--mode', 'compact') }
        $process = Start-Process -FilePath $Exe -ArgumentList $arguments -PassThru
        try {
            Start-Sleep -Milliseconds $WaitMs
            $name = if ($part) { "$page-$part" } else { $page }
            if ($Compact) { $name += '-compact' }
            $file = Join-Path $Out "$skin-$name.png"
            if ($page -eq 'settings') {
                # Ajustes opens over the main window at its own size (760x600): only that window, untouched. Its title is
                # the only one with a middle dot, in any language.
                & $capture -ProcessId $process.Id -Out $file -Title ([string][char]0xB7) | Out-Null
            }
            elseif ($Compact) { & $capture -ProcessId $process.Id -Out $file | Out-Null }
            else { & $capture -ProcessId $process.Id -Out $file -Width $Width -Height $Height | Out-Null }
            Write-Output $file
        }
        catch {
            $failed += "$skin $screen`: $($_.Exception.Message)"
            Write-Warning "$skin $screen`: $($_.Exception.Message)"
        }
        finally {
            if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
            # A failure before the first window leaves its reason in the QA root (Program, App): keep it next to the shots.
            foreach ($log in @('last-start-error.txt', 'last-ui-error.txt', 'last-skin-styles-error.txt')) {
                $path = Join-Path $root "ui\$log"
                if (Test-Path $path) { Copy-Item $path (Join-Path $Out "$skin-$($screen.Replace(':', '-'))-$log") }
            }
            Remove-Item Env:\NUUN_QA_ROOT -ErrorAction SilentlyContinue
            Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
        }
    }
}
Write-Output ''
Write-Output "Capturas en $Out"
if ($failed.Count -gt 0) {
    Write-Output "Sin captura ($($failed.Count)):"
    $failed | ForEach-Object { Write-Output "  $_" }
    exit 1
}
