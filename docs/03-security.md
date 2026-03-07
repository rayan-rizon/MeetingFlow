# Security Protocols — Meeting Flow

> **Security Philosophy:** Minimize data exposure. Process audio locally. Encrypt everything at rest. Rate-limit and proxy external calls to prevent pattern-based detection.

---

## Threat Model

| Threat | Risk | Mitigation |
|---|---|---|
| API key exposure | High | macOS Keychain, never in binary |
| Network traffic analysis | Medium | HTTPS/TLS 1.3, optional VPN |
| Conversation log leak | High | AES-256 encrypted SQLite (SQLCipher) |
| Screen recording detection | Low | NSPanel non-activating window |
| Audio feed interception | Medium | Local processing (Whisper), no raw audio to cloud |
| Process inspection | Medium | App Sandbox + Hardened Runtime |
| Reverse engineering | Low | Code obfuscation + binary stripping |
| Accidental data sync | Medium | Exclude from Time Machine / iCloud |

---

## 1. API Key Security

### Storage

All API keys are stored **exclusively** in macOS Keychain Services with the following attributes:

```swift
kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
// Device-bound. Cannot be restored from backup or migrated to another Mac.

kSecAttrAccessControl: SecAccessControlCreateWithFlags(
    // Optional: biometric auth for retrieval
    flags: .biometryCurrentSet
)
```

### Anti-Exposure Rules
- **Never** hardcode keys in source code or bundle resources
- **Never** log API keys (strip from error logs automatically)
- Keys are wiped from memory immediately after use via `memset_s`
- Input fields use `isSecureTextEntry = true` + `SecureField` in SwiftUI

---

## 2. Data Encryption

### Conversation Logs

```
Storage engine: SQLite + SQLCipher 4.x
Cipher: AES-256-CBC
Key derivation: PBKDF2-SHA512, 256,000 iterations
Per-file IV: Generated fresh per session
Key source: macOS Keychain (256-bit random, device-bound)
```

```swift
let db = try Connection("sessions.db")
try db.key("derived-encryption-key")   // SQLCipher auto-encrypts all writes
```

### Response Cache

```
Format: SQLite (SQLCipher)
Retention: 7 days (configurable)
Auto-purge: On app launch if retention exceeded
```

### Excluded from Backups

```swift
// In AppDelegate or file creation code:
var resourceValues = URLResourceValues()
resourceValues.isExcludedFromBackup = true
try fileURL.setResourceValues(resourceValues)
// Applies recursively to ~/Library/Application Support/MeetingFlow/
```

---

## 3. Network Security

### TLS Configuration

All outbound connections enforce **TLS 1.3** minimum with certificate pinning for Gemini API endpoints:

```swift
// NSURLSession configuration
let config = URLSessionConfiguration.default
config.tlsMinimumSupportedProtocolVersion = .TLSv13

// Certificate pinning via Security framework
func urlSession(_ session: URLSession, 
                didReceive challenge: URLAuthenticationChallenge,
                completionHandler: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    // Validate server certificate against pinned public key hash
    if let pinnedHash = Bundle.main.object(forInfoPlistKey: "PinnedCertHash") as? String,
       sha256(serverCert) == pinnedHash {
        completionHandler(.useCredential, credential)
    } else {
        completionHandler(.cancelAuthenticationChallenge, nil)
    }
}
```

### VPN / Proxy Support

Optional SOCKS5/HTTP proxy routing for API calls:

```swift
struct ProxyConfig {
    var enabled: Bool = false
    var type: ProxyType = .socks5          // .http | .socks5
    var host: String = ""
    var port: Int = 1080
    var requiresAuth: Bool = false
    var username: String = ""
    var password: String = ""              // Stored in Keychain
}

// Applied to URLSessionConfiguration
config.connectionProxyDictionary = [
    kCFNetworkProxiesSOCKSEnable: true,
    kCFNetworkProxiesSOCKSProxy: proxyConfig.host,
    kCFNetworkProxiesSOCKSPort: proxyConfig.port
]
```

---

## 4. Stealth / Undetectability Mechanisms

### Window & Process Stealth

```swift
// NSPanel setup — does NOT appear in Mission Control, App Switcher, or Dock
let panel = NSPanel(
    contentRect: targetRect,
    styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
    backing: .buffered,
    defer: false
)
panel.level = .floating
panel.collectionBehavior = [
    .canJoinAllSpaces,
    .stationary,
    .ignoresCycle               // Hidden from Cmd+Tab
]
panel.isOpaque = false
panel.backgroundColor = .clear
panel.hasShadow = false
panel.alphaValue = 0.92         // Slight transparency for natural look
```

### Screen Share / Recording Detection

When screen sharing is detected (via `SCStreamManager` or `CGWindowListCreateImage` analysis), the overlay automatically hides:

