# Launches the app with review flags, waits for it to settle, and saves a PNG of its main window.
# Needs the interactive desktop: run it through run-interactive-task.ps1, not a plain SSH session.
#   -Mode  : output name (saved as $env:USERPROFILE\mf-<Mode>.png)
#   -Style : app arguments separated by ';' (default: the live-meeting overlay preview).
#            An entry 'click:<automation name>' is not passed to the app: that button is invoked after launch.
#            An entry 'hover:<x>,<y>' moves the pointer to that point of the first window (physical pixels) before the shot.
param(
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][string]$Out,
    [string]$Mode = 'meeting',
    [string]$Style = '--ui-review;--preview-layout;--preview-meeting',
    [int]$WaitMs = 5000
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class CapWin {
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowDisplayAffinity(IntPtr h, out uint a);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern int GetWindowRgnBox(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, uint d, IntPtr e);
}
"@
# Capture in physical pixels; otherwise CopyFromScreen itself scales and blurs the image.
[void][CapWin]::SetProcessDpiAwarenessContext([IntPtr](-4))
$prefs = Join-Path $env:APPDATA 'MeetingFlow\preferences.json'
$backup = "$prefs.capture-bak"
if (Test-Path $prefs) { Copy-Item $prefs $backup -Force }
$log = New-Object System.Collections.Generic.List[string]
$proc = $null
try {
    Get-Process -Name 'MeetingFlow.WinUI' -ErrorAction SilentlyContinue | Stop-Process -Force
    $parts = $Style.Split(';') | Where-Object { $_ }
    $clicks = @($parts | Where-Object { $_ -like 'click:*' } | ForEach-Object { $_.Substring(6) })
    $hovers = @($parts | Where-Object { $_ -like 'hover:*' } | ForEach-Object { $_.Substring(6) })
    $scrolls = @($parts | Where-Object { $_ -like 'scroll:*' } | ForEach-Object { $_.Substring(7) })
    foreach ($e in @($parts | Where-Object { $_ -like 'env:*' })) { $kv = $e.Substring(4).Split('=', 2); [Environment]::SetEnvironmentVariable($kv[0], $kv[1], 'Process') }
    $appArgs = @($parts | Where-Object { $_ -notlike 'click:*' -and $_ -notlike 'hover:*' -and $_ -notlike 'env:*' -and $_ -notlike 'scroll:*' })
    $proc = if ($appArgs.Count -gt 0) { Start-Process -FilePath $Exe -ArgumentList $appArgs -PassThru } else { Start-Process -FilePath $Exe -PassThru }
    $auto = [System.Windows.Automation.AutomationElement]
    $pidCond = New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $wins = $null
    while ($sw.ElapsedMilliseconds -lt 25000) {
        $wins = $auto::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $pidCond)
        if ($wins.Count -gt 0) { break }
        Start-Sleep -Milliseconds 150
    }
    Start-Sleep -Milliseconds $WaitMs
    foreach ($name in $clicks) {
        $nameCond = New-Object System.Windows.Automation.PropertyCondition($auto::NameProperty, $name)
        $el = $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.AndCondition($pidCond, $nameCond)))
        if ($el) { $el.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); $log.Add("clicked '$name'"); Start-Sleep -Milliseconds 2500 }
        else { $log.Add("button '$name' not found") }
    }
    $wins = $auto::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $pidCond)
    foreach ($point in $hovers) {
        $r0 = New-Object CapWin+R
        [void][CapWin]::GetWindowRect([IntPtr]$wins[0].Current.NativeWindowHandle, [ref]$r0)
        $xy = $point.Split(',')
        [void][CapWin]::SetCursorPos($r0.L + [int]$xy[0], $r0.T + [int]$xy[1])
        Start-Sleep -Milliseconds 250
        for ($k = 0; $k -lt 6; $k++) { [CapWin]::mouse_event(1, 1, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 40 }
        Start-Sleep -Milliseconds 600
        $log.Add("hovered $point")
    }
    # 'scroll:<x>,<y>,<ticks>': mouse-wheel down <ticks> notches at that point of the first window.
    foreach ($sc in $scrolls) {
        $r0 = New-Object CapWin+R
        [void][CapWin]::GetWindowRect([IntPtr]$wins[0].Current.NativeWindowHandle, [ref]$r0)
        $v = $sc.Split(',')
        [void][CapWin]::SetCursorPos($r0.L + [int]$v[0], $r0.T + [int]$v[1])
        Start-Sleep -Milliseconds 200
        for ($k = 0; $k -lt [int]$v[2]; $k++) { [CapWin]::mouse_event(0x0800, 0, 0, [uint32]4294967176, [IntPtr]::Zero); Start-Sleep -Milliseconds 60 }
        Start-Sleep -Milliseconds 900
        $log.Add("scrolled $sc")
    }
    $i = 0
    foreach ($w in $wins) {
        $h = [IntPtr]$w.Current.NativeWindowHandle
        $r = New-Object CapWin+R
        [void][CapWin]::GetWindowRect($h, [ref]$r)
        $wd = $r.Rt - $r.L; $ht = $r.B - $r.T
        if ($wd -lt 40 -or $ht -lt 20) { continue }
        $bmp = New-Object System.Drawing.Bitmap $wd, $ht
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($r.L, $r.T, 0, 0, $bmp.Size)
        $g.Dispose()
        $suffix = if ($i -eq 0) { '' } else { "-$i" }
        $bmp.Save("$env:USERPROFILE\mf-$Mode$suffix.png")
        $aff = 0; [void][CapWin]::GetWindowDisplayAffinity($h, [ref]$aff)
        $rb = New-Object CapWin+R
        $rgn = [CapWin]::GetWindowRgnBox($h, [ref]$rb)  # 0 error/none, 1 null, 2 simple, 3 complex
        $log.Add(("  style=0x{0:X8} exstyle=0x{1:X8} region={2} box={3},{4},{5},{6}" -f [CapWin]::GetWindowLong($h, -16), [CapWin]::GetWindowLong($h, -20), $rgn, $rb.L, $rb.T, $rb.Rt, $rb.B))
        $log.Add(("window{0} '{1}' {2}x{3} at {4},{5} dpi={6} visible={7} minimized={8} affinity={9} foreground={10}" -f $suffix, $w.Current.Name, $wd, $ht, $r.L, $r.T, [CapWin]::GetDpiForWindow($h), [CapWin]::IsWindowVisible($h), [CapWin]::IsIconic($h), $aff, ([CapWin]::GetForegroundWindow() -eq $h)))
        $i++
    }
    if ($i -eq 0) { $log.Add('no window found') }
    if ($Mode -like '*-full') {
        Add-Type -AssemblyName System.Windows.Forms
        $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $full = New-Object System.Drawing.Bitmap $b.Width, $b.Height
        $gf = [System.Drawing.Graphics]::FromImage($full); $gf.CopyFromScreen(0, 0, 0, 0, $full.Size); $gf.Dispose()
        $full.Save("$env:USERPROFILE\mf-$Mode-screen.png")
    }
}
catch { $log.Add("ERROR: $($_.Exception.Message)") }
finally {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    if (Test-Path $backup) { Move-Item $backup $prefs -Force }
    $log | Set-Content $Out
}
