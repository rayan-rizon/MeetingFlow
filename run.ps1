# MeetingFlow - Build and Run Script
# Usage: .\run.ps1

Write-Host "-> Starting MeetingFlow..." -ForegroundColor Cyan

# 1. Kill any existing instances
$process = Get-Process MeetingFlow.Windows -ErrorAction SilentlyContinue
if ($process) {
    Write-Host "!! Closing existing instance..." -ForegroundColor Yellow
    $process | Stop-Process -Force
    Start-Sleep -Seconds 1
}

# 2. Build and Run
$projectPath = ".\windows\MeetingFlow.Windows\MeetingFlow.Windows.csproj"
Write-Host ">> Building and launching app..." -ForegroundColor Green

dotnet run --project $projectPath
