# Short live meeting on the real app: starts a meeting, plays a spoken question through the speakers,
# and saves screenshots of the live states. Uses real STT/AI credits (about one minute of a meeting).
# Needs the interactive desktop: run it through run-interactive-task.ps1. Prefs are restored afterwards.
#   Saves $env:USERPROFILE\mf-live-<step>.png (app windows) and mf-live-<step>-screen.png (whole screen).
param(
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][string]$Out,
    [string]$Mode = 'live',
    [string]$Style = ''
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms, System.Speech
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class LiveWin {
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
  [DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, IntPtr e);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern bool GetWindowDisplayAffinity(IntPtr h, out uint a);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, uint d, IntPtr e);
}
"@
[void][LiveWin]::SetProcessDpiAwarenessContext([IntPtr](-4))
$prefs = Join-Path $env:APPDATA 'MeetingFlow\preferences.json'
$backup = "$prefs.live-bak"
if (Test-Path $prefs) { Copy-Item $prefs $backup -Force }
$log = New-Object System.Collections.Generic.List[string]
$auto = [System.Windows.Automation.AutomationElement]
$proc = $null

function Shot([string]$step) {
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen(0, 0, 0, 0, $bmp.Size); $g.Dispose()
    $bmp.Save("$env:USERPROFILE\mf-$Mode-$step-screen.png"); $bmp.Dispose()
    $log.Add("shot $step")
    $pc = New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)
    foreach ($w in $auto::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $pc)) {
        $h = [IntPtr]$w.Current.NativeWindowHandle; $a = 0; [void][LiveWin]::GetWindowDisplayAffinity($h, [ref]$a)
        $r = $w.Current.BoundingRectangle
        $log.Add("  window '$($w.Current.Name)' $([int]$r.X),$([int]$r.Y) $([int]$r.Width)x$([int]$r.Height) visible=$([LiveWin]::IsWindowVisible($h)) affinity=$a")
    }
    $texts = $auto::RootElement.FindAll([System.Windows.Automation.TreeScope]::Descendants, $pc) |
        Where-Object { $_.Current.Name -and -not $_.Current.IsOffscreen } | ForEach-Object { $_.Current.Name } | Select-Object -Unique
    $log.Add("  text: " + (($texts | Select-Object -First 60) -join ' | '))
    foreach ($name in 'Answers will appear here', 'Answers when the other person asks something. Greetings and small talk are skipped.', 'Catch me up', 'Your question') {
        $c = New-Object System.Windows.Automation.AndCondition($pc, (New-Object System.Windows.Automation.PropertyCondition($auto::NameProperty, $name)))
        $e = $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $c)
        if ($e) { $r = $e.Current.BoundingRectangle; $log.Add("  rect '$($name.Substring(0, [Math]::Min(24, $name.Length)))' top=$([int]$r.Y) bottom=$([int]($r.Y + $r.Height)) offscreen=$($e.Current.IsOffscreen)") }
    }
}
function Find([string]$name) {
    $c = New-Object System.Windows.Automation.AndCondition(
        (New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)),
        (New-Object System.Windows.Automation.PropertyCondition($auto::NameProperty, $name)),
        (New-Object System.Windows.Automation.PropertyCondition($auto::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)))
    $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $c)
}
function Invoke([string]$name) {
    $el = Find $name
    if ($el) { $el.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); $log.Add("clicked '$name'"); return $true }
    $log.Add("not found '$name'"); return $false
}
function Names {
    $c = New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)
    $all = $auto::RootElement.FindAll([System.Windows.Automation.TreeScope]::Descendants, $c)
    ($all | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Button' -and $_.Current.Name } |
        ForEach-Object { $_.Current.Name } | Select-Object -Unique) -join ' | '
}

