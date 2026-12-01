Param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [switch]$NoBuild,
    [switch]$Onboarding,
    [switch]$ReviewUI,
    [switch]$Interactive,
    [switch]$Direct
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$project = Join-Path $repoRoot 'windows/MeetingFlow.WinUI/MeetingFlow.WinUI.csproj'

# Release builds cannot replace the executable while it is still running.
# Close the current instance first so this runner can rebuild and relaunch reliably.
$runningApps = @(Get-Process -Name MeetingFlow.WinUI -ErrorAction SilentlyContinue)
if ($runningApps.Count -gt 0) {
    $runningApps | Stop-Process -Force
    foreach ($runningApp in $runningApps) {
        $stopDeadline = [DateTime]::UtcNow.AddSeconds(15)
        while (Get-Process -Id $runningApp.Id -ErrorAction SilentlyContinue) {
            if ([DateTime]::UtcNow -ge $stopDeadline) {
                throw 'The running Windows app did not exit; close it before rebuilding.'
            }
            Start-Sleep -Milliseconds 100
        }
    }
}

if (-not $NoBuild) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    $buildHost = if (Test-Path $vswhere) {
        & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -find 'MSBuild/Current/Bin/amd64/MSBuild.exe' | Select-Object -First 1
    }
    if ($buildHost) { & $buildHost $project /p:Configuration=$Configuration /m /v:minimal }
    else { dotnet build $project --configuration $Configuration }
    if ($LASTEXITCODE -ne 0) { throw 'Windows app build failed.' }
}

$candidates = @(
    (Join-Path $repoRoot "windows/MeetingFlow.WinUI/bin/x64/$Configuration/net10.0-windows10.0.19041.0/MeetingFlow.WinUI.exe"),
    (Join-Path $repoRoot "windows/MeetingFlow.WinUI/bin/$Configuration/net10.0-windows10.0.19041.0/MeetingFlow.WinUI.exe")
)
$appPath = $candidates | Where-Object { Test-Path $_ } | Sort-Object { (Get-Item $_).LastWriteTime } -Descending | Select-Object -First 1
if (-not $appPath) { throw "Build output not found in: $($candidates -join '; ')" }

$launchArguments = @()
if ($Onboarding) { $launchArguments += '--onboarding' }
if ($ReviewUI) { $launchArguments += '--ui-review' }

$useInteractiveTask = $Interactive -or (-not $Direct)
if ($useInteractiveTask) {
    $taskName = 'MeetingFlowLaunchDesktop'
    $workDir = Split-Path -Parent $appPath
    $argString = ($launchArguments | ForEach-Object { "`"$_`"" }) -join ' '
    $actionParams = @{ Execute = $appPath; WorkingDirectory = $workDir }
    if ($argString) { $actionParams.Argument = $argString }
    try {
        $action = New-ScheduledTaskAction @actionParams
        $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive
        Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Force | Out-Null
        try {
            Start-ScheduledTask -TaskName $taskName
            $deadline = [DateTime]::UtcNow.AddSeconds(10)
            $launched = $null
            while ([DateTime]::UtcNow -lt $deadline) {
                $launched = Get-Process -Name MeetingFlow.WinUI -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($launched -and $launched.Responding) { break }
                Start-Sleep -Milliseconds 250
            }
            if (-not $launched) {
                throw "MeetingFlow.WinUI did not start in the interactive desktop session."
            }
            Write-Host "Started current $Configuration build on interactive desktop (PID $($launched.Id), Session $($launched.SessionId)): $appPath"
            exit 0
        } finally {
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
        }
    } catch {
        if ($Interactive) { throw }
        Write-Warning "Interactive scheduled launch unavailable ($($_.Exception.Message)); falling back to direct Start-Process."
    }
}

$startOptions = @{ FilePath = $appPath; WorkingDirectory = Split-Path -Parent $appPath; PassThru = $true }
if ($launchArguments.Count -gt 0) { $startOptions.ArgumentList = $launchArguments }
$appProcess = Start-Process @startOptions
Write-Host "Started current $Configuration build (PID $($appProcess.Id)): $appPath"
