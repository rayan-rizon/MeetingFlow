Param(
    [ValidateSet("x86_64-pc-windows-msvc", "aarch64-pc-windows-msvc")]
    [string]$RustTarget = "x86_64-pc-windows-msvc",
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"

function Assert-NativeSuccess([string]$Step) {
    if ($LASTEXITCODE -ne 0) { throw "$Step failed (exit code $LASTEXITCODE)." }
}

$scriptRoot = $PSScriptRoot
$windowsRoot = Split-Path -Parent $scriptRoot
$repoRoot = Split-Path -Parent $windowsRoot
$sharedRoot = Join-Path $repoRoot "shared"
$manifestPath = Join-Path $sharedRoot "Cargo.toml"
$coreProject = Join-Path $windowsRoot "MeetingFlow.Core"
$winuiProject = Join-Path $windowsRoot "MeetingFlow.WinUI"
$winuiBindings = Join-Path $winuiProject "Bindings"
$winuiLibraries = Join-Path $winuiProject "Libraries"
$sharedCsharpBindings = Join-Path $sharedRoot "bindings\csharp"
$generatedDir = Join-Path $sharedRoot "target\csharp-bindings"
$requiredBindgenVersion = "0.9.2+v0.28.3"
$bindgenRepo = "https://github.com/NordSecurity/uniffi-bindgen-cs"
$bindgenRev = "3264197034c028e6c7502159607daf9f238b72c5"

function Require-Command($Name, $Message) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw $Message
    }
}

function Ensure-CSharpBindgen {
    $cmd = Get-Command uniffi-bindgen-cs -ErrorAction SilentlyContinue
    if ($cmd) {
        $version = & $cmd.Source --version
        if ($version -like "*$requiredBindgenVersion*") {
            return
        }
        Write-Host "[rust-core] Found $version; installing pinned $requiredBindgenVersion..." -ForegroundColor Yellow
    } else {
        Write-Host "[rust-core] Installing uniffi-bindgen-cs $requiredBindgenVersion..." -ForegroundColor Yellow
    }

    cargo install uniffi-bindgen-cs --git $bindgenRepo --rev $bindgenRev --locked --force
    Assert-NativeSuccess "C# binding generator installation"
}

function Copy-GeneratedBinding($Destination) {
    Copy-Item $generatedCs $Destination -Force
    # -Encoding UTF8 is required: Windows PowerShell 5 otherwise reads the
    # BOM-less generated file as ANSI and mangles non-ASCII doc comments.
    $content = Get-Content -Raw -Encoding UTF8 $Destination
    $content = $content -replace "[ \t]+(\r?\n)", '$1'
    # uniffi-bindgen-cs 0.9.2 clones every Arc for a normal instance method
    # call, but the Rust ABI borrows those pointers. Borrow for methods; only
    # `Lower` transfers an owned clone to Rust.
    $content = $content -replace 'action\(CloneRustArcPtr\(\)\);', 'action(this.pointer);'
    $content = $content -replace 'return func\(CloneRustArcPtr\(\)\);', 'return func(this.pointer);'
    $content = $content -replace 'protected IntPtr CloneRustArcPtr\(\)', 'internal IntPtr CloneRustArcPtr()'
    $content = $content -replace 'return value\.CallWithPointer\(thisPtr => thisPtr\);', 'return value.CloneRustArcPtr();'
    Set-Content -Path $Destination -Value $content -NoNewline -Encoding utf8
}

Require-Command "cargo" "cargo is not installed or not in PATH. Install Rust first."

if (Get-Command rustup -ErrorAction SilentlyContinue) {
    rustup target add $RustTarget | Out-Host
    Assert-NativeSuccess "Rust target installation"
}

Ensure-CSharpBindgen

if (-not (Test-Path $manifestPath)) {
    throw "Shared Rust manifest not found: $manifestPath"
}

if (-not $SkipBuild) {
    Write-Host "[rust-core] Building meeting-flow-core for $RustTarget..." -ForegroundColor Yellow
    cargo build --release -p meeting-flow-core --manifest-path $manifestPath --target $RustTarget
    Assert-NativeSuccess "Rust core build"
}

$dllPath = Join-Path $sharedRoot "target\$RustTarget\release\meeting_flow_core.dll"
if (-not (Test-Path $dllPath)) {
    throw "Rust DLL not found: $dllPath"
}

New-Item -ItemType Directory -Force -Path $generatedDir, $sharedCsharpBindings, $winuiBindings, $winuiLibraries | Out-Null
Remove-Item (Join-Path $generatedDir "meeting_flow_core.cs") -ErrorAction SilentlyContinue

Push-Location $sharedRoot
try {
    Write-Host "[rust-core] Generating C# bindings..." -ForegroundColor Yellow
    uniffi-bindgen-cs --library $dllPath --out-dir $generatedDir --no-format
    Assert-NativeSuccess "C# binding generation"
}
finally {
    Pop-Location
}

$generatedCs = Join-Path $generatedDir "meeting_flow_core.cs"
if (-not (Test-Path $generatedCs)) {
    throw "Generated binding not found: $generatedCs"
}

Copy-GeneratedBinding (Join-Path $sharedCsharpBindings "meeting_flow_core.cs")
Copy-GeneratedBinding (Join-Path $coreProject "meeting_flow_core.cs")
Copy-GeneratedBinding (Join-Path $winuiBindings "meeting_flow_core.cs")
Copy-Item $dllPath (Join-Path $winuiLibraries "meeting_flow_core.dll") -Force

# The Windows app has two checked-in copies because the portable support
# project and the WinUI executable are built independently. Keep the copies
# byte-identical so a regenerated FFI contract cannot silently land in only one
# project.
$bindingCopies = @(
    (Join-Path $sharedCsharpBindings "meeting_flow_core.cs"),
    (Join-Path $coreProject "meeting_flow_core.cs"),
    (Join-Path $winuiBindings "meeting_flow_core.cs")
)
$bindingHash = (Get-FileHash $bindingCopies[0] -Algorithm SHA256).Hash
foreach ($bindingCopy in $bindingCopies[1..($bindingCopies.Count - 1)]) {
    $copyHash = (Get-FileHash $bindingCopy -Algorithm SHA256).Hash
    if ($copyHash -ne $bindingHash) {
        throw "Generated C# binding copies differ: $($bindingCopies[0]) and $bindingCopy"
    }
}

Remove-Item (Join-Path $coreProject "interview_ai_core.cs") -ErrorAction SilentlyContinue
Remove-Item (Join-Path $winuiBindings "interview_ai_core.cs") -ErrorAction SilentlyContinue
Remove-Item (Join-Path $winuiLibraries "interview_ai_core.dll") -ErrorAction SilentlyContinue

Write-Host "[rust-core] Synced meeting_flow_core.dll and C# bindings." -ForegroundColor Green
