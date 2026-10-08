#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
mkdir -p "$TEST_DIR/Resources"
printf 'binary' > "$TEST_DIR/MeetingFlow"
printf 'plist' > "$TEST_DIR/Info.plist"
printf 'icon-v1' > "$TEST_DIR/Resources/AppIcon.icns"

hash_inputs() {
  bash "$ROOT_DIR/scripts/bundle-input-hash.sh" \
    "$TEST_DIR/MeetingFlow" "$TEST_DIR/Info.plist" "$TEST_DIR/Resources"
}

original="$(hash_inputs)"
test "$original" = "$(hash_inputs)"
printf 'icon-v2' > "$TEST_DIR/Resources/AppIcon.icns"
icon_change="$(hash_inputs)"
test "$original" != "$icon_change"
printf 'plist-v2' > "$TEST_DIR/Info.plist"
test "$icon_change" != "$(hash_inputs)"
rm "$TEST_DIR/Resources/AppIcon.icns"
test "$original" != "$(hash_inputs)"
rm "$TEST_DIR/MeetingFlow"
if hash_inputs >/dev/null 2>&1; then
  echo "FAIL: missing executable was accepted" >&2
  exit 1
fi
echo "PASS: stable inputs, icon-only change, plist change, deletion, and missing input"