```swift
NotificationCenter.default.addObserver(
    forName: NSApplication.didChangeScreenParametersNotification,
    object: nil, queue: .main
) { _ in
    if ScreenShareDetector.isSharing {
        OverlayWindowController.shared.hide(animated: false)
    }
}
```

### Response Timing Randomization

To avoid detection via pattern analysis (uniform response latency):

```swift
func deliverResponse(_ text: String) async {
    // Base delay: simulates natural reading of question (200–600ms)
    let baseDelay = Double.random(in: 0.2...0.6)
    
    // Word-rate delay: ~200–250 words per minute reading speed
    let wordsInQuestion = estimatedWords(from: lastQuestion)
    let readingDelay = Double(wordsInQuestion) / 220.0
    
    let totalDelay = baseDelay + readingDelay
    try? await Task.sleep(nanoseconds: UInt64(totalDelay * 1_000_000_000))
    
    await showInOverlay(text)
}
```

### Audio Stream Isolation

Prevents audio feedback loops (app's audio playing into microphone):

```swift
// Use separate audio I/O units for capture vs. playback
// Apply virtual cable isolation via CoreAudio HAL
// Mute capture during any app-initiated audio playback
audioEngine.mainMixerNode.volume = 0  // During TTS playback
```

---

## 5. App Sandbox & Hardened Runtime

### Entitlements (`MeetingFlow.entitlements`)

```xml
<key>com.apple.security.app-sandbox</key>
<true/>

<!-- Required capabilities -->
<key>com.apple.security.device.microphone</key>
<true/>
<key>com.apple.security.network.client</key>
<true/>

<!-- Read-only access to user documents (optional) -->
<key>com.apple.security.files.user-selected.read-only</key>
<true/>

<!-- Hardened Runtime -->
<key>com.apple.security.cs.allow-jit</key>
<false/>
<key>com.apple.security.cs.disable-library-validation</key>
<false/>
```

### Hardened Runtime Protection

```
✓ Disable JIT compilation (prevents dynamic code injection)
✓ Enforce library validation (only Apple-signed dylibs loaded)
✓ Memory protection (ASLR, stack canaries enabled by default)
✓ No debugging in release builds (PT_DENY_ATTACH)
```

---

## 6. Privacy & Data Retention

### What Data Is Collected

| Data Type | Storage | Retention | Encrypted |
|---|---|---|---|
| Conversation transcripts | Local SQLite | 7 days (default) | ✅ AES-256 |
| Cached AI responses | Local SQLite | 7 days | ✅ AES-256 |
| User preferences | `UserDefaults` + plist | Indefinite | ❌ (non-sensitive) |
| API usage metrics | In-memory only | Session only | N/A |
| Whisper model files | Local disk | Indefinite | ❌ (public models) |

### What Data Is NOT Collected

- Audio recordings are **never saved to disk**
- No telemetry or analytics sent to developers
- No crash reports unless user explicitly opts in
- IP addresses not logged by the app (Gemini API may log per their privacy policy)

### Data Deletion

```swift
// "Wipe All Data" function
func performSecureWipe() throws {
    // 1. Delete encrypted SQLite databases
    // 2. Remove session logs directory
    // 3. Clear Keychain entries (API keys)
    // 4. Reset UserDefaults
    // 5. Clear in-memory response cache
    KeychainService.deleteAll(service: "com.meetingflow.app.keys")
    try FileManager.default.removeItem(at: appSupportDirectory)
    UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
}
```

---

## 7. Anti-Tampering

### Binary Protection

```
Code signing: Required (Developer ID Application certificate)
Notarization: Apple Notarization Service (mandatory for distribution)
Gatekeeper: All checks pass
Binary stripping: Strip debug symbols in release build
Obfuscation: Compile-time constant obfuscation for sensitive strings
```

### Runtime Integrity Check

```swift
// Verify code signature at runtime (prevent patched binaries)
func verifyIntegrity() -> Bool {
    var code: SecCode?
    SecCodeCopySelf([], &code)
    let status = SecCodeCheckValidity(code!, [], nil)
    return status == errSecSuccess
}
```

---

## 8. Vulnerability Assessment Checklist

| Category | Check | Status |
|---|---|---|
| Injection | SQL injection (parameterized queries only) | ✅ Required |
| Injection | Prompt injection (sanitize user input before Gemini prompt) | ✅ Required |
| Auth | No hardcoded keys in binary | ✅ Required |
| Crypto | No MD5/SHA1 for security operations | ✅ Required |
| Network | TLS 1.3 minimum enforced | ✅ Required |
| Privacy | No audio to disk | ✅ Required |
| Privacy | No PII to external servers | ✅ Required |
| Sandbox | Entitlements minimal (principle of least privilege) | ✅ Required |
| Logging | Sanitized logs (no keys, no conversation content) | ✅ Required |
| Updates | Signed + notarized update packages only | ✅ Required |
