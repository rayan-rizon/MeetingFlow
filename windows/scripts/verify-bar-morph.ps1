# Samples the overlay window's rectangle while the control bar minimizes and expands, to prove the
# pill <-> bar morph is a tween (many intermediate sizes over ~280 ms) and not a snap.
# Needs the interactive desktop (run it from an interactive scheduled task, not a plain SSH session).
param(
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][string]$Out,
    [string[]]$AppArgs = @('--ui-review', '--preview-layout'),
    [string]$Mode = 'minimize',
    [string]$Style = 'classic'
)
$ErrorActionPreference = 'Stop'
$State = ''
$SettingsTab = 0
if ($Mode -like 'onboarding-*') { $SettingsTab = $Mode.Substring(11); $Mode = 'onboarding' }
if ($Mode -like 'settings-*') { $SettingsTab = $Mode.Substring(9); $Mode = 'settings' }
if ($Mode -like 'state-*') { $State = $Mode.Substring(6); $Mode = 'state' }
if ($Mode -eq 'onboarding') { $AppArgs = @('--ui-review', '--onboarding', "--onboarding-step=$SettingsTab") }
if ($Mode -eq 'settings') { $AppArgs = @('--ui-review', '--settings', "--settings-tab=$SettingsTab") }
if ($Mode -eq 'state') { $AppArgs = @('--ui-review', '--preview-layout', '--preview-capture', "--capture-state=$State") }
if ($Mode -eq 'open-settings') { $AppArgs = @('--ui-review', '--preview-layout', '--open-settings-after-ms=4500') }
if ($Mode -eq 'capture') { $AppArgs = @('--ui-review', '--preview-layout', '--preview-capture', '--cycle-capture') }
if ($Mode -eq 'shot') { $AppArgs = @('--ui-review', '--preview-layout', '--preview-capture') }
if ($Mode -eq 'banner') { $AppArgs = @('--ui-review', '--preview-layout', '--cycle-banner') }
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class WinMouse {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, IntPtr e);
  public static void Click(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(80); mouse_event(2,0,0,0,IntPtr.Zero); System.Threading.Thread.Sleep(60); mouse_event(4,0,0,0,IntPtr.Zero); }
}
public static class WinRect {
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
}
"@
$prefs = Join-Path $env:APPDATA 'MeetingFlow\preferences.json'
$backup = "$prefs.verify-bak"
if (Test-Path $prefs) { Copy-Item $prefs $backup -Force }
$log = New-Object System.Collections.Generic.List[string]
$proc = $null
try {
    $theme = ''
if ($Style -like '*:*') { $theme = $Style.Split(':')[1]; $Style = $Style.Split(':')[0] }
    if ($theme) { $AppArgs = $AppArgs + "--theme=$theme" }
    $proc = Start-Process -FilePath $Exe -ArgumentList ($AppArgs + "--layout-style=$Style") -PassThru
    $auto = [System.Windows.Automation.AutomationElement]
    $pidCond = New-Object System.Windows.Automation.PropertyCondition($auto::ProcessIdProperty, $proc.Id)
    function Find-Button([string]$name, [int]$timeoutMs = 20000) {
        $nameCond = New-Object System.Windows.Automation.PropertyCondition($auto::NameProperty, $name)
        $cond = New-Object System.Windows.Automation.AndCondition($pidCond, $nameCond)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt $timeoutMs) {
            $el = $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
            if ($el -and -not $el.Current.IsOffscreen) { return $el }
            Start-Sleep -Milliseconds 200
        }
        return $null
    }
    function Top-Window($el) {
        # The top-level window is the ancestor whose parent is the desktop; XAML elements and the content
        # bridge child windows report other (or empty) handles.
        $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
        $cur = $el
        while ($cur) {
            $parent = $walker.GetParent($cur)
            if (-not $parent -or [System.Windows.Automation.Automation]::Compare($parent, $auto::RootElement)) { break }
            $cur = $parent
        }
        return [IntPtr]$cur.Current.NativeWindowHandle
    }
    function Sample([IntPtr]$h, [string]$label, [int]$ms) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $last = ''
        while ($sw.ElapsedMilliseconds -lt $ms) {
            $r = New-Object WinRect+R
            [void][WinRect]::GetWindowRect($h, [ref]$r)
            $size = "{0}x{1}" -f ($r.Rt - $r.L), ($r.B - $r.T)
            if ($size -ne $last) { $log.Add(("{0},{1,5},{2}" -f $label, $sw.ElapsedMilliseconds, $size)); $last = $size }
            Start-Sleep -Milliseconds 4
        }
    }
    if ($Mode -eq 'onboarding') { $Mode = 'settings' }
    if ($Mode -eq 'settings') {
        # The Settings window on one tab (--settings-tab=N), full size.
        $deadline = [Diagnostics.Stopwatch]::StartNew()
        $hwnd = [IntPtr]::Zero
        $best = 0
        while ($deadline.ElapsedMilliseconds -lt 25000 -and $best -lt 500) {
            foreach ($w in $auto::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $pidCond)) {
                $r0 = New-Object WinRect+R
                [void][WinRect]::GetWindowRect([IntPtr]$w.Current.NativeWindowHandle, [ref]$r0)
                $area = ($r0.B - $r0.T)
                if ($area -gt $best) { $best = $area; $hwnd = [IntPtr]$w.Current.NativeWindowHandle }
            }
            Start-Sleep -Milliseconds 300
        }
        Start-Sleep -Milliseconds 2500
        if ($theme -eq 'signup') {
            # Style 'classic:signup': click the Sign up tab (UI Automation) before the screenshot.
            $tab = Find-Button 'Sign up' 5000
            if ($tab) { $tab.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); Start-Sleep -Milliseconds 1200 }
        }
        $r = New-Object WinRect+R
        [void][WinRect]::GetWindowRect($hwnd, [ref]$r)
        $bmp = New-Object System.Drawing.Bitmap ($r.Rt - $r.L), ($r.B - $r.T)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($r.L, $r.T, 0, 0, $bmp.Size)
        $g.Dispose()
        $bmp.Save("$env:USERPROFILE\\mf-settings-$SettingsTab.png")
        $log.Add(("settings {0} {1}x{2}" -f $SettingsTab, ($r.Rt - $r.L), ($r.B - $r.T)))
        # Where every visible text, button and switch sits, relative to the window, for measuring against macOS.
        $kinds = @('Text', 'Button', 'CheckBox', 'ComboBox', 'Edit', 'RadioButton')
        foreach ($el in $auto::FromHandle($hwnd).FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
            $c = $el.Current
            if ($c.IsOffscreen) { continue }
            $kind = $c.ControlType.ProgrammaticName -replace 'ControlType\.', ''
            if ($kinds -notcontains $kind) { continue }
            $b = $c.BoundingRectangle
            if ($b.Width -le 0) { continue }
            $log.Add(("{0}|{1}|{2}|{3}|{4}|{5}" -f $kind, [int]($b.X - $r.L), [int]($b.Y - $r.T), [int]$b.Width, [int]$b.Height, ($c.Name -replace '\s+', ' ')))
        }
    }
    elseif ($Mode -eq 'state') {
        # One screenshot of a transient capture-panel state (capturing, reading, error, unreadable, empty, keys).
        $deadline = [Diagnostics.Stopwatch]::StartNew()
        $hwnd = $null
        while (-not $hwnd -and $deadline.ElapsedMilliseconds -lt 20000) {
            $any = $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Children, $pidCond)
            if ($any) { $hwnd = [IntPtr]$any.Current.NativeWindowHandle } else { Start-Sleep -Milliseconds 100 }
        }
        Start-Sleep -Milliseconds 4500
        $r = New-Object WinRect+R
        [void][WinRect]::GetWindowRect($hwnd, [ref]$r)
        $bmp = New-Object System.Drawing.Bitmap ($r.Rt - $r.L), ($r.B - $r.T)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($r.L, $r.T, 0, 0, $bmp.Size)
        $g.Dispose()
        $bmp.Save("$env:USERPROFILE\mf-state-$State.png")
        $log.Add(("state {0} {1}x{2}" -f $State, ($r.Rt - $r.L), ($r.B - $r.T)))
        # Then scrolled to the bottom, for the lower sections.
        $body = Find-Button 'Capture panel content' 3000
        if ($body) {
            try {
                $sp = $body.GetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern)
                $sp.SetScrollPercent([System.Windows.Automation.ScrollPattern]::NoScroll, 100)
                Start-Sleep -Milliseconds 700
                $bmp2 = New-Object System.Drawing.Bitmap ($r.Rt - $r.L), ($r.B - $r.T)
                $g2 = [System.Drawing.Graphics]::FromImage($bmp2)
                $g2.CopyFromScreen($r.L, $r.T, 0, 0, $bmp2.Size)
                $g2.Dispose()
                $bmp2.Save("$env:USERPROFILE\\mf-state-$State-2.png")
            } catch { $log.Add('no scroll') }
        }
    }
    elseif ($Mode -eq 'shot') {
        # One screenshot of the overlay window after it settles (preview-capture: screen insight open).
        $deadline = [Diagnostics.Stopwatch]::StartNew()
        $hwnd = $null
        while (-not $hwnd -and $deadline.ElapsedMilliseconds -lt 20000) {
            $any = $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Children, $pidCond)
            if ($any) { $hwnd = [IntPtr]$any.Current.NativeWindowHandle } else { Start-Sleep -Milliseconds 100 }
        }
        Start-Sleep -Milliseconds 5000
        $r = New-Object WinRect+R
        [void][WinRect]::GetWindowRect($hwnd, [ref]$r)
        $bmp = New-Object System.Drawing.Bitmap ($r.Rt - $r.L), ($r.B - $r.T)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($r.L, $r.T, 0, 0, $bmp.Size)
        $g.Dispose()
        $bmp.Save("$env:USERPROFILE\mf-shot.png")
        $log.Add(("shot {0}x{1}" -f ($r.Rt - $r.L), ($r.B - $r.T)))
        # Scroll the panel body to 55 and 100 percent and shoot again, to compare the lower sections.
        $body = Find-Button 'Capture panel content' 3000
        if ($body) {
            $sp = $null
            try { $sp = $body.GetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern) } catch { $log.Add('no scroll pattern') }
            $n = 2
            foreach ($pct in 55, 100) {
                if ($sp) { $sp.SetScrollPercent([System.Windows.Automation.ScrollPattern]::NoScroll, $pct) }
                Start-Sleep -Milliseconds 600
                $bmp2 = New-Object System.Drawing.Bitmap ($r.Rt - $r.L), ($r.B - $r.T)
                $g2 = [System.Drawing.Graphics]::FromImage($bmp2)
                $g2.CopyFromScreen($r.L, $r.T, 0, 0, $bmp2.Size)
                $g2.Dispose()
                $bmp2.Save("$env:USERPROFILE\\mf-shot$n.png")
                $n++
            }
        # The Screen tab too (shots 4 and 5).
        $tab = Find-Button 'Screen insight tab' 3000
        if ($tab) {
            $tab.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
            Start-Sleep -Milliseconds 800
            $bodyS = Find-Button 'Capture panel content' 3000
            $spS = $null
            if ($bodyS) { try { $spS = $bodyS.GetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern) } catch {} }
            $k = 4
            foreach ($pct in 0, 60, 100) {
                if ($spS) { $spS.SetScrollPercent([System.Windows.Automation.ScrollPattern]::NoScroll, $pct) }
                Start-Sleep -Milliseconds 600
                $bmp3 = New-Object System.Drawing.Bitmap ($r.Rt - $r.L), ($r.B - $r.T)
                $g3 = [System.Drawing.Graphics]::FromImage($bmp3)
                $g3.CopyFromScreen($r.L, $r.T, 0, 0, $bmp3.Size)
                $g3.Dispose()
                $bmp3.Save("$env:USERPROFILE\\mf-shot$k.png")
                $k++
            }
        }
        }
    }
    elseif ($Mode -eq 'capture' -or $Mode -eq 'banner') {
        # The review build closes the panel 4 s in and reopens it 4 s later (--cycle-capture). Record the window size and the
        # panel area's mean brightness whenever either changes, with the time since launch of sampling.
        $deadline = [Diagnostics.Stopwatch]::StartNew()
        $hwnd = $null
        while (-not $hwnd -and $deadline.ElapsedMilliseconds -lt 20000) {
            $any = $auto::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Children, $pidCond)
            if ($any) { $hwnd = [IntPtr]$any.Current.NativeWindowHandle } else { Start-Sleep -Milliseconds 100 }
        }
        if (-not $hwnd) { throw 'overlay window not found' }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $last = ''
        while ($clock.ElapsedMilliseconds -lt 11000) {
            $r = New-Object WinRect+R
            [void][WinRect]::GetWindowRect($hwnd, [ref]$r)
            $w = $r.Rt - $r.L; $h = $r.B - $r.T
            if ($w -gt 10 -and $h -gt 10) {
                $bmp = New-Object System.Drawing.Bitmap $w, $h
                $g = [System.Drawing.Graphics]::FromImage($bmp)
                $g.CopyFromScreen($r.L, $r.T, 0, 0, $bmp.Size)
                $g.Dispose()
                $sum = 0.0; $n = 0
                $y0 = if ($Mode -eq 'banner') { 40 } else { [int]($h * 0.45) }; $y1 = if ($Mode -eq 'banner') { [Math]::Min(84, $h - 2) } else { $h - 4 }
                for ($y = $y0; $y -lt $y1; $y += 6) { for ($x = 12; $x -lt ($w - 12); $x += 10) {
                    $c = $bmp.GetPixel($x, $y); $sum += (0.299 * $c.R + 0.587 * $c.G + 0.114 * $c.B); $n++ } }
                $bmp.Dispose()
                $line = "{0}x{1},{2:N0}" -f $w, $h, ($sum / [Math]::Max(1, $n))
                if ($line -ne $last) { $log.Add(("{0,6},{1}" -f $clock.ElapsedMilliseconds, $line)); $last = $line }
            }
        }
    }
    elseif ($Mode -eq 'columns') {
        # Folding / opening the transcript column: the overlay width and the columns inside it must tween.
        $first = Find-Button 'Fold transcript' 3000
        if (-not $first) { $first = Find-Button 'Show full transcript' 3000 }
        if (-not $first) { throw 'transcript layout toggle not found' }
        $hwnd = Top-Window $first
        Start-Sleep -Milliseconds 3500
        Sample $hwnd 'before' 100
        foreach ($cycle in 1..2) {
            $t = Find-Button 'Fold transcript' 3000
            if (-not $t) { $t = Find-Button 'Show full transcript' 3000 }
            $t.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
            Sample $hwnd "toggle$cycle" 1500
        }
    }
    elseif ($Mode -eq 'open-settings') {
        # Click gear -> "Open settings" and sample the screen while the Settings window appears, to catch flashes.
        [void](Find-Button 'Choose active profile')
        $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bmp = New-Object System.Drawing.Bitmap 160, 90
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $n = 0
        while ($sw.ElapsedMilliseconds -lt 9000) {
            $g.CopyFromScreen($scr.X, $scr.Y, 0, 0, (New-Object System.Drawing.Size($scr.Width, $scr.Height)))
            # luma of the screen centre (Settings window) and of a coarse grid
            $sum = 0; $cnt = 0
            $full = New-Object System.Drawing.Bitmap $scr.Width, $scr.Height
            $fg = [System.Drawing.Graphics]::FromImage($full)
            $fg.CopyFromScreen($scr.X, $scr.Y, 0, 0, $full.Size)
            for ($y = [int]($scr.Height * 0.3); $y -lt [int]($scr.Height * 0.7); $y += [int]($scr.Height / 20)) {
                for ($x = [int]($scr.Width * 0.3); $x -lt [int]($scr.Width * 0.7); $x += [int]($scr.Width / 24)) {
                    $c = $full.GetPixel($x, $y); $sum += (0.299 * $c.R + 0.587 * $c.G + 0.114 * $c.B); $cnt++
                }
            }
            $log.Add(("t={0,5} luma={1:N0} n={2}" -f $sw.ElapsedMilliseconds, ($sum / $cnt), $n))
            if ($sw.ElapsedMilliseconds -gt 2000 -and $n -lt 200) { $full.Save("$env:USERPROFILE\\mf-open-$n.png") }
            $fg.Dispose(); $full.Dispose(); $n++
        }
    }
    else {
    $minimize = Find-Button 'Minimize control bar'
        if (-not $minimize) { throw 'Minimize control bar button not found' }
        $hwnd = Top-Window $minimize
        Start-Sleep -Milliseconds 3500
        Sample $hwnd 'before' 100
        foreach ($cycle in 1..2) {
            $minimize = Find-Button 'Minimize control bar' 8000
            if (-not $minimize) { throw 'Minimize control bar button not found' }
            $minimize.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
            Sample $hwnd "minimize$cycle" 900
            $expand = Find-Button 'Expand control bar' 8000
            if (-not $expand) { throw 'Expand control bar button not found after minimizing' }
            $expand.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
            Sample $hwnd "expand$cycle" 2500
        }
    }
}
catch { $log.Add("ERROR: $($_.Exception.Message)") }
finally {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    if (Test-Path $backup) { Move-Item $backup $prefs -Force } elseif (Test-Path $prefs) { Remove-Item $prefs -Force }
    $log | Set-Content -Path $Out
}
