#!/usr/bin/env bash
# Deterministic STT gates. Physical-device/provider approval remains separate.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

report_dir="$PWD/out/stt-validation/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$report_dir"
run_check() {
    local name="$1"
    shift
    "$@" 2>&1 | tee "$report_dir/$name.log"
}

run_check rust cargo test --locked --manifest-path shared/Cargo.toml
platform="$(uname -s)"
if [[ "$platform" == Darwin ]]; then
    # OS Keychain prompts are interactive; this is an unattended STT gate.
    run_check swift swift test --skip KeychainServiceTests
    native_name=libmeeting_flow_core.dylib
elif [[ "$platform" == MINGW* || "$platform" == MSYS* || "$platform" == CYGWIN* ]]; then
    native_name=meeting_flow_core.dll
else
    native_name=libmeeting_flow_core.so
fi
if [[ "$platform" == Darwin ]]; then
    # The test host dynamically loads this library. Xcode 27 can emit a
    # chained-fixup dylib with a misaligned LINKEDIT string pool on macOS.
    run_check native-core cargo rustc --release --locked --manifest-path shared/Cargo.toml \
        -p meeting-flow-core --lib -- -C link-arg=-Wl,-no_fixup_chains
else
    run_check native-core cargo build --release --locked --manifest-path shared/Cargo.toml -p meeting-flow-core
fi
# First-frame neural processing must meet the budget of the shipped optimized
# core. Debug inference is allowed to fail open, so test cold start separately.
run_check neural-startup cargo test --release --locked --manifest-path shared/Cargo.toml -p meeting-flow-core selected_neural_preview_warms_without_enabling_capture
# NativeCoreSetup installs this resolver before parallel tests touch FFI.
export MEETING_FLOW_CORE_LIBRARY="$PWD/shared/target/release/$native_name"
run_check windows-policy dotnet test windows/MeetingFlow.PolicyTests/MeetingFlow.PolicyTests.csproj --configuration Release
run_check windows-recovery dotnet test windows/MeetingFlow.RecoveryTests/MeetingFlow.RecoveryTests.csproj --configuration Release
run_check whitespace git diff --check
run_check staged-whitespace git diff --cached --check
printf 'STT automated gates passed. Evidence: %s\n' "$report_dir"
