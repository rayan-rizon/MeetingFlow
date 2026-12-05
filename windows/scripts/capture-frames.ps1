# Clicks a button by automation name and saves a burst of window-region frames, to check that a
# transition animates (intermediate frames) instead of snapping. Run via run-interactive-task.ps1.
#   -Mode  : '<button name>' to click (e.g. 'Minimize control bar'); 'first>second' clicks first, waits 1.5 s,
#            then records while clicking second (e.g. 'Minimize control bar>Expand control bar')
#   -Style : app arguments separated by ';'
param([Parameter(Mandatory)][string]$Exe, [Parameter(Mandatory)][string]$Out,
      [string]$Mode = 'Minimize control bar', [string]$Style = '--ui-review;--preview-layout', [int]$Frames = 16, [int]$EveryMs = 30)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class FrW { [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v); }
"@
[void][FrW]::SetProcessDpiAwarenessContext([IntPtr](-4))
$prefs = Join-Path $env:APPDATA 'MeetingFlow\preferences.json'
$backup = "$prefs.frames-bak"
if (Test-Path $prefs) { Copy-Item $prefs $backup -Force }
$log = New-Object System.Collections.Generic.List[string]
$proc = $null
try {
    Get-Process -Name 'MeetingFlow.WinUI' -ErrorAction SilentlyContinue | Stop-Process -Force
    $proc = Start-Process -FilePath $Exe -ArgumentList @($Style.Split(';') | Where-Object { $_ }) -PassThru
    $auto = [System.Windows.Automation.AutomationElement]
    $pidCond = New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)
    Start-Sleep -Seconds 6
    $w = $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Children, $pidCond)
    $h = [IntPtr]$w.Current.NativeWindowHandle
    $r = New-Object FrW+R; [void][FrW]::GetWindowRect($h, [ref]$r)
    $x = $r.L; $y = $r.T; $wd = $r.Rt - $r.L; $ht = [Math]::Max(60, $r.B - $r.T)
    $steps = $Mode.Split('>')
    for ($s = 0; $s -lt $steps.Count; $s++) {
        $btn = $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Descendants,
            (New-Object System.Windows.Automation.AndCondition($pidCond, (New-Object System.Windows.Automation.PropertyCondition($auto::NameProperty, $steps[$s])))))
        if (-not $btn) { throw "button '$($steps[$s])' not found" }
        $btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
        if ($s -lt $steps.Count - 1) { Start-Sleep -Milliseconds 1500 }
    }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    for ($i = 0; $i -lt $Frames; $i++) {
        $bmp = New-Object System.Drawing.Bitmap $wd, $ht
        $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($x, $y, 0, 0, $bmp.Size); $g.Dispose()
        $bmp.Save("$env:USERPROFILE\mf-frame-$i.png"); $bmp.Dispose()
        $log.Add("frame $i at $($sw.ElapsedMilliseconds) ms")
        while ($sw.ElapsedMilliseconds -lt ($i + 1) * $EveryMs) { Start-Sleep -Milliseconds 2 }
    }
}
catch { $log.Add("ERROR: $($_.Exception.Message)") }
finally {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    if (Test-Path $backup) { Move-Item $backup $prefs -Force }
    $log | Set-Content $Out
}
