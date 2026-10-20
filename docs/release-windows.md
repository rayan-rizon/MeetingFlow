# Release Windows from the website

Meeting Flow distributes a signed, self-contained Windows x64 Setup.exe from
its own download domain. Velopack installs the app and updates it from the same
Cloudflare R2 bucket. Microsoft Store publication is not part of this process.

## Files and URLs

| Purpose | URL |
| --- | --- |
| Website download button | `https://downloads.meetingflowapp.com/windows/MeetingFlow-win-x64-Setup.exe` |
| Installer checksum | Same URL with `.sha256` appended |
| Update feed | `https://downloads.meetingflowapp.com/windows/releases.win-x64.json` |

The R2 bucket is `meetingflow-downloads`. Versioned update packages are uploaded
before the stable installer and feed so clients cannot see a feed with missing
assets. Immutable packages are cached; the stable installer, checksum and feed
use `no-cache`. Keep historical update packages for existing clients.

## 1. Set up the publisher identity

Obtain a publicly trusted code-signing certificate suitable for the publisher's
country and individual/company status. A certificate authority validates that
identity. Its private key is kept in a hardware token or supported cloud signing
provider; it is not a website TLS certificate and must not be committed.

Install the provider's Windows signing integration, authenticate to its token or
cloud service, and make the certificate available in `Cert:/CurrentUser/My` or
`Cert:/LocalMachine/My`. The release scripts use SignTool and accept the
certificate's SHA-1 thumbprint; file signatures and timestamps use SHA-256.

```powershell
Get-ChildItem Cert:/CurrentUser/My, Cert:/LocalMachine/My -CodeSigningCert |
  Select-Object Subject, Thumbprint, NotAfter, HasPrivateKey
```

The only identity currently available on this machine is the self-signed
development certificate. It cannot provide public publisher trust. A public
installer build fails before compilation when the supplied certificate is
untrusted, expired, missing its private key, or not valid for code signing.

Microsoft Artifact Signing currently limits individual enrollment to the US and
Canada. A Bangladesh-based individual needs an eligible certificate authority
instead. Certum lists Standard Code Signing for individuals and companies;
country eligibility, final price, cloud/token costs and identity requirements
must be confirmed before purchase. No certificate purchase has been authorized.

## 2. Build and sign

From the repository root, in PowerShell with Visual Studio and the Windows SDK:

```powershell
./windows/scripts/publish-windows.ps1 -Version 1.0.0 -SignThumbprint YOUR_CERTIFICATE_THUMBPRINT
```

This runs verification, publishes the self-contained app and app-local native
dependencies, signs first-party binaries, builds/signs the Velopack installer,
and writes the installer checksum. Output defaults to
`artifacts/windows/releases/`. Use a higher `x.y.z` version for every release.

For private packaging verification only, `-AllowUntrustedSigningForTesting`
allows a development certificate; use a separate `-UpdateOutputDirectory` under
`artifacts/windows/private-installer-test/`. Such files cannot pass public-upload
validation. Never enable the website download for those test files.

## 3. Verify the installed app

Complete [the Windows release checks](windows-release-verification.md), including
a clean-machine installation, browser sign-in callbacks, microphone and system
audio, selected-window capture, reports, and an update from an older installer.
The existing developer-machine and policy test results do not certify a clean
installed release. CodeScene review also requires reauthorizing its expired token.

## 4. Validate and publish

```powershell
./windows/scripts/publish-windows-updates.ps1 -ValidateOnly
npx wrangler@4 login
./windows/scripts/publish-windows-updates.ps1
```

The first command performs no uploads. Validation requires a trusted installer
signature, a full update package, safe package filenames, matching package
sizes/hashes, and a matching installer checksum when present. The uploader does
not delete earlier packages from R2.

After upload, verify the public installer, checksum and feed respond correctly;
compare a freshly downloaded installer's SHA-256 with the published checksum.

## 5. Enable the website download

The app's stable Windows URL is the default in `web/lib/config.ts`. An explicit
`NEXT_PUBLIC_DESKTOP_DOWNLOAD_WINDOWS` override remains supported. Before launch,
`NEXT_PUBLIC_DESKTOP_WINDOWS_READY` stays `false` or unset so the site cannot
advertise an unpublished installer.

After successful release verification and upload, set:

```dotenv
NEXT_PUBLIC_DESKTOP_DOWNLOAD_WINDOWS=https://downloads.meetingflowapp.com/windows/MeetingFlow-1.0.0-win-x64-Setup.exe
NEXT_PUBLIC_DESKTOP_WINDOWS_VERSION=1.0.0
NEXT_PUBLIC_DESKTOP_WINDOWS_READY=true
```

Use the actual release version and immutable URL printed by the uploader, not
these example values. `website-release.json` binds that version and filename to
the installer's SHA-256. The uploader validates it and publishes the immutable
installer before the mutable update aliases. Updating a mutable installer alias
alone cannot change the version attributed to a website download.

Rebuild and deploy the website: Next.js embeds these public values at build time.
On Windows, verify the main download button points to Setup.exe, the install
instructions describe Windows, and the requirements advertise x64 only. The
current site deployment configuration is Cloudflare Workers (`web/wrangler.jsonc`).

## Cleanup and current status

The abandoned local MSIX packaging script, Store listing documents, duplicate
Store packages, older Windows candidate and 0.0.1 packaging test outputs were
removed from the workspace (generated artifacts were moved to the Windows Recycle Bin). The latest `20261015-173220` payload and original QA evidence were
preserved. The unused remote Store draft is not a website release.

The direct-download code is prepared; the website remains gated until trusted
signing and release verification are complete. No unsigned/self-signed installer
has been published by this workflow.

References: [Velopack distribution](https://docs.velopack.io/packaging/overview),
[Artifact Signing enrollment](https://learn.microsoft.com/en-us/azure/artifact-signing/quickstart),
[Certum signing options](https://www.certum.eu/en/code-signing-certificates/),
[SmartScreen reputation](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation).
