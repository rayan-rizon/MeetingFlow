Param(
    [string]$ReleaseDirectory,
    [string]$Bucket = 'meetingflow-downloads',
    [switch]$ValidateOnly
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $ReleaseDirectory) { $ReleaseDirectory = Join-Path $repoRoot 'artifacts/windows/releases' }
$ReleaseDirectory = (Resolve-Path -LiteralPath $ReleaseDirectory).Path
$feedPath = Join-Path $ReleaseDirectory 'releases.win-x64.json'
$setupPath = Join-Path $ReleaseDirectory 'MeetingFlow-win-x64-Setup.exe'
if (-not (Test-Path -LiteralPath $feedPath) -or -not (Test-Path -LiteralPath $setupPath)) {
    throw 'Missing installer/feed. Run publish-windows.ps1 -Version x.y.z -SignThumbprint <thumbprint> first.'
}
if ((Get-AuthenticodeSignature -LiteralPath $setupPath).Status -ne 'Valid') {
    throw 'Installer must have a trusted, valid Authenticode signature before publishing.'
}
$feed = Get-Content -LiteralPath $feedPath -Raw | ConvertFrom-Json
if (-not $feed.Assets -or @($feed.Assets | Where-Object Type -eq 'Full').Count -eq 0) {
    throw 'Feed must contain a full update package.'
}
$packages = foreach ($asset in $feed.Assets) {
    if ([IO.Path]::GetFileName($asset.FileName) -ne $asset.FileName) { throw 'Invalid package filename in feed.' }
    $package = Join-Path $ReleaseDirectory $asset.FileName
    if (-not (Test-Path -LiteralPath $package)) { throw "Missing package: $($asset.FileName)" }
    if ((Get-Item -LiteralPath $package).Length -ne $asset.Size) { throw "Package size mismatch: $package" }
    if (-not $asset.SHA256 -or (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash -ne $asset.SHA256) {
        throw "Package SHA256 mismatch: $package"
    }
    $package
}
$checksumPath = $setupPath + '.sha256'
$installerHash = (Get-FileHash -LiteralPath $setupPath -Algorithm SHA256).Hash
$websiteManifestPath = Join-Path $ReleaseDirectory 'website-release.json'
if (-not (Test-Path -LiteralPath $websiteManifestPath)) { throw 'Missing website-release.json. Rebuild the installer with publish-windows.ps1 -Version x.y.z.' }
$websiteRelease = Get-Content -LiteralPath $websiteManifestPath -Raw | ConvertFrom-Json
if ($websiteRelease.version -notmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' -or
    $websiteRelease.file_name -ne "MeetingFlow-$($websiteRelease.version)-win-x64-Setup.exe" -or
    $websiteRelease.sha256 -ne $installerHash) { throw 'Website release metadata does not match this installer.' }
if ((Test-Path -LiteralPath $checksumPath) -and (Get-Content -LiteralPath $checksumPath -Raw).Trim() -ne $installerHash) {
    throw 'Installer SHA-256 checksum does not match. Rebuild the release before publishing.'
}
if ($ValidateOnly) {
    Write-Host "Validated trusted installer and $(@($packages).Count) update package(s). No files uploaded."
    return
}
$installerHash | Set-Content -LiteralPath $checksumPath -Encoding ASCII

function Send-ReleaseFile([string]$Path, [string]$Name, [string]$CacheControl, [string]$ContentType) {
    & npx --yes wrangler@4 r2 object put "$Bucket/windows/$Name" --remote --file $Path --content-type $ContentType --cache-control $CacheControl
    if ($LASTEXITCODE -ne 0) { throw "Upload failed: $Name" }
}

# Publish immutable packages first; clients must never see a feed with missing assets.
foreach ($package in $packages) {
    Send-ReleaseFile $package ([IO.Path]::GetFileName($package)) 'public, max-age=31536000, immutable' 'application/octet-stream'
}
Send-ReleaseFile $setupPath $websiteRelease.file_name 'public, max-age=31536000, immutable' 'application/octet-stream'
Send-ReleaseFile $setupPath 'MeetingFlow-win-x64-Setup.exe' 'no-cache' 'application/octet-stream'
Send-ReleaseFile $checksumPath 'MeetingFlow-win-x64-Setup.exe.sha256' 'no-cache' 'text/plain'
Send-ReleaseFile $feedPath 'releases.win-x64.json' 'no-cache' 'application/json'
Send-ReleaseFile $websiteManifestPath 'website-release.json' 'no-cache' 'application/json'
Write-Host 'Published Windows updates to https://downloads.meetingflowapp.com/windows/'
Write-Host "Website URL: https://downloads.meetingflowapp.com/windows/$($websiteRelease.file_name)"
Write-Host "Set NEXT_PUBLIC_DESKTOP_WINDOWS_VERSION=$($websiteRelease.version) with the website URL before deploying the website."
