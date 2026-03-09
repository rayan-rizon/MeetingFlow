# Security Protocols — Meeting Flow

> **Security Philosophy:** Minimize data exposure. Process sensitive routing locally via secure proxies. Store auth tokens securely. Route external logic through authenticated Supabase Edge Functions.

---

## Threat Model

| Threat | Risk | Mitigation |
|---|---|---|
| API Key Exposure | High | Third-party keys stay server-side in Supabase Edge Functions; clients only persist Supabase session tokens in OS credential stores. |
| Network Traffic Analysis | Medium | Forced HTTPS/TLS 1.3 |
| Unauthenticated Exploitation | High | Strict RLS (Row Level Security) and JWT Claims validation on Edge Functions. |
| OAuth callback injection | High | Google OAuth callbacks are accepted only for a pending login and must match a stored `state` nonce. |
| Local account crossover | Medium | Sessions, response cache, and saved profiles are stored in per-user local scopes and detached on sign-out. |
| LAN companion hijack | High | Mobile Sync only runs for authenticated users and requires a per-launch pairing secret in the companion URL and WebSocket handshake. |
| Screen recording detection | Low | Floating/Transparent Window (SwiftUI NSPanel / WPF AllowsTransparency). |
| Audio feed interception | Medium | Audio buffers never written to disk. Clipped dynamically in memory prior to proxy streaming. |
| Reverse engineering | Low | Code obfuscation + binary stripping |

---

## 1. Authentication & Session Management

All client requests to APIs rely on **Supabase Authentication JWTs**.

```swift
kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
```

- macOS stores Supabase tokens in Keychain with device-local accessibility.
- Windows stores Supabase tokens and the pending OAuth `state` in Windows Credential Manager.
- Windows Google OAuth callbacks are rejected unless a login is in progress and the returned `state` matches the stored nonce.

### Edge Function Flow
- **Never** hardcode third-party keys (OpenAI, Stripe).
- Only Supabase Anon Key and Project URL are injected.
- A user must authenticate to receive a JWT containing their User ID (`sub`) and role.
- The Edge function verifies `sub` to fetch usage limits and charge Stripe or increment the DB usage table via Admin keys securely server-side.
- Clients also clamp the selected Gemini model to the active plan and preflight monthly usage before starting billable Gemini or cloud-STT requests. The backend remains the final billing authority.

---

## 2. Data Storage & Privacy

### No Raw Data Logs
- Logs omit raw base64 or audio payloads.
- **Never** save `WAV` arrays or `PCM` frames to local disks.
- Local sessions, response cache, and profiles are stored under per-user account scopes:
  - macOS: `~/Library/Application Support/MeetingFlow/accounts/<scope>/...`
  - Windows: `%AppData%/MeetingFlow/accounts/<scope>/...`
- Signing out detaches the authenticated scope from the UI.
- Wipe flows remove scoped sessions, response cache, profiles, auth tokens, and companion state.

### Excluded from Backups
To protect locally cached transcripts or AI hints, cache DB files have flags set to exclude them from iCloud/Time Machine.
```swift
// For macOS:
var resourceValues = URLResourceValues()
resourceValues.isExcludedFromBackup = true
try fileURL.setResourceValues(resourceValues)
```

---

## 3. Network Security & TLS

All external connections strictly require TLS 1.3 minimum.

```swift
// URLSession enforcing TLS
let config = URLSessionConfiguration.default
config.tlsMinimumSupportedProtocolVersion = .TLSv13
```

- Windows uses `HttpClient` instances which inherit recent TLS settings locally assigned.
- Using WSS (WebSocket Secure) for any realtime database features.
- The local Mobile Sync companion uses LAN-only HTTP/WebSocket transport, but access is gated by a per-launch pairing token embedded in the QR/link and required again for the WebSocket upgrade.

---

## 4. App Sandbox & Entitlements

The macOS client utilizes strict hardened runtime entitlements protecting network fetching and mic captures.

```xml
<key>com.apple.security.app-sandbox</key>
<true/>
<key>com.apple.security.device.microphone</key>
<true/>
<key>com.apple.security.network.client</key>
<true/>
```

Windows leverages default `.NET 8` safety execution protocols, compiling as self-contained or framework-dependent MSIX packages for modern secure delivery.
