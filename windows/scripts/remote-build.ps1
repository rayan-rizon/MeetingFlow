param(
    [ValidateSet('status', 'build', 'test', 'parity')]
    [string]$Action = 'status',
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Debug',
    [string]$Ref
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $repo

if ($Ref) {
    git fetch --quiet origin $Ref
    git diff --quiet
    if ($LASTEXITCODE -ne 0) { throw 'Working tree has changes; refusing to switch refs.' }
    git checkout --quiet $Ref
}

Write-Host "Repository: $repo"
Write-Host "Revision:   $(& git rev-parse --short HEAD)"

switch ($Action) {
    'status' { dotnet --info; break }
    'build' {
        & dotnet build windows/MeetingFlow.sln --configuration $Configuration
        if ($LASTEXITCODE) { exit $LASTEXITCODE }
        break
    }
    'test' {
        & dotnet test windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj --configuration $Configuration --no-restore
        if ($LASTEXITCODE) { exit $LASTEXITCODE }
        break
    }
    'parity' {
        & ./windows/scripts/verify-winui-parity.ps1 -Configuration $Configuration
        if ($LASTEXITCODE) { exit $LASTEXITCODE }
        break
    }
}
