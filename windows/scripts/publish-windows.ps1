Param(
    [switch]$SkipVerification,
    # SHA-1 thumbprint of a code-signing certificate in CurrentUser\My or LocalMachine\My.
    # Defaults to $env:MEETINGFLOW_SIGN_THUMBPRINT; when neither is set the payload stays unsigned.
    [string]$SignThumbprint = $env:MEETINGFLOW_SIGN_THUMBPRINT,
    [string]$TimestampUrl = 'http://timestamp.digicert.com'
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
# Avoid profile aliases that recursively wrap native cargo when output is redirected.
if (Test-Path Function:cargo) { Remove-Item Function:cargo }
if (-not $SkipVerification) {
    $env:MEETINGFLOW_CAPTURE_TESTS = '1'
    & (Join-Path $PSScriptRoot 'verify-winui-parity.ps1')
}
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$msbuild = & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -find 'MSBuild/Current/Bin/amd64/MSBuild.exe' | Select-Object -First 1
if (-not $msbuild) { throw 'Visual Studio MSBuild with Windows App SDK build tools is required.' }
$core = Join-Path $repoRoot 'windows/MeetingFlow.WinUI/Libraries/meeting_flow_core.dll'
$bytes = [IO.File]::ReadAllBytes($core)
$peOffset = [BitConverter]::ToInt32($bytes, 0x3c)
if ([BitConverter]::ToUInt16($bytes, $peOffset + 4) -ne 0x8664) {
    throw 'The shared core must be Windows x64. Run sync-rust-core.ps1 with its default target.'
}
# Unique destinations preserve previous builds and prevent stale publish files.
$artifactRoot = Join-Path $repoRoot ('artifacts/windows/' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$publishDir = Join-Path $artifactRoot 'MeetingFlow-win-x64'
New-Item -ItemType Directory -Path $publishDir | Out-Null
$project = Join-Path $repoRoot 'windows/MeetingFlow.WinUI/MeetingFlow.WinUI.csproj'
& $msbuild $project /restore /t:Publish /p:Configuration=Release /p:RuntimeIdentifier=win-x64 /p:ReleaseDistribution=true "/p:PublishDir=$publishDir/" /m /v:minimal
if ($LASTEXITCODE -ne 0) { throw "Windows publish failed: $LASTEXITCODE" }
$vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$crtDir = Get-ChildItem (Join-Path $vsInstall 'VC/Redist/MSVC') -Directory -Recurse -Filter 'Microsoft.VC*.CRT' |
    Where-Object { $_.Parent.Name -eq 'x64' } | Sort-Object FullName -Descending | Select-Object -First 1
if (-not $crtDir) { throw 'Install the Visual C++ x64 redistributable development files before publishing.' }
# App-local redistribution from Visual Studio's redistributable directory;
# do not rely on whichever VC runtime is installed on the developer's machine.
Get-ChildItem $crtDir.FullName -Filter '*.dll' | Copy-Item -Destination $publishDir
foreach ($relative in @('MeetingFlow.WinUI.exe','MeetingFlow.WinUI.pri','App.xbf','Views/OverlayWindow.xbf','Controls/CodePanelView.xbf','Themes/Dark.xbf','meeting_flow_core.dll','coreclr.dll','hostfxr.dll','Microsoft.UI.Xaml.dll','Microsoft.Graphics.Canvas.dll','Assets/AppIcon.ico','Assets/AppLogoMark.svg','Assets/AppLogoMarkCream.png','companion.html')) {
    if (-not (Test-Path (Join-Path $publishDir $relative))) { throw "Publish payload is missing $relative" }
}
foreach ($relative in @('runtimes/win-x64/whisper.dll','vcruntime140.dll','vcruntime140_1.dll','msvcp140.dll')) {
    if (-not (Test-Path (Join-Path $publishDir $relative))) { throw "Native dependency is missing: $relative" }
}
if ($SignThumbprint) {
    $signtool = Get-ChildItem (Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin') -Recurse -Filter signtool.exe |
        Where-Object { $_.FullName -match '[\\/]x64[\\/]' } | Sort-Object FullName -Descending | Select-Object -First 1
    if (-not $signtool) { throw 'signtool.exe (Windows SDK) is required to sign the release payload.' }
    # Sign only first-party binaries; Microsoft and third-party files keep their own signatures.
    $toSign = @(Get-ChildItem $publishDir -File | Where-Object { $_.Name -eq 'MeetingFlow.WinUI.exe' -or $_.Name -like 'MeetingFlow.*.dll' -or $_.Name -eq 'meeting_flow_core.dll' })
    foreach ($file in $toSign) {
        & $signtool.FullName sign /sha1 $SignThumbprint /fd SHA256 /tr $TimestampUrl /td SHA256 /d 'Meeting Flow' $file.FullName
        if ($LASTEXITCODE -ne 0) { throw "Signing failed for $($file.Name): $LASTEXITCODE" }
    }
    Write-Host "Signed $($toSign.Count) first-party binaries."
}
$signature = (Get-AuthenticodeSignature (Join-Path $publishDir 'MeetingFlow.WinUI.exe')).Status.ToString()
@"
Meeting Flow Windows x64 release candidate
Extract the entire folder, then run MeetingFlow.WinUI.exe. Keep its DLLs and Assets together.
Minimum OS: Windows 10 build 19041; Windows 11 recommended.
.NET and Windows App SDK runtimes are included. An internet connection is needed for sign-in and AI.
Local Whisper downloads its speech model on first use. A working microphone is needed for the candidate lane.
Authenticode status: $signature. Do not distribute publicly until release gates in docs/windows-release-verification.md pass.
"@ | Set-Content (Join-Path $publishDir 'README.txt') -Encoding UTF8
$files = Get-ChildItem $publishDir -Recurse -File | Sort-Object FullName | ForEach-Object {
    [ordered]@{ path = $_.FullName.Substring($publishDir.Length).TrimStart([char]92); bytes = $_.Length; sha256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash }
}
[ordered]@{ architecture='x64'; signature=$signature; files=@($files) } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $publishDir 'manifest.json') -Encoding UTF8
$zipPath = Join-Path $artifactRoot 'MeetingFlow-win-x64.zip'
Compress-Archive -LiteralPath $publishDir -DestinationPath $zipPath
(Get-FileHash $zipPath -Algorithm SHA256).Hash | Set-Content ($zipPath + '.sha256')
Write-Host "Windows candidate: $publishDir"
Write-Host "Archive: $zipPath"
Write-Host "Authenticode: $signature"
