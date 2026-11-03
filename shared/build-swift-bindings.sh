#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Regenerate the macOS Swift bindings for the shared Rust core.
#
# Run this after ANY change to shared/crates/core. It:
#   1. Builds the Rust core (release) → libmeeting_flow_core.{a,dylib}
#   2. Regenerates the UniFFI Swift glue (uniffi 0.28.3, library mode)
#   3. Updates the checked-in MeetingFlowCoreFFI.xcframework (in-place: swaps the
#      static lib + FFI header/modulemap, preserves Info.plist + module.modulemap
#      + the empty .c stub) and the high-level Swift source.
#
# Then rebuild the macOS app (`swift build`) to pick up the changes.
#
# Requirements: rustup target aarch64-apple-darwin, cargo, Xcode CLT.
# Single-arch (arm64) to match the checked-in xcframework. Add x86_64 / a second
# xcframework slice here if Intel support is reintroduced.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

SHARED_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="$SHARED_DIR/Cargo.toml"
CORE_LIB="$SHARED_DIR/target/release/libmeeting_flow_core"
PKG="$SHARED_DIR/bindings/swift/MeetingFlowCore"
XCF_SLICE="$PKG/MeetingFlowCoreFFI.xcframework/macos-arm64"
SWIFT_SRC="$PKG/Sources/MeetingFlowCore"
GEN_DIR="$(mktemp -d)"
trap 'rm -rf "$GEN_DIR"' EXIT

# uniffi-bindgen library mode runs `cargo metadata` in the CWD — must be inside
# the Rust workspace, else it fails with "error running cargo metadata".
cd "$SHARED_DIR"

echo "→ [1/4] cargo build --release -p meeting-flow-core"
cargo build --release -p meeting-flow-core --manifest-path "$MANIFEST"

echo "→ [2/4] uniffi-bindgen generate (swift, library mode)"
# Avoid a platform-dependent formatter, then normalize trailing whitespace
# consistently with the repository's whitespace checks.
cargo run --release --bin uniffi-bindgen --manifest-path "$MANIFEST" -- \
    generate --library "$CORE_LIB.dylib" --language swift --out-dir "$GEN_DIR" --no-format

for generated_source in "$GEN_DIR/meeting_flow_core.swift" "$GEN_DIR/meeting_flow_coreFFI.h"; do
    awk '{ sub(/[[:blank:]]+$/, ""); print }' "$generated_source" > "$generated_source.normalized"
    mv "$generated_source.normalized" "$generated_source"
done

echo "→ [3/4] update xcframework slice (static lib + FFI headers)"
cp "$CORE_LIB.a"                              "$XCF_SLICE/libmeeting_flow_core.a"
cp "$GEN_DIR/meeting_flow_coreFFI.h"          "$XCF_SLICE/Headers/meeting_flow_coreFFI.h"
cp "$GEN_DIR/meeting_flow_coreFFI.modulemap"  "$XCF_SLICE/Headers/meeting_flow_coreFFI.modulemap"

echo "→ [4/4] update high-level Swift glue"
cp "$GEN_DIR/meeting_flow_core.swift"         "$SWIFT_SRC/meeting_flow_core.swift"
cp "$GEN_DIR/meeting_flow_coreFFI.h"          "$SWIFT_SRC/meeting_flow_coreFFI.h"
cp "$GEN_DIR/meeting_flow_coreFFI.modulemap"  "$SWIFT_SRC/meeting_flow_coreFFI.modulemap"

echo "✓ Swift bindings regenerated. Now: swift build (from repo root) to compile the app."
