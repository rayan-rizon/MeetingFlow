#!/usr/bin/env bash
# Build, sign, notarize and package a Meeting Flow macOS release.
#
#   VERSION=1.0.0 scripts/release/release-macos.sh      (or: make release VERSION=1.0.0)
#
# Produces dist/release/<version>/:
#   MeetingFlow-<version>.dmg   signed, notarized, stapled — what users download
#   MeetingFlow.app.dSYM        symbols for crash symbolication
#   SHA256SUMS
# and refreshes dist/updates/appcast.xml for Sparkle.
#
# One-time setup is in docs/release-macos.md. Environment:
#   VERSION              required, marketing version (x.y.z)
#   BUILD_NUMBER         default: git commit count; must only ever increase
#   DEVELOPER_ID         default: first "Developer ID Application" identity
#   NOTARY_PROFILE       default: meetingflow-notary (notarytool keychain profile)
#   DOWNLOAD_URL_PREFIX  where the DMGs will be hosted, e.g. https://downloads.meetingflowapp.com/mac/
#   SKIP_NOTARIZE=1      local dry run: sign only, no Apple submission
#   ALLOW_DIRTY=1        allow uncommitted changes (never for a real release)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

APP_NAME="MeetingFlow"
DISPLAY_NAME="Meeting Flow"
BUNDLE_ID="com.meetingflow.app"
INFO_PLIST_SRC="Sources/MeetingFlow/Info.plist"
ENTITLEMENTS="Sources/MeetingFlow/Resources/MeetingFlow.entitlements"
SPARKLE_BIN=".build/artifacts/sparkle/Sparkle/bin"
NOTARY_PROFILE="${NOTARY_PROFILE:-meetingflow-notary}"
MACOS_DEPLOYMENT_TARGET="14.0"

step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# ─── Preflight ────────────────────────────────────────────────────────────────
step "Preflight"

[[ "${VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] || die "set VERSION=x.y.z or x.y.z-beta.n"
RELEASE_CHANNEL="stable"
[[ "$VERSION" == *-beta.* ]] && RELEASE_CHANNEL="beta"
APPCAST_NAME="appcast.xml"
[[ "$RELEASE_CHANNEL" == "beta" ]] && APPCAST_NAME="appcast-beta.xml"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD)}"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || die "BUILD_NUMBER must be an integer"

if [[ -z "${ALLOW_DIRTY:-}" && -n "$(git status --porcelain)" ]]; then
  die "working tree is dirty; commit first so the release maps to one commit (or ALLOW_DIRTY=1)"
fi

