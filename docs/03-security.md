# Security Protocols — Meeting Flow

> **Security Philosophy:** Minimize data exposure. Process sensitive routing locally via secure proxies. Store auth tokens securely. Route external logic through authenticated Supabase Edge Functions.

---

## Threat Model

| Threat | Risk | Mitigation |
|---|---|---|
| API Key Exposure | High | Hosted on Supabase Environment Variables; strictly `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` on macOS. |
| Network Traffic Analysis | Medium | Forced HTTPS/TLS 1.3 |
| Unauthenticated Exploitation | High | Strict RLS (Row Level Security) and JWT Claims validation on Edge Functions. |
| Screen recording detection | Low | Floating/Transparent Window (SwiftUI NSPanel / WPF AllowsTransparency). |
| Audio feed interception | Medium | Audio buffers never written to disk. Clipped dynamically in memory prior to proxy streaming. |
| Reverse engineering | Low | Code obfuscation + binary stripping |

---

## 1. Authentication & Session Management

All client requests to APIs rely on **Supabase Authentication JWTs**.

```swift
kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
```

### Edge Function Flow
- **Never** hardcode third-party keys (OpenAI, Stripe).
- Only Supabase Anon Key and Project URL are injected.
- A user must authenticate to receive a JWT containing their User ID (`sub`) and role.
- The Edge function verifies `sub` to fetch usage limits and charge Stripe or increment the DB usage table via Admin keys securely server-side.

---

## 2. Data Storage & Privacy

### No Raw Data Logs
- Logs omit raw base64 or audio payloads.
- **Never** save `WAV` arrays or `PCM` frames to local disks.
- SQLite caches responses securely, dropping out older requests transparently.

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
