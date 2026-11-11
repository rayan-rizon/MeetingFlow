Param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [switch]$NoBuild,
    [switch]$Onboarding,
    [switch]$ReviewUI
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$project = Join-Path $repoRoot 'windows/MeetingFlow.WinUI/MeetingFlow.WinUI.csproj'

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

# WinAppSDK single-instance activation can otherwise redirect to an older checkout.
Get-Process -Name MeetingFlow.WinUI -ErrorAction SilentlyContinue | Stop-Process
$launchArguments = @()
if ($Onboarding) { $launchArguments += '--onboarding' }
if ($ReviewUI) { $launchArguments += '--ui-review' }
$startOptions = @{ FilePath = $appPath; WorkingDirectory = Split-Path -Parent $appPath; PassThru = $true }
if ($launchArguments.Count -gt 0) { $startOptions.ArgumentList = $launchArguments }
$appProcess = Start-Process @startOptions
Write-Host "Started current $Configuration build (PID $($appProcess.Id)): $appPath"