try {
    Get-Process -Name 'MeetingFlow.WinUI' -ErrorAction SilentlyContinue | Stop-Process -Force
    # -Style 'review' launches with --ui-review, which keeps the overlay visible to screen capture.
    $proc = if ($Style -eq 'review') { Start-Process -FilePath $Exe -ArgumentList '--ui-review' -PassThru } else { Start-Process -FilePath $Exe -PassThru }
    Start-Sleep -Seconds 8
    $log.Add("buttons: " + (Names))
    # Stealth hides the live overlay from every screenshot; turn it off for this run (prefs are restored).
    if (Invoke 'Settings') {
        Start-Sleep -Milliseconds 1200
        $c = New-Object System.Windows.Automation.AndCondition(
            (New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)),
            (New-Object System.Windows.Automation.PropertyCondition($auto::NameProperty, 'Stealth Mode')))
        $tp = $null
        foreach ($e in $auto::RootElement.FindAll([System.Windows.Automation.TreeScope]::Descendants, $c)) {
            $o = $null
            if ($e.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$o)) { $tp = $o; break }
        }
        if ($tp) {
            if ($tp.Current.ToggleState -eq 'On') { $tp.Toggle() }
            $log.Add("stealth now $($tp.Current.ToggleState)")
        } else { $log.Add('no Stealth Mode toggle') }
        [LiveWin]::keybd_event(0x1B, 0, 0, [IntPtr]::Zero); [LiveWin]::keybd_event(0x1B, 0, 2, [IntPtr]::Zero)
        Start-Sleep -Milliseconds 800
    }
    if (-not (Invoke 'Start Meeting')) { throw 'no Start Meeting button (signed out?)' }
    Start-Sleep -Seconds 3
    $log.Add("after start: " + (Names))
    Shot 'preflight'
    # The pre-meeting check has its own "Start Meeting" button; it is the last one in the tree.
    $c = New-Object System.Windows.Automation.AndCondition(
        (New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)),
        (New-Object System.Windows.Automation.PropertyCondition($auto::NameProperty, 'Start Meeting')))
    $starts = $auto::RootElement.FindAll([System.Windows.Automation.TreeScope]::Descendants, $c)
    $lowest = $starts | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Button' } |
        Sort-Object { $_.Current.BoundingRectangle.Y } | Select-Object -Last 1
    if ($lowest -and $lowest.Current.BoundingRectangle.Y -gt 100) {
        $r = $lowest.Current.BoundingRectangle
        [void][LiveWin]::SetCursorPos([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2)); Start-Sleep -Milliseconds 200
        [LiveWin]::mouse_event(2, 0, 0, 0, [IntPtr]::Zero); [LiveWin]::mouse_event(4, 0, 0, 0, [IntPtr]::Zero)
        $log.Add("clicked the pre-meeting Start Meeting at $($r.X),$($r.Y)")
    } else { $log.Add('no pre-meeting Start Meeting button') }
    Start-Sleep -Seconds 7
    Shot 'started'

    $tts = New-Object System.Speech.Synthesis.SpeechSynthesizer
    $tts.Rate = -1
    $tts.SpeakAsync('Thanks for joining today. Can you tell me about a time you had to deliver a project under a very tight deadline, and how you handled it?') | Out-Null
    # A burst of frames of the overlay while the question is spoken and committed (flicker check).
    $pcw = New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)
    $win = $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Children, $pcw)
    $wr = $win.Current.BoundingRectangle
    for ($f = 0; $f -lt 70; $f++) {
        $bmp = New-Object System.Drawing.Bitmap ([int]$wr.Width), ([int]$wr.Height)
        $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen([int]$wr.X, [int]$wr.Y, 0, 0, $bmp.Size); $g.Dispose()
        $bmp.Save(("$env:USERPROFILE\mf-$Mode-frame{0:D2}.png" -f $f)); $bmp.Dispose()
        Start-Sleep -Milliseconds 120
    }
    Shot 'speaking'
    while ($tts.State -eq 'Speaking') { Start-Sleep -Milliseconds 200 }
    $pc = New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)
    $seen = @{}
    for ($k = 1; $k -le 10; $k++) {
        Start-Sleep -Seconds 2
        # The tree can change under a walk (the window resizing); skip that poll rather than end the run.
        try {
            $now = $auto::RootElement.FindAll([System.Windows.Automation.TreeScope]::Descendants, $pc) |
                Where-Object { $_.Current.Name -and -not $_.Current.IsOffscreen } | ForEach-Object { $_.Current.Name } | Select-Object -Unique
        } catch { $log.Add("  +$($k * 2)s (tree changed, skipped)"); continue }
        $new = @($now | Where-Object { -not $seen.ContainsKey($_) }); foreach ($t in $now) { $seen[$t] = 1 }
        $log.Add("  +$($k * 2)s new: " + (($new | ForEach-Object { if ($_.Length -gt 90) { $_.Substring(0, 90) + '...' } else { $_ } }) -join ' | '))
    }
    Shot 'answer'

    # Hold Ctrl+Alt: the bar and panels show their number badges.
    [LiveWin]::keybd_event(0x11, 0, 0, [IntPtr]::Zero); [LiveWin]::keybd_event(0x12, 0, 0, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 900
    Shot 'badges'
    [LiveWin]::keybd_event(0x12, 0, 2, [IntPtr]::Zero); [LiveWin]::keybd_event(0x11, 0, 2, [IntPtr]::Zero)
    Start-Sleep -Seconds 1

    if (Invoke 'Stop meeting') { Start-Sleep -Milliseconds 800; [void](Invoke 'Confirm ending the meeting') }
    Start-Sleep -Seconds 4
    Shot 'stopped'
}
catch { $log.Add("ERROR: $($_.Exception.Message)") }
finally {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    if (Test-Path $backup) { Move-Item $backup $prefs -Force }
    $log | Set-Content $Out
}
