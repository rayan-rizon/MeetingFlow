Param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",
    [switch]$SkipRestore,
    [switch]$SkipBuild,
    [switch]$SkipRustCoreSync,
    [switch]$Coverage
)

$ErrorActionPreference = "Stop"

function Assert-NativeSuccess([string]$Step) {
    if ($LASTEXITCODE -ne 0) { throw "$Step failed (exit code $LASTEXITCODE)." }
}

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

# WinUI's XAML compiler is a .NET Framework tool. Prefer the Visual Studio
# MSBuild host when present so XAML diagnostics include the actual file and
# line number instead of the opaque MSB3073 emitted by dotnet MSBuild.
$vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
$msbuild = if (Test-Path $vswhere) {
    & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -find "MSBuild\Current\Bin\amd64\MSBuild.exe" | Select-Object -First 1
}
if (-not $msbuild) {
    $msbuild = Get-Command msbuild -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -First 1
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
    if ($msbuild) { & $msbuild $solutionPath /restore /p:Configuration=$Configuration /m /v:minimal }
    else { dotnet restore $solutionPath }
    Assert-NativeSuccess "Solution restore"
}

if (-not $SkipBuild) {
    Write-Host "[verify] Building solution..." -ForegroundColor Yellow
    if ($msbuild) { & $msbuild $solutionPath /p:Configuration=$Configuration /m /v:minimal }
    else { dotnet build $solutionPath --configuration $Configuration --no-restore }
    Assert-NativeSuccess "Solution build"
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
Assert-NativeSuccess "Full Windows test suite"

Write-Host "[verify] Running portable policy and native binding contracts..." -ForegroundColor Yellow
dotnet test (Join-Path $repoRoot "MeetingFlow.PolicyTests/MeetingFlow.PolicyTests.csproj") --configuration $Configuration --no-build --logger "console;verbosity=minimal"
Assert-NativeSuccess "Portable policy and binding tests"

Write-Host "[verify] Running WinUI parity subset..." -ForegroundColor Yellow
dotnet test $testsPath --configuration $Configuration --no-build --filter "FullyQualifiedName~ParityTests|FullyQualifiedName~LiveTranscriptLaneTests" --logger "console;verbosity=minimal"
Assert-NativeSuccess "Focused parity tests"

Write-Host "[verify] Parity verification completed successfully." -ForegroundColor Green
