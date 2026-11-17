# Runs MeetingFlow.Tests inside the interactive desktop session (via run-interactive-task.ps1).
# Credential Manager and real top-level windows are not available to an SSH logon, so the
# credential and stealth-sweeper tests only pass here. -Mode is an optional test filter.
param([string]$Exe, [string]$Out, [string]$Mode = 'minimize', [string]$Style = '')
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
Set-Location $root
$filter = if ($Mode -and $Mode -ne 'minimize') { @('--filter', $Mode) } else { @() }
$log = & dotnet test windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj -c Release --no-build @filter 2>&1 | Out-String
$log | Set-Content -Path $Out
