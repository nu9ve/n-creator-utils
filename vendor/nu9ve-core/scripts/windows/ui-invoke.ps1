# QA por UI Automation, el mismo árbol que usa Narrador (windows-app-v1 §10): lista los elementos con nombre de las
# ventanas de un proceso, o invoca (pulsa, elige, alterna) el N-ésimo con un nombre accesible, o le pone un valor.
# Prueba el teclado y los nombres de verdad: si Narrador no lo encuentra, este script tampoco.
# Uso:
#   powershell -NoProfile -File scripts\windows\ui-invoke.ps1 -ProcessId 1234 -List
#   powershell -NoProfile -File scripts\windows\ui-invoke.ps1 -ProcessId 1234 -Name "Ajustes" [-Index 0]
#   powershell -NoProfile -File scripts\windows\ui-invoke.ps1 -ProcessId 1234 -Name "Buscar" -SetValue "texto"
param(
    [Parameter(Mandatory = $true)][int]$ProcessId,
    [string]$Name = '', [int]$Index = 0, [switch]$List, [string]$SetValue = $null
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$A = [System.Windows.Automation.AutomationElement]
$cond = New-Object System.Windows.Automation.PropertyCondition ($A::ProcessIdProperty), $ProcessId
$deadline = (Get-Date).AddSeconds(10)
do { $windows = $A::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $cond); if ($windows.Count -eq 0) { Start-Sleep -Milliseconds 200 } }
while ($windows.Count -eq 0 -and (Get-Date) -lt $deadline)
if ($windows.Count -eq 0) { throw "No hay ventanas para el PID $ProcessId" }
# A process can own several top-level windows, and FindAll stops at a cross-process fragment (WebView2): walk node by
# node and skip the subtrees that fail.
$walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
$all = New-Object System.Collections.Generic.List[System.Windows.Automation.AutomationElement]
function Visit($node, [int]$depth) {
    if ($depth -gt 60) { return }
    try { $child = $walker.GetFirstChild($node) } catch { return }
    while ($child) {
        $all.Add($child)
        Visit $child ($depth + 1)
        try { $child = $walker.GetNextSibling($child) } catch { $child = $null }
    }
}
foreach ($window in $windows) { Visit $window 0 }
if ($List) {
    foreach ($e in $all) { $n = $e.Current.Name; if ($n) { "{0} | {1}" -f $e.Current.ControlType.ProgrammaticName, $n } }
    return
}
if ($Name -eq '') { throw 'Pasa -Name con el nombre accesible del elemento, o -List para verlos.' }
$found = @($all | Where-Object { $_.Current.Name -eq $Name })
# Prefer actionable elements: a button's inner text has the same name.
$actionable = @($found | Where-Object {
    $t = $_.Current.ControlType
    $t -ne [System.Windows.Automation.ControlType]::Text -and $t -ne [System.Windows.Automation.ControlType]::Group
})
if ($actionable.Count -gt 0) { $found = $actionable }
if ($found.Count -le $Index) { throw "No encuentro '$Name' #$Index ($($found.Count) coincidencias)" }
$el = $found[$Index]
if ($PSBoundParameters.ContainsKey('SetValue')) {
    $vp = $null
    if (-not $el.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$vp)) { throw "'$Name' no tiene ValuePattern" }
    $vp.SetValue($SetValue); "valor puesto en '$Name'"; return
}
foreach ($pattern in 'InvokePatternIdentifiers', 'SelectionItemPatternIdentifiers', 'TogglePatternIdentifiers') {
    $id = ([type]"System.Windows.Automation.$pattern")::Pattern
    $p = $null
    if ($el.TryGetCurrentPattern($id, [ref]$p)) {
        switch ($pattern) {
            'InvokePatternIdentifiers' { $p.Invoke() }
            'SelectionItemPatternIdentifiers' { $p.Select() }
            'TogglePatternIdentifiers' { $p.Toggle() }
        }
        "invocado '$Name' con $pattern"; return
    }
}
throw "'$Name' no admite invocar, elegir ni alternar"
