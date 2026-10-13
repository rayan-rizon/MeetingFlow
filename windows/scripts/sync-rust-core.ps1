Param(
    [ValidateSet("x86_64-pc-windows-msvc", "aarch64-pc-windows-msvc")]
    [string]$RustTarget = "x86_64-pc-windows-msvc",
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"

function Assert-NativeSuccess([string]$Step) {
    if ($LASTEXITCODE -ne 0) { throw "$Step failed (exit code $LASTEXITCODE)." }
}

# cargo, rustup and uniffi-bindgen-cs all report ordinary progress on stderr.
# Under `$ErrorActionPreference = "Stop"` Windows PowerShell promotes any native
# stderr line to a terminating NativeCommandError, which aborted this script on
# successful no-op steps. Run native tools through here: stderr is echoed as
# plain text and the step is judged by its exit code alone.
function Invoke-NativeStep {
    param(
        [Parameter(Mandatory = $true)][string]$Step,
        [Parameter(Mandatory = $true)][string]$Executable,
        [string[]]$Arguments = @()
    )
    $ErrorActionPreference = "Continue"
    & $Executable @Arguments 2>&1 | ForEach-Object { Write-Host "[rust-core] $_" }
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

    Invoke-NativeStep "C# binding generator installation" "cargo" @(
        "install", "uniffi-bindgen-cs", "--git", $bindgenRepo,
        "--rev", $bindgenRev, "--locked", "--force"
    )
}

function Copy-GeneratedBinding($Destination) {
    # -Encoding UTF8 is required: Windows PowerShell 5 otherwise reads the
    # BOM-less generated file as ANSI and mangles non-ASCII doc comments.
    $content = Get-Content -Raw -Encoding UTF8 $generatedCs
    $content = $content -replace "[ \t]+(\r?\n)", '$1'
    # DO NOT reintroduce a "methods borrow `this.pointer`" rewrite here.
    #
    # An earlier revision replaced `action(CloneRustArcPtr())` with
    # `action(this.pointer)` inside `CallWithPointer`, on the theory that the
    # Rust ABI borrows the pointer. It does not: UniFFI's method scaffolding
    # *consumes* one strong reference per call, which is exactly why the
    # generator clones the Arc first. Borrowing dropped the object's last
    # strong reference on the first method call, so every subsequent call on a
    # long-lived shared-core object (SystemPromptCache, CircuitBreaker,
    # RateLimitManager, VADProcessor, ConversationContextManager, ...) read
    # freed memory. It presented as silently wrong results when the freed block
    # was still intact and as an 0xC0000005 access violation once the allocator
    # reused it â€” see `SystemPromptCacheTests` and
    # `RustArcLifetimeTests.CoreObject_SurvivesGarbageCollectionBetweenCalls`,
    # which crashed the test host until the rewrite was removed.
    $content = $content -replace 'protected IntPtr CloneRustArcPtr\(\)', 'internal IntPtr CloneRustArcPtr()'
    # `Lower` genuinely does transfer ownership to Rust, and upstream 0.9.2
    # hands over the raw pointer without cloning. That one is a real fix.
    $content = $content -replace 'return value\.CallWithPointer\(thisPtr => thisPtr\);', 'return value.CloneRustArcPtr();'
    # UTF-8 with NO byte-order mark. `Set-Content -Encoding utf8` emits a BOM on
    # Windows PowerShell 5.1 but not on pwsh/macOS, so regenerating on the two
    # platforms produced files that differed by three bytes and churned the diff.
    if ([System.IO.File]::Exists($Destination) -and
        [System.IO.File]::ReadAllText($Destination, [System.Text.Encoding]::UTF8) -ceq $content) {
        return
    }
    # Publish the already-patched contract atomically. Copying the raw binding
    # first both exposed the unsafe Arc lowering briefly and triggered Roslyn's
    # memory-mapped-source watcher before the second write could finish.
    $temporaryBinding = $Destination + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [System.IO.File]::WriteAllText($temporaryBinding, $content, (New-Object System.Text.UTF8Encoding($false)))
        if ([System.IO.File]::Exists($Destination)) {
            [System.IO.File]::Replace($temporaryBinding, $Destination, [NullString]::Value)
        } else {
            [System.IO.File]::Move($temporaryBinding, $Destination)
        }
    } finally {
        if ([System.IO.File]::Exists($temporaryBinding)) { [System.IO.File]::Delete($temporaryBinding) }
    }
}

Require-Command "cargo" "cargo is not installed or not in PATH. Install Rust first."

if (Get-Command rustup -ErrorAction SilentlyContinue) {
    Invoke-NativeStep "Rust target installation" "rustup" @("target", "add", $RustTarget)
}

Ensure-CSharpBindgen

if (-not (Test-Path $manifestPath)) {
    throw "Shared Rust manifest not found: $manifestPath"
}

if (-not $SkipBuild) {
    Write-Host "[rust-core] Building meeting-flow-core for $RustTarget..." -ForegroundColor Yellow
    Invoke-NativeStep "Rust core build" "cargo" @(
        "build", "--release", "-p", "meeting-flow-core",
        "--manifest-path", $manifestPath, "--target", $RustTarget
    )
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
    Invoke-NativeStep "C# binding generation" "uniffi-bindgen-cs" @(
        "--library", $dllPath, "--out-dir", $generatedDir, "--no-format"
    )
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
