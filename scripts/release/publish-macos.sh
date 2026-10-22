#!/usr/bin/env bash
# Upload a built release to Cloudflare R2 and stage the Sparkle appcast.
#
#   VERSION=1.0.0 scripts/release/publish-macos.sh     (or: make publish VERSION=1.0.0)
#
# Run after `make release`. Uploads to the bucket:
#   mac/MeetingFlow-<version>.dmg   immutable, referenced by the appcast
#   mac/MeetingFlow-latest.dmg      stable link for the website's Download button
# Beta versions use a separate beta alias and appcast-beta.xml.
# Then copies the matching appcast to web/public/ (deploy the
# site to publish it).
#
# Environment:
#   VERSION     required
#   R2_BUCKET   default: meetingflow-downloads
# Requires `npx wrangler login` once (see docs/release-macos.md §4).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

[[ "${VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] || die "set VERSION=x.y.z or x.y.z-beta.n"
R2_BUCKET="${R2_BUCKET:-meetingflow-downloads}"
DMG="dist/release/$VERSION/MeetingFlow-$VERSION.dmg"
APPCAST="dist/updates/appcast.xml"
APPCAST_NAME="appcast.xml"
LATEST_NAME="MeetingFlow-latest.dmg"
if [[ "$VERSION" == *-beta.* ]]; then
  # generate_appcast names its output after the feed URL the app was built
  # with, so the beta feed is appcast-beta.xml. The old appcast.xml beside it
  # is stale and never lists the new build.
  APPCAST="dist/updates-beta/appcast-beta.xml"
  APPCAST_NAME="appcast-beta.xml"
  LATEST_NAME="MeetingFlow-beta-latest.dmg"
fi
UPDATES_DIR="$(dirname "$APPCAST")"

[[ -f "$DMG" ]] || die "$DMG not found — run make release VERSION=$VERSION first"
xcrun stapler validate "$DMG" >/dev/null 2>&1 || die "$DMG is not notarized/stapled; refusing to publish"
[[ -f "$APPCAST" ]] || die "$APPCAST missing — rerun make release with DOWNLOAD_URL_PREFIX set"
grep -q "MeetingFlow-$VERSION.dmg" "$APPCAST" || die "appcast does not list $VERSION"

if command -v wrangler >/dev/null; then WRANGLER=(wrangler); else WRANGLER=(npx --yes wrangler@4); fi
"${WRANGLER[@]}" whoami >/dev/null 2>&1 || die "wrangler is not logged in — run: npx wrangler login"

put() {
  "${WRANGLER[@]}" r2 object put "$R2_BUCKET/$1" --remote --file "$DMG" \
    --content-type application/x-apple-diskimage --cache-control "$2"
}
put "mac/MeetingFlow-$VERSION.dmg" "public, max-age=31536000, immutable"
put "mac/$LATEST_NAME"   "public, max-age=300"

# The appcast offers delta updates (a few MB instead of the whole DMG) from
# earlier builds. They were never uploaded, so every delta 404'd and Sparkle had
# to fail over to the full download.
BUILD="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "dist/release/$VERSION/MeetingFlow.app/Contents/Info.plist")"
for delta in "$UPDATES_DIR"/MeetingFlow"$BUILD"-*.delta; do
  [[ -f "$delta" ]] || continue
  "${WRANGLER[@]}" r2 object put "$R2_BUCKET/mac/$(basename "$delta")" --remote --file "$delta" \
    --content-type application/octet-stream --cache-control "public, max-age=31536000, immutable"
done

cp "$APPCAST" web/public/$APPCAST_NAME
echo
echo "Uploaded $VERSION to r2://$R2_BUCKET/mac/"
echo "Staged web/public/$APPCAST_NAME — commit it and deploy the website to ship the update."
