# Releasing the macOS app

Meeting Flow ships outside the Mac App Store as a **Developer ID–signed,
notarized, stapled DMG** with **Sparkle** auto-updates. This is how most Mac
apps with their own billing ship. The App Store would require Apple in-app
purchase in place of Stripe, and Apple's review of a meeting overlay is a
product risk.

`make release VERSION=x.y.z` does the whole pipeline:
tests → release build → bundle assembly → inside-out signing (hardened runtime
and timestamp) → notarize and staple the app → DMG → notarize and staple the
DMG → Gatekeeper assessment → SHA-256 → Sparkle appcast.

`make bundle-release` is still an **Apple Development** build for local use.
Gatekeeper rejects it on every other Mac.

---

## One-time setup

### 1. Developer ID Application certificate

Only the Account Holder can create this certificate.

1. In Xcode, open **Settings → Accounts**, select the team (`Z7X8K952S3`), then choose **Manage Certificates…**.
2. Click **+**, then choose **Developer ID Application**.
3. Confirm the certificate is in your keychain:
   ```bash
   security find-identity -v -p codesigning | grep "Developer ID Application"
   ```
4. Export it from Keychain Access as a `.p12` and store the file with its
   password in your password manager. If you lose it, you have to create a new
   certificate, and the new one does not have the same signing history.

### 2. Notarization credentials

1. Create an app-specific password at <https://account.apple.com>, under
   **Sign-In and Security → App-Specific Passwords**.
2. Store it in the keychain under the profile name the script expects. The
   command prompts for the password:
   ```bash
   xcrun notarytool store-credentials meetingflow-notary --apple-id "<your Apple ID email>" --team-id Z7X8K952S3
   ```

### 3. Sparkle update-signing key

```bash
.build/artifacts/sparkle/Sparkle/bin/generate_keys
```

This stores an EdDSA private key in your login keychain. The script embeds the
public half as `SUPublicEDKey` in each release. **Back the private key up
immediately:**

```bash
.build/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle-private.key
```

Put that file in your password manager, then delete it from disk. **If you lose
this key, installed copies can never be updated again.** Users would have to
reinstall by hand.

### 4. Hosting (Cloudflare R2)

| What | Where |
|---|---|
| `appcast.xml` | `web/public/appcast.xml`, served at `https://www.meetingflowapp.com/appcast.xml` (`SUFeedURL` in `Info.plist`) |
| DMGs | R2 bucket `meetingflow-downloads`, under `mac/`, public at `https://downloads.meetingflowapp.com/mac/` |

1. Create a Cloudflare account. Then go to **R2 → Create bucket** and name it
   `meetingflow-downloads`.
2. Open the bucket, go to **Settings → Public access → Custom domain**, and add
   `downloads.meetingflowapp.com`. This needs the domain's DNS on Cloudflare.
   If it isn't, enable the `r2.dev` URL instead and use that as
   `DOWNLOAD_URL_PREFIX`.
3. Run `npx wrangler login` once on the release Mac.
4. Set `NEXT_PUBLIC_DESKTOP_DOWNLOAD_MAC=https://downloads.meetingflowapp.com/mac/MeetingFlow-latest.dmg`
   in Vercel. `make publish` refreshes that file on every release, so the link
   never changes.

---

## Every release

1. Make sure `main` is green and committed. The script refuses to run on a
   dirty tree, so every build maps to exactly one commit.
2. Optionally, write `dist/release/<version>/release-notes.html`. Sparkle shows
   it in the update dialog.
3. Build:
   ```bash
   DOWNLOAD_URL_PREFIX=https://downloads.meetingflowapp.com/mac/ make release VERSION=1.0.0
   ```
   The build number defaults to the git commit count. It must only ever go up,
   because Sparkle compares `CFBundleVersion`.
4. Publish:
   ```bash
   make publish VERSION=1.0.0
   ```
   This uploads the versioned DMG and `MeetingFlow-latest.dmg` to R2, and
   stages `web/public/appcast.xml`. It refuses to upload a DMG that isn't
   notarized. Then:
   - Commit `web/public/appcast.xml` and deploy the site. Existing installs see
     the update at that point.
   - Upload `dist/release/<v>/MeetingFlow.app.dSYM` to Sentry. The script does
     this itself when `sentry-cli` and `SENTRY_AUTH_TOKEN` are available.
   - `git tag v<version> && git push origin v<version>`
5. Check the release on a Mac that has never run a dev build. A browser
   download is what sets the quarantine flag.
   - Download the DMG from the website, open it, and drag the app to
     Applications. It should launch with no "unidentified developer" or
     "damaged" dialog.
   - Microphone and Screen Recording prompts appear, and sign-in via the
     `meetingflow://` callback works.
   - Start a real meeting and confirm the transcript and answers work.
   - Installing the previous version and choosing **Check for Updates…** should
     offer this one.

A local run without Apple submission checks the build, bundle and signing
steps:

```bash
ALLOW_DIRTY=1 SKIP_NOTARIZE=1 DEVELOPER_ID="Apple Development: …" SPARKLE_PUBLIC_ED_KEY=test VERSION=0.0.0 scripts/release/release-macos.sh
```

## Rollback

Sparkle never downgrades. To pull a bad release, remove its `<item>` from
`appcast.xml` so no one else receives it. Then ship a fix with a **higher**
version and build number.

## Constraints

- Automatic checks run at launch and every four hours. Automatic downloading
  defaults to enabled; Sparkle preserves user overrides. See
  [automatic desktop updates](automatic-updates.md) for both platforms.

- **Apple silicon only.** The Rust core xcframework is built `macos-arm64`
  only. Supporting Intel means adding `x86_64-apple-darwin` to the core build
  and producing a universal binary.
- **Minimum macOS 14.** This is `LSMinimumSystemVersion` and the linker
  deployment target.
- **Sandboxed.** New entitlements (for example, writing outside Downloads)
  have to be added to `MeetingFlow.entitlements`. The Sparkle `-spks`/`-spki`
  mach-lookup exceptions must stay.

## Beta releases

Use `VERSION=1.0.1-beta.1` (increment the beta number for later builds).
The release script embeds `https://www.meetingflowapp.com/appcast-beta.xml`
and builds the feed in `dist/updates-beta/`. Publish uploads the versioned
DMG and `MeetingFlow-beta-latest.dmg`, then stages `web/public/appcast-beta.xml`.
Stable `appcast.xml` and `MeetingFlow-latest.dmg` remain unchanged.
Update `web/lib/config.ts` with the published beta URL and `macVersion`,
keep the macOS release marked beta in `web/lib/downloads.ts`, and deploy the
website after verifying the uploaded artifact. Beta and stable builds share
application identity and user data; installing a beta replaces the installed app.
