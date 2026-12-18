# English coverage of the Windows client, the Windows twin of scripts/check_localization.py (Mac). No dependencies:
# Windows PowerShell 5.1 or PowerShell 7, nothing to build.
#
# 1. Every key that goes through Nuun.Core.Localization.Loc in native/windows/Nuun, Nuun.Core and Nuun.Setup
#    (Loc.T("..."), Loc.F("...", ...), Loc.Count(n, "...", "...")) must be in a table: Windows' own
#    native/windows/Nuun.Core/Localization/en*.strings, or the Mac's native/Nuun/Localization/en.lproj/Localizable.strings
#    with its %@ / %lld / %2$@ read as {0}, {1}... (the same conversion as Loc.FromApple).
# 2. Probable visible texts that do not go through Loc: UI.Text("...", Content = "...", Header = "...",
#    SetName(..., "..."), and also UI.Button("...", Title = "...", PlaceholderText = "..." and SetToolTip(..., "...").
#    These are hints, not errors: a name, a path or a symbol can be right as it is.
#
# Usage: powershell -File scripts\windows\check-localization.ps1 [-Json] [-Strict]
#   -Json    one JSON object (keys, missing, unwrapped) instead of the text report.
#   -Strict  also fail when there are probable visible texts outside Loc.
# Exit code: 0 when every key has English (and, with -Strict, nothing visible is outside Loc); 1 otherwise.
param(
    [switch]$Json,
    [switch]$Strict
)
$ErrorActionPreference = 'Stop'

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$windows = Join-Path $repo 'native\windows'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Read-Text([string]$path) { [System.IO.File]::ReadAllText($path, $utf8) }

# ----- Escapes: a C# regular literal and a .strings value both end as the same plain text -----

