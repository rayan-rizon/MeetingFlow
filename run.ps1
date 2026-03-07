# Interview AI - Build and Run Script
# Usage: .\run.ps1

Write-Host "-> Starting Interview AI..." -ForegroundColor Cyan

# 1. Kill any existing instances
$process = Get-Process InterviewAI.Windows -ErrorAction SilentlyContinue
if ($process) {
    Write-Host "!! Closing existing instance..." -ForegroundColor Yellow
    $process | Stop-Process -Force
    Start-Sleep -Seconds 1
}

# 2. Build and Run
$projectPath = ".\windows\InterviewAI.Windows\InterviewAI.Windows.csproj"
Write-Host ">> Building and launching app..." -ForegroundColor Green

dotnet run --project $projectPath
