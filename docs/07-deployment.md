# Deployment Guide — Meeting Flow (macOS & Windows)

The deployment strategy covers strict notarization on macOS and MSIX or self-contained bundling on Windows.

---

## 1. macOS Deployment (.app -> .pkg/.dmg)

```
Xcode 15.3+ (required)
macOS 13.0+ (minimum deployment target)
Apple Developer Program membership ($99/year)
```

### Code Signing Extensibility
```xml
<!-- MeetingFlow.entitlements -->
<key>com.apple.security.app-sandbox</key>
<true/>
<key>com.apple.security.device.microphone</key>
<true/>
<key>com.apple.security.network.client</key>
<true/>
```

### Notarization CLI
Apple Notarization must be completed **before** distributing outside the App Store.

```bash
xcrun notarytool submit ./build/MeetingFlow.dmg \
  --apple-id "your@email.com" \
  --team-id "YOURTEAMID" \
  --password "@keychain:notarization-password" \
  --wait
```

---

## 2. Windows Deployment (.exe / .msix)

```
Visual Studio 2022 (v17.9+)
.NET 8 SDK
Windows 10.0.19041.0 minimum target
```

### Configuration Specs
Using `dotnet publish` to create a standalone self-contained release executable, which strips out unneeded libraries, compresses the application size, and embeds the core runtimes so no installer logic is inherently needed.

```powershell
dotnet publish MeetingFlow.Windows.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true
```

### MSIX Packaging / Windows Store
If wrapping up as a universal package:
1. Make sure `appxmanifest` sets explicit App Capabilities:
    - `"microphone"`: Allows background audio loops.
    - `"internetClient"`: Allows Supabase / OpenAI access.
2. Sign the `.msix` with a trusted Authenticode PFX Certificate to bypass Windows SmartScreen warnings on consumer devices.

---

## 3. Supabase Cloud Deployments

1. Ensure the Edge Functions are deployed.
```bash
supabase functions deploy ai-proxy
supabase functions deploy stripe-webhook
```

2. Ensure the remote PostGres database schema, triggers, and migrations are applied properly via the CLI.
```bash
supabase db push
```
