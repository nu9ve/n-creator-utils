# Captura una ventana de un proceso a PNG para QA (windows-app-v1 §10). Usa PrintWindow con PW_RENDERFULLCONTENT:
# sirve con WinUI/DirectComposition y con la ventana tapada.
# Sin -Title toma la ventana visible más grande del proceso; con -Title, la visible cuyo título contiene ese texto
# (Ajustes o Acerca de, que son ventanas propias). Con -Width/-Height la redimensiona antes de capturar (píxeles).
# Con -Handle captura esa ventana, sin buscarla. Nunca la activa ni la pasa al frente.
# Uso: powershell -NoProfile -File scripts\windows\capture-window.ps1 -ProcessId 1234 -Out shot.png [-Width 1240 -Height 820] [-Title "Ajustes"]
param(
    [Parameter(Mandatory = $true)][int]$ProcessId,
    [Parameter(Mandatory = $true)][string]$Out,
    [int]$Width = 0, [int]$Height = 0,
    [string]$Title = '',
    [long]$Handle = 0
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
if (-not ('Nu9veWin' -as [type])) {
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class Nu9veWin {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder text, int max);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  public static IntPtr Find(uint target, string title) {
    IntPtr found = IntPtr.Zero; int area = 0;
    EnumWindows((h, l) => { uint pid; GetWindowThreadProcessId(h, out pid);
      if (pid == target && IsWindowVisible(h)) {
        if (!string.IsNullOrEmpty(title)) {
          var text = new StringBuilder(256); GetWindowTextW(h, text, 256);
          if (text.ToString().IndexOf(title, StringComparison.OrdinalIgnoreCase) < 0) return true;
        }
        RECT r; GetWindowRect(h, out r);
        int a = (r.R - r.L) * (r.B - r.T); if (a > area) { area = a; found = h; } }
      return true; }, IntPtr.Zero);
    return found;
  }
}
'@
}
# The window may take a moment to appear after the process starts.
$deadline = (Get-Date).AddSeconds(10)
$h = [IntPtr]$Handle
while ($h -eq [IntPtr]::Zero) {
    $h = [Nu9veWin]::Find([uint32]$ProcessId, $Title)
    if ($h -ne [IntPtr]::Zero -or (Get-Date) -ge $deadline) { break }
    Start-Sleep -Milliseconds 200
}
if ($h -eq [IntPtr]::Zero) {
    if ($Title) { throw "No hay una ventana visible con '*$Title*' en el título para el PID $ProcessId" }
    throw "No hay una ventana visible para el PID $ProcessId"
}
# SWP_NOZORDER | SWP_NOACTIVATE.
if ($Width -gt 0 -and $Height -gt 0) { [Nu9veWin]::SetWindowPos($h, [IntPtr]::Zero, 40, 40, $Width, $Height, 0x0014) | Out-Null; Start-Sleep -Milliseconds 600 }
$r = New-Object Nu9veWin+RECT; [Nu9veWin]::GetWindowRect($h, [ref]$r) | Out-Null
$bmp = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
$g = [System.Drawing.Graphics]::FromImage($bmp); $dc = $g.GetHdc()
$drawn = [Nu9veWin]::PrintWindow($h, $dc, 2)
$g.ReleaseHdc($dc); $g.Dispose()
# Quien da la ventana exacta necesita saber que la imagen vale.
if ($Handle -ne 0 -and -not $drawn) { $bmp.Dispose(); throw "PrintWindow no dibujó la ventana del PID $ProcessId" }
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
Write-Output $Out
