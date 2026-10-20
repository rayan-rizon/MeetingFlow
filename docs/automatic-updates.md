# Automatic desktop updates

Both release apps check at launch and every four hours. Downloads run in the
background. Development builds do not update themselves.

## macOS

Sparkle was already integrated with a signed appcast, release tooling, and
**Check for Updates** commands. `SUAutomaticallyUpdate` now defaults to true,
so eligible updates download and install automatically through Sparkle's
normal installation cycle. Sparkle retains any user override of its settings.
The app presents the staged update itself: Sparkle's scheduled-update window is
suppressed (gentle reminders), and `UpdateService` tracks checking, downloading,
ready and failed states. When an update is staged, Settings shows an **Update
ready · Restart** banner above the account card, **Settings → About** shows
**Restart to Update**, and the menu items read **Restart to Update to X**. Restart
installs through Sparkle's immediate-install handler and relaunches; during a
running meeting it only explains that the update installs at the next quit.
Nothing is downloaded from the website. The signed release must contain
`SUPublicEDKey`; local development bundles remain disabled and only report the
newest published version on their channel (beta builds follow the beta feed). See [the macOS release procedure](release-macos.md).

## Windows

The WinUI app uses Velopack 1.2.161. Installed releases check
`https://downloads.meetingflowapp.com/windows/releases.win-x64.json` and
download packages from the same directory. Downgrades are disabled. Velopack
verifies package checksums; the feed is served over HTTPS.
The website installer release procedure is in [release-windows.md](release-windows.md).

Updates apply when the user quits. The tray's update item shows checking,
failure/retry, up-to-date, and downloaded states. Once an update is ready,
clicking the item restarts the app only if no meeting is running. During a
meeting it displays that installation will wait for quit. A failed download
retries at the next check. If shutdown interrupts a download, the app cancels
it rather than applying an incomplete package. Velopack also applies already
downloaded pending updates at the next launch.

Existing ZIP copies need **one manual installation** of the new Setup.exe.
There is no updater in those previously distributed binaries. Local builds and
the original ZIP payload remain usable without a feed; their tray item explains
that updates require the installer. UI review runs skip the updater.

### Build

```powershell
./windows/scripts/publish-windows.ps1 -Version 1.0.0 -SignThumbprint <certificate-thumbprint>
```

The existing verification and self-contained publish pipeline runs first.
The script restores the pinned `vpk` tool from `.config/dotnet-tools.json`,
signs the payload and installer, and emits the installer, packages, and feed in
`artifacts/windows/releases/`. `-UpdateOutputDirectory` overrides this directory.
Keep the directory between releases so package history and delta generation
are preserved. Increment the version for each release. Use the same package ID
(`MeetingFlow`) and channel (`win-x64`) for every Windows x64 release.

Omit `-Version` to generate only the existing ZIP candidate. Public releases
need a trusted code-signing certificate. A self-signed certificate can validate
local packaging with `-AllowUntrustedSigningForTesting`, but the upload script
rejects an untrusted installer. Both CurrentUser and LocalMachine personal
certificate stores are supported; the signing key must be accessible.

### Publish

After completing the [Windows release checks](windows-release-verification.md):

```powershell
npx wrangler@4 login
./windows/scripts/publish-windows-updates.ps1 -ValidateOnly
./windows/scripts/publish-windows-updates.ps1
```

The script validates the installer signature and every feed package's size and
SHA-256, uploads packages to `meetingflow-downloads/windows/`, then uploads the
stable `MeetingFlow-win-x64-Setup.exe` and finally the feed with `no-cache`.
The installer's SHA-256 checksum is published beside it as `.exe.sha256`.
This uses the same R2 bucket/custom domain as macOS. `-ReleaseDirectory` selects
an alternate local artifact directory. Set the website's Windows download URL
to `https://downloads.meetingflowapp.com/windows/MeetingFlow-win-x64-Setup.exe`.

Build/upload scripts do not provision hosting or change website configuration.
Until a real release and feed are uploaded, automatic checks report a retryable
failure. ARM64 update distribution needs its own native-core build, installer,
channel and feed before it can be enabled.

### Release verification

1. Install an older signed Setup.exe on a clean supported Windows machine.
2. Publish a higher version and start the installed app. Confirm its tray item
   becomes **Update ready** without manual download.
3. Start a meeting and click the update item. The meeting must continue.
4. Quit and relaunch. Confirm the higher version runs and sign-in, preferences,
   transcripts, URL callbacks and hotkeys are preserved.
5. Repeat with the explicit tray restart while idle. Confirm the app relaunches.
6. Repeat offline and interrupt a download. The current version must stay usable
   and subsequent checks must recover.

References: [Velopack integration](https://docs.velopack.io/getting-started/csharp),
[update installation API](https://docs.velopack.io/reference/cs/Velopack/UpdateManager),
[Sparkle settings](https://sparkle-project.org/documentation/customization/).