if [[ -z "${DEVELOPER_ID:-}" ]]; then
  DEVELOPER_ID="$(security find-identity -v -p codesigning \
    | sed -nE 's/.*"(Developer ID Application: [^"]+)".*/\1/p' | head -n1)"
fi
[[ -n "$DEVELOPER_ID" ]] || die "no 'Developer ID Application' certificate in the keychain (see docs/release-macos.md §1)"

[[ -x "$SPARKLE_BIN/sign_update" ]] || swift package resolve >/dev/null
SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-$("$SPARKLE_BIN/generate_keys" -p 2>/dev/null || true)}"
[[ -n "$SPARKLE_PUBLIC_ED_KEY" ]] || die "no Sparkle signing key in the keychain (see docs/release-macos.md §3)"

if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
    || die "notarytool profile '$NOTARY_PROFILE' missing or invalid (see docs/release-macos.md §2)"
fi

echo "version      $VERSION ($BUILD_NUMBER)"
echo "identity     $DEVELOPER_ID"
echo "commit       $(git rev-parse --short HEAD)"

OUT="dist/release/$VERSION"
APP="$OUT/$APP_NAME.app"
DMG="$OUT/$APP_NAME-$VERSION.dmg"
rm -rf "$OUT"
mkdir -p "$OUT"

# ─── Build ────────────────────────────────────────────────────────────────────
step "Tests"
swift test > "$OUT/tests.log" 2>&1 || { cat "$OUT/tests.log"; die "test suite failed"; }
tail -n 6 "$OUT/tests.log"

step "Release build"
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
swift build -c release \
  -Xlinker -platform_version -Xlinker macos -Xlinker "$MACOS_DEPLOYMENT_TARGET" -Xlinker "$SDK_VERSION"
BIN_DIR="$(swift build -c release --show-bin-path)"

# ─── Assemble the bundle ──────────────────────────────────────────────────────
step "Assemble $APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp "$INFO_PLIST_SRC" "$APP/Contents/Info.plist"
cp "Sources/MeetingFlow/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
make .build/app-icon/Assets.car
cp ".build/app-icon/Assets.car" "$APP/Contents/Resources/Assets.car"

PLIST="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :SUFeedURL https://www.meetingflowapp.com/$APPCAST_NAME" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $SPARKLE_PUBLIC_ED_KEY" "$PLIST"

# SwiftPM resource bundles. The generated Bundle.module accessors look in
# Bundle.main.resourceURL, i.e. Contents/Resources.
for bundle in "$BIN_DIR"/*.bundle; do
  ditto "$bundle" "$APP/Contents/Resources/$(basename "$bundle")"
done

# Embed every @rpath framework the executable links (Sparkle today).
for fw in $(otool -L "$APP/Contents/MacOS/$APP_NAME" | sed -nE 's#^[[:space:]]*@rpath/([^/]+\.framework)/.*#\1#p' | sort -u); do
  src=""
  for dir in "$BIN_DIR" "$BIN_DIR/PackageFrameworks"; do
    [[ -d "$dir/$fw" ]] && { src="$dir/$fw"; break; }
  done
  [[ -n "$src" ]] || die "linked framework $fw not found in build output"
  ditto "$src" "$APP/Contents/Frameworks/$fw"
done

stray="$(otool -L "$APP/Contents/MacOS/$APP_NAME" | grep '@rpath/' | grep -v '\.framework/' || true)"
[[ -z "$stray" ]] || die "executable links @rpath dylibs this script does not embed: $stray"

# Drop build-machine rpaths; only the embedded Frameworks dir and the OS remain.
for rp in $(otool -l "$APP/Contents/MacOS/$APP_NAME" | awk '/LC_RPATH/{getline;getline;print $2}'); do
  case "$rp" in
    /usr/lib/swift|@executable_path/../Frameworks) ;;
    *) install_name_tool -delete_rpath "$rp" "$APP/Contents/MacOS/$APP_NAME" ;;
  esac
done

step "Symbols"
dsymutil "$APP/Contents/MacOS/$APP_NAME" -o "$OUT/$APP_NAME.app.dSYM"
strip -S "$APP/Contents/MacOS/$APP_NAME"

# ─── Sign (inside-out, no --deep) ─────────────────────────────────────────────
step "Code sign"
sign() { codesign --force --timestamp --options runtime --sign "$DEVELOPER_ID" "$@"; }

SPARKLE_FW="$APP/Contents/Frameworks/Sparkle.framework"
if [[ -d "$SPARKLE_FW" ]]; then
  # Order and flags per Sparkle's sandboxing guide.
  sign "$SPARKLE_FW/Versions/B/XPCServices/Installer.xpc"
  sign --preserve-metadata=entitlements "$SPARKLE_FW/Versions/B/XPCServices/Downloader.xpc"
  sign "$SPARKLE_FW/Versions/B/Autoupdate"
  sign "$SPARKLE_FW/Versions/B/Updater.app"
fi
for fw in "$APP/Contents/Frameworks"/*.framework; do
  [[ -d "$fw" ]] && sign "$fw"
done
sign --identifier "$BUNDLE_ID" --entitlements "$ENTITLEMENTS" "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements - --xml "$APP" >/dev/null

# ─── Notarize the app, staple it ──────────────────────────────────────────────
notarize() {
  local file="$1" out
  out="$(xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist)"
  local status id
  status="$(/usr/libexec/PlistBuddy -c 'Print :status' /dev/stdin <<<"$out" 2>/dev/null || true)"
  id="$(/usr/libexec/PlistBuddy -c 'Print :id' /dev/stdin <<<"$out" 2>/dev/null || true)"
  if [[ "$status" != "Accepted" ]]; then
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2
    die "notarization of $(basename "$file") returned '${status:-unknown}'"
  fi
  echo "notarized $(basename "$file") ($id)"
}

if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  step "Notarize app"
  ZIP="$OUT/$APP_NAME-notarize.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP"
  rm -f "$ZIP"
  xcrun stapler staple "$APP"
fi

# ─── DMG ──────────────────────────────────────────────────────────────────────
step "Disk image"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$DISPLAY_NAME" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$DMG" >/dev/null
codesign --force --timestamp --sign "$DEVELOPER_ID" "$DMG"

if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
  step "Notarize disk image"
  notarize "$DMG"
  xcrun stapler staple "$DMG"

  step "Gatekeeper"
  xcrun stapler validate "$APP"
  xcrun stapler validate "$DMG"
  spctl --assess --type execute --verbose=2 "$APP"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
fi

(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" > SHA256SUMS)

# ─── Sparkle appcast ──────────────────────────────────────────────────────────
step "Sparkle appcast"
UPDATES="dist/updates"
[[ "$RELEASE_CHANNEL" == "beta" ]] && UPDATES="dist/updates-beta"
mkdir -p "$UPDATES"
# generate_appcast rebuilds history from the archives it sees, seeded from the
# published appcast so earlier versions stay listed.
[[ -f web/public/$APPCAST_NAME && ! -f "$UPDATES/appcast.xml" ]] && cp web/public/$APPCAST_NAME "$UPDATES/appcast.xml"
cp "$DMG" "$UPDATES/"
[[ -f "$OUT/release-notes.html" ]] && cp "$OUT/release-notes.html" "$UPDATES/$APP_NAME-$VERSION.html"
if [[ -n "${DOWNLOAD_URL_PREFIX:-}" ]]; then
  "$SPARKLE_BIN/generate_appcast" --download-url-prefix "$DOWNLOAD_URL_PREFIX" "$UPDATES"
  echo "appcast: $UPDATES/appcast.xml (publish as $APPCAST_NAME)"
else
  echo "DOWNLOAD_URL_PREFIX not set — skipped appcast generation"
fi

# ─── Optional: Sentry symbols ─────────────────────────────────────────────────
if command -v sentry-cli >/dev/null && [[ -n "${SENTRY_AUTH_TOKEN:-}" ]]; then
  step "Upload dSYM to Sentry"
  sentry-cli debug-files upload --include-sources "$OUT/$APP_NAME.app.dSYM"
fi

step "Done"
echo "  $DMG"
cat "$OUT/SHA256SUMS"
cat <<EOF

Publish:
  1. Upload $(basename "$DMG") to ${DOWNLOAD_URL_PREFIX:-<your download host>}
  2. cp $UPDATES/appcast.xml web/public/$APPCAST_NAME && deploy the website
  3. Point NEXT_PUBLIC_DESKTOP_DOWNLOAD_MAC at the DMG URL
  4. git tag v$VERSION && git push origin v$VERSION
EOF
