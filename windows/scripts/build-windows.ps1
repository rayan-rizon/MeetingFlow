# Clean, repeatable Windows build. A previous run can leave the app, a test host or the Roslyn
# compiler server alive; they hold the generated Rust bindings and DLLs open, so the next
# sync-rust-core.ps1 "Replace" fails with IOException. Stop them first, then build.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..\..')

foreach ($name in 'MeetingFlow.WinUI', 'testhost', 'VBCSCompiler') {
    Get-Process -Name $name -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}
& dotnet build-server shutdown *> $null
Start-Sleep -Milliseconds 800

& powershell -NoProfile -ExecutionPolicy Bypass -File windows/scripts/sync-rust-core.ps1
if ($LASTEXITCODE -ne 0) { throw "sync-rust-core.ps1 failed ($LASTEXITCODE)" }

& dotnet build windows/MeetingFlow.sln -c Release
if ($LASTEXITCODE -ne 0) { throw "dotnet build failed ($LASTEXITCODE)" }
