Param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",
    [switch]$SkipRestore,
    [switch]$SkipBuild,
    [switch]$SkipRustCoreSync,
    [switch]$Coverage
)

$ErrorActionPreference = "Stop"

Write-Host "[verify] Starting Windows parity verification..." -ForegroundColor Cyan
Write-Host "[verify] Configuration: $Configuration"

$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

if (-not $SkipRustCoreSync) {
    Write-Host "[verify] Syncing shared Rust core..." -ForegroundColor Yellow
    & (Join-Path $PSScriptRoot "sync-rust-core.ps1")
}

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw "dotnet SDK is not installed or not in PATH. Install .NET 10 SDK first."
}

$solutionPath = Join-Path $repoRoot "MeetingFlow.sln"
$testsPath = Join-Path $repoRoot "MeetingFlow.Tests/MeetingFlow.Tests.csproj"

if (-not (Test-Path $solutionPath)) {
    throw "Solution not found: $solutionPath"
}

if (-not (Test-Path $testsPath)) {
    throw "Test project not found: $testsPath"
}

if (-not $SkipRestore) {
    Write-Host "[verify] Restoring solution..." -ForegroundColor Yellow
    dotnet restore $solutionPath
}

if (-not $SkipBuild) {
    Write-Host "[verify] Building solution..." -ForegroundColor Yellow
    dotnet build $solutionPath --configuration $Configuration --no-restore
}

$testArgs = @(
    "test",
    $testsPath,
    "--configuration", $Configuration,
    "--no-build",
    "--logger", "console;verbosity=minimal"
)

if ($Coverage) {
    $testArgs += @("--collect:XPlat Code Coverage")
}

Write-Host "[verify] Running all tests..." -ForegroundColor Yellow
dotnet @testArgs

Write-Host "[verify] Running WinUI parity subset..." -ForegroundColor Yellow
dotnet test $testsPath --configuration $Configuration --no-build --filter "FullyQualifiedName~WinUiParityTests|FullyQualifiedName~AdaptivePolicyParityTests" --logger "console;verbosity=minimal"

Write-Host "[verify] Parity verification completed successfully." -ForegroundColor Green