function Get-Unescaped([string]$text) {
    if ($text.IndexOf([char]'\') -lt 0) { return $text }
    $built = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $text.Length; $i++) {
        $c = $text[$i]
        if ($c -ne [char]'\' -or $i -eq $text.Length - 1) { [void]$built.Append($c); continue }
        $i++
        switch -CaseSensitive ($text[$i]) {
            'n' { [void]$built.Append("`n") }
            't' { [void]$built.Append("`t") }
            'r' { [void]$built.Append("`r") }
            '0' { [void]$built.Append([char]0) }
            default { [void]$built.Append($text[$i]) }
        }
    }
    $built.ToString()
}

# ----- The tables -----

$entry = New-Object System.Text.RegularExpressions.Regex('^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', 'Multiline')
$applePlaceholder = New-Object System.Text.RegularExpressions.Regex('%(?:(\d+)\$)?(?:@|lld|ld|lu|d|i|u|(?:\.\d+)?f)')

# Loc.FromApple: %@, %lld, %2$@... as {0}, {1}...; literal braces doubled; %% is a plain %.
function ConvertFrom-Apple([string]$text) {
    if ($text.IndexOf('%') -lt 0 -and $text.IndexOf('{') -lt 0 -and $text.IndexOf('}') -lt 0) { return $text }
    $escaped = $text.Replace('{', '{{').Replace('}', '}}')
    $script:next = 0
    $converted = $applePlaceholder.Replace($escaped, [System.Text.RegularExpressions.MatchEvaluator] {
        param($match)
        if ($match.Groups[1].Success) { return '{' + ([int]$match.Groups[1].Value - 1) + '}' }
        $value = '{' + $script:next + '}'
        $script:next++
        return $value
    })
    $converted.Replace('%%', '%')
}

$known = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
$tables = @()
$mac = Join-Path $repo 'native\Nuun\Localization\en.lproj\Localizable.strings'
if (Test-Path $mac) {
    $tables += $mac
    foreach ($m in $entry.Matches((Read-Text $mac))) { [void]$known.Add((ConvertFrom-Apple (Get-Unescaped $m.Groups[1].Value))) }
}
foreach ($file in Get-ChildItem (Join-Path $windows 'Nuun.Core\Localization') -Filter 'en*.strings' | Sort-Object Name) {
    $tables += $file.FullName
    foreach ($m in $entry.Matches((Read-Text $file.FullName))) { [void]$known.Add((Get-Unescaped $m.Groups[1].Value)) }
}

# ----- The sources -----

$sources = foreach ($project in 'Nuun', 'Nuun.Core', 'Nuun.Setup') {
    $folder = Join-Path $windows $project
    if (Test-Path $folder) {
        Get-ChildItem $folder -Recurse -Filter '*.cs' |
            Where-Object { $_.FullName -notmatch '\\(bin|obj)\\' }
    }
}

# The text from an index just past an opening parenthesis to its closing one, skipping strings and chars.
function Get-CallArguments([string]$text, [int]$start) {
    $depth = 1
    $i = $start
    while ($i -lt $text.Length) {
        $c = $text[$i]
        if ($c -eq [char]'"') {
            $i++
            while ($i -lt $text.Length -and $text[$i] -ne [char]'"') { if ($text[$i] -eq [char]'\') { $i++ }; $i++ }
        }
        elseif ($c -eq [char]"'") {
            $i++
            while ($i -lt $text.Length -and $text[$i] -ne [char]"'") { if ($text[$i] -eq [char]'\') { $i++ }; $i++ }
        }
        elseif ($c -eq [char]'(') { $depth++ }
        elseif ($c -eq [char]')') { $depth--; if ($depth -eq 0) { return $text.Substring($start, $i - $start) } }
        $i++
    }
    $text.Substring($start)
}

$literal = New-Object System.Text.RegularExpressions.Regex('(?<![\$@])"((?:[^"\\]|\\.)*)"')
$call = New-Object System.Text.RegularExpressions.Regex('\bLoc\.(T|F|Count)\(')
# Ordinal, as Loc: "Respaldo" and "respaldo" are two keys.
$used = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::Ordinal)
$dynamic = New-Object System.Collections.Generic.List[string]
$unwrapped = New-Object System.Collections.Generic.List[object]

$visible = @(
    'UI\.Text\(\s*"((?:[^"\\]|\\.)*)"',
    'UI\.Button\(\s*"((?:[^"\\]|\\.)*)"',
    '\bContent\s*=\s*"((?:[^"\\]|\\.)*)"',
    '\bHeader\s*=\s*"((?:[^"\\]|\\.)*)"',
    '\bTitle\s*=\s*"((?:[^"\\]|\\.)*)"',
    '\bPlaceholderText\s*=\s*"((?:[^"\\]|\\.)*)"',
    'SetName\([^,()]+(?:\([^()]*\))?,\s*"((?:[^"\\]|\\.)*)"',
    'SetToolTip\([^,()]+(?:\([^()]*\))?,\s*"((?:[^"\\]|\\.)*)"'
) | ForEach-Object { New-Object System.Text.RegularExpressions.Regex($_) }

foreach ($source in $sources) {
    $text = Read-Text $source.FullName
    $relative = $source.FullName.Substring($repo.Length + 1)
    $lineStarts = New-Object System.Collections.Generic.List[int]
    $lineStarts.Add(0)
    for ($i = 0; $i -lt $text.Length; $i++) { if ($text[$i] -eq [char]"`n") { $lineStarts.Add($i + 1) } }
    $lineOf = { param($index) $n = $lineStarts.BinarySearch($index); if ($n -lt 0) { $n = (-bnot $n) - 1 }; $n + 1 }

    foreach ($m in $call.Matches($text)) {
        $kind = $m.Groups[1].Value
        $arguments = Get-CallArguments $text ($m.Index + $m.Length)
        $where = '{0}:{1}' -f $relative, (& $lineOf $m.Index)
        $keys = @()
        if ($kind -eq 'Count') {
            $strings = @($literal.Matches($arguments))
            if ($strings.Count -ge 2) { $keys = @($strings[$strings.Count - 2].Groups[1].Value, $strings[$strings.Count - 1].Groups[1].Value) }
        }
        else {
            $first = [regex]::Match($arguments, '^\s*"((?:[^"\\]|\\.)*)"\s*(?:,|$)')
            if ($first.Success) { $keys = @($first.Groups[1].Value) }
        }
        if ($keys.Count -eq 0) {
            # Loc.T(variable) is fine when the variable holds a literal key elsewhere; Loc.T($"...") never is.
            if ($arguments -match '^\s*\$@?"|^\s*@\$"') { $dynamic.Add("$where  Loc.$kind with an interpolated string: a key is never built from pieces") }
            continue
        }
        foreach ($raw in $keys) {
            $key = Get-Unescaped $raw
            if (-not $used.ContainsKey($key)) { $used[$key] = $where }
        }
    }

    $lines = $text -split "`n"
    for ($n = 0; $n -lt $lines.Length; $n++) {
        $line = $lines[$n]
        if ($line -match '^\s*//') { continue }
        foreach ($pattern in $visible) {
            foreach ($m in $pattern.Matches($line)) {
                $value = $m.Groups[1].Value
                # Only text with words: not empty, not a glyph, not the brand alone.
                if ($value -notmatch '\p{L}{2}' -or $value -ceq 'n' + [char]0x00FC + [char]0x00FC + 'n') { continue }
                $unwrapped.Add([pscustomobject]@{ Where = '{0}:{1}' -f $relative, ($n + 1); Text = $value })
            }
        }
    }
}

$missing = New-Object System.Collections.Generic.List[object]
foreach ($key in ($used.Keys | Sort-Object)) {
    if (-not $known.Contains($key)) { $missing.Add([pscustomobject]@{ Key = $key; Where = $used[$key] }) }
}

if ($Json) {
    [pscustomobject]@{
        language = 'en'
        tables = $tables | ForEach-Object { $_.Substring($repo.Length + 1) }
        keys = $used.Count
        missing = @($missing)
        dynamic = @($dynamic)
        unwrapped = @($unwrapped)
    } | ConvertTo-Json -Depth 4
}
else {
    "English for the Windows client: $($used.Count) keys through Loc, $($known.Count) in $($tables.Count) tables."
    ''
    "Missing in every table ($($missing.Count)):"
    foreach ($item in $missing) { "  $($item.Where)  `"$($item.Key)`"" }
    if ($dynamic.Count -gt 0) {
        ''
        "Keys built at run time ($($dynamic.Count)):"
        foreach ($item in $dynamic) { "  $item" }
    }
    ''
    "Probable visible text outside Loc ($($unwrapped.Count)):"
    foreach ($item in $unwrapped) { "  $($item.Where)  `"$($item.Text)`"" }
}

if ($missing.Count -gt 0 -or $dynamic.Count -gt 0 -or ($Strict -and $unwrapped.Count -gt 0)) { exit 1 }
exit 0
