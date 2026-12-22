# QA visual de una app de la suite en Windows (windows-app-v1 §10): captura cada skin por pantalla con una raíz de QA
# aislada en %TEMP%, sin tocar las preferencias de la persona. Es el par de `--qa-skins` de la Mac. Las capturas son
# para revisar a mano junto a las de la Mac; no reemplazan la revisión con Narrador, alto contraste y escala 150 %.
#
# La app tiene que aceptar, con su variable de QA puesta, `--skin <id>` y la pantalla con -ScreenArgument (`--page <id>`
# por omisión). Una pantalla `ajustes:<sección>` o similar pasa tal cual: la app la interpreta. Con -WindowTitle de la
# forma `pantalla=Título` se captura sólo la ventana con ese título (Ajustes y Acerca de son ventanas propias).
#
# Con el catálogo de pantallas (nu9ve-screens-v1), lo llama `scripts/nu9ve_screens.py capture`, que lee el catálogo, pone
# el entorno de QA y deja un plan.json en una carpeta: `-Exe ruta\App.exe -Run <carpeta>`. La app se abre una sola vez con
# `--qa-screens <carpeta>` y recorre el plan; por cada captura deja `<n>.ready` con el identificador de su ventana, este
# script la captura y responde `<n>.done`. Al final escribe result.json, igual que una app de la Mac.
#
# Uso sin catálogo:
#   powershell -NoProfile -File scripts\windows\qa-skins.ps1 -Exe ruta\App.exe -QaVariable APP_QA_ROOT `
#     -Skins original,classicMac,win9x,terminal -Screens tracks,scene,settings `
#     [-WindowTitle 'settings=Ajustes','about=Acerca de'] [-Extra '--demo'] [-Width 1440 -Height 920] [-Out carpeta]
# Deja <skin>-<pantalla>.png en -Out (por omisión, una carpeta nueva bajo %TEMP%\nu9ve-qa) y, si la app dejó un
# last-start-error.txt o last-ui-error.txt en la raíz de QA, lo copia junto a la captura.
[CmdletBinding(DefaultParameterSetName = 'List')]
param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [Parameter(Mandatory = $true, ParameterSetName = 'Plan')][string]$Run,
    [Parameter(ParameterSetName = 'Plan')][int]$ShotSeconds = 20,
    [Parameter(Mandatory = $true, ParameterSetName = 'List')][string]$QaVariable,
    [Parameter(Mandatory = $true, ParameterSetName = 'List')][string[]]$Skins,
    [Parameter(Mandatory = $true, ParameterSetName = 'List')][string[]]$Screens,
    [string]$ScreenArgument = '--page',
    [string]$SkinArgument = '--skin',
    [string[]]$WindowTitle = @(),
    [string[]]$Extra = @(),
    [int]$Width = 0, [int]$Height = 0,
    [int]$WaitMs = 3500,
    [string]$Out = (Join-Path $env:TEMP ('nu9ve-qa\shots-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path $Exe)) { throw "No existe ${Exe}: compila la app primero." }
$Exe = (Resolve-Path $Exe).Path
$capture = Join-Path $PSScriptRoot 'capture-window.ps1'

if ($PSCmdlet.ParameterSetName -eq 'Plan') {
    $Run = (Resolve-Path $Run).Path
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $plan = [IO.File]::ReadAllText((Join-Path $Run 'plan.json'), $utf8) | ConvertFrom-Json
    if ($plan.contract -ne 'nu9ve-screens-plan/1') { throw "plan.json es $($plan.contract)" }
    $arguments = @()
    $extraFile = Join-Path $Run 'arguments.json'
    # PowerShell 5.1 da la lista entera como un solo objeto: va a una variable antes de sumarla.
    if (Test-Path $extraFile) { $more = [IO.File]::ReadAllText($extraFile, $utf8) | ConvertFrom-Json; $arguments += $more }
    $arguments += @('--qa-screens', $Run)
    # Start-Process une los argumentos con espacios y no los entrecomilla.
    $line = ($arguments | ForEach-Object { '"' + ($_ -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' }) -join ' '
    $shots = @()
    $ok = $true
    $process = Start-Process -FilePath $Exe -ArgumentList $line -PassThru
    try {
        for ($n = 0; $n -lt $plan.shots.Count; $n++) {
            $shot = $plan.shots[$n]
            $entry = [ordered]@{ screen = $shot.screen; theme = $shot.theme; mode = $shot.mode }
            $ready = Join-Path $Run "$n.ready"
            $deadline = (Get-Date).AddSeconds($ShotSeconds)
            while (-not (Test-Path $ready) -and -not $process.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 50 }
            if (-not (Test-Path $ready)) {
                # Sin respuesta no hay con qué seguir: las que faltan quedan sin resultado, y el comando las da por fallidas.
                $entry.error = if ($process.HasExited) { "la app se cerró (salida $($process.ExitCode))" } else { "la app no llegó en $ShotSeconds s" }
                $shots += $entry; $ok = $false
                break
            }
            try {
                $answer = [IO.File]::ReadAllText($ready, $utf8) | ConvertFrom-Json
                if ($answer.error) { throw $answer.error }
                $file = "$($shot.screen)--$($shot.theme)-$($shot.mode).png"
                $size = @{}
                if ($shot.width) { $size = @{ Width = [int]$shot.width; Height = [int]$shot.height } }
                & $capture -ProcessId $process.Id -Handle ([long]$answer.window) -Out (Join-Path $Run $file) @size | Out-Null
                $entry.file = $file
                $entry.method = 'window'
            }
            catch { $entry.error = $_.Exception.Message; $ok = $false }
            $shots += $entry
            [IO.File]::WriteAllText((Join-Path $Run "$n.done"), '', $utf8)
        }
        if ($ok -and -not $process.WaitForExit(10000)) { Write-Warning 'La app no se cerró sola.' }
    }
    finally {
        if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
        $registered = @()
        $registeredFile = Join-Path $Run 'registered.json'
        if (Test-Path $registeredFile) { $names = [IO.File]::ReadAllText($registeredFile, $utf8) | ConvertFrom-Json; $registered = @($names) }
        $result = [ordered]@{ contract = 'nu9ve-screens-result/1'; version = [string](Get-Item $Exe).VersionInfo.ProductVersion; registered = $registered; shots = $shots }
        [IO.File]::WriteAllText((Join-Path $Run 'result.json'), (ConvertTo-Json $result -Depth 6), $utf8)
    }
    if ($ok) { exit 0 } else { exit 1 }
}

New-Item -ItemType Directory -Force -Path $Out | Out-Null
$titles = @{}
foreach ($pair in $WindowTitle) {
    $screen, $title = $pair -split '=', 2
    if ($title) { $titles[$screen] = $title }
}

$failed = @()
foreach ($skin in $Skins) {
    foreach ($screen in $Screens) {
        $root = Join-Path $env:TEMP ('nu9ve-qa\root-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $root | Out-Null
        Set-Item -Path "Env:\$QaVariable" -Value $root
        $page = ($screen -split ':', 2)[0]
        $arguments = @($SkinArgument, $skin, $ScreenArgument, $screen) + $Extra
        $process = Start-Process -FilePath $Exe -ArgumentList $arguments -PassThru
        $name = $screen.Replace(':', '-')
        try {
            Start-Sleep -Milliseconds $WaitMs
            $file = Join-Path $Out "$skin-$name.png"
            if ($titles.ContainsKey($page)) { & $capture -ProcessId $process.Id -Out $file -Title $titles[$page] | Out-Null }
            elseif ($Width -gt 0) { & $capture -ProcessId $process.Id -Out $file -Width $Width -Height $Height | Out-Null }
            else { & $capture -ProcessId $process.Id -Out $file | Out-Null }
            Write-Output $file
        }
        catch {
            $failed += "$skin $screen`: $($_.Exception.Message)"
            Write-Warning "$skin $screen`: $($_.Exception.Message)"
        }
        finally {
            if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
            # A failure before the first window leaves its reason under the QA root: keep it next to the shots.
            Get-ChildItem $root -Recurse -Filter 'last-*-error.txt' -ErrorAction SilentlyContinue |
                ForEach-Object { Copy-Item $_.FullName (Join-Path $Out "$skin-$name-$($_.Name)") }
            Remove-Item -Path "Env:\$QaVariable" -ErrorAction SilentlyContinue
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
