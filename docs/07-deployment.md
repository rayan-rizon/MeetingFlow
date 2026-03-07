# Deployment Guide — Meeting Flow macOS

## Prerequisites

```
Xcode 15.3+ (required)
macOS 13.0+ (minimum deployment target)
Apple Developer Program membership ($99/year)
Developer ID Application certificate
App Notarization access (via Xcode or notarytool CLI)
```

---

## 1. Build Configuration

### Xcode Build Settings (Release)

```
SWIFT_OPTIMIZATION_LEVEL = -O            (optimize for speed)
ENABLE_TESTABILITY = NO
DEBUG_INFORMATION_FORMAT = dwarf-with-dsym
STRIP_INSTALLED_PRODUCT = YES
STRIP_STYLE = all-symbols
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY = "Developer ID Application: Your Name (TEAMID)"
DEVELOPMENT_TEAM = YOURTEAMID
ENABLE_HARDENED_RUNTIME = YES
```

### Universal Binary (Apple Silicon + Intel)

```bash
# Build fat binary for both architectures
xcodebuild archive \
  -scheme MeetingFlow \
  -configuration Release \
  -destination "generic/platform=macOS" \
  -archivePath ./build/MeetingFlow.xcarchive \
  ARCHS="arm64 x86_64"
```

---

## 2. Code Signing

### Required Entitlements

```xml
<!-- MeetingFlow.entitlements -->
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "...">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.device.microphone</key>
    <true/>
    <key>com.apple.security.network.client</key>
    <true/>
    <key>com.apple.security.cs.allow-unsigned-executable-memory</key>
    <false/>
    <key>com.apple.security.cs.disable-library-validation</key>
    <false/>
</dict>
</plist>
```

### Signing Command

```bash
codesign \
  --force \
  --deep \
  --options runtime \
  --entitlements MeetingFlow.entitlements \
  --sign "Developer ID Application: Your Name (TEAMID)" \
  ./build/MeetingFlow.app

# Verify
codesign --verify --deep --strict ./build/MeetingFlow.app
spctl --assess --type exec ./build/MeetingFlow.app
```

---

## 3. Notarization

Apple Notarization must be completed **before** distributing outside the App Store.

### Step 1: Create App Archive

```bash
xcodebuild -exportArchive \
  -archivePath ./build/MeetingFlow.xcarchive \
  -exportOptionsPlist ExportOptions.plist \
  -exportPath ./build/export/
```

**ExportOptions.plist:**
```xml
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>teamID</key>
    <string>YOURTEAMID</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>signingCertificate</key>
    <string>Developer ID Application</string>
</dict>
```

### Step 2: Create DMG

```bash
# Package into DMG for distribution
hdiutil create \
  -volname "Meeting Flow" \
  -srcfolder ./build/export/MeetingFlow.app \
  -ov \
  -format UDZO \
  ./build/MeetingFlow.dmg

# Sign the DMG
codesign --sign "Developer ID Application: Your Name (TEAMID)" \
  ./build/MeetingFlow.dmg
```

### Step 3: Notarize with Apple

```bash
xcrun notarytool submit ./build/MeetingFlow.dmg \
  --apple-id "your@email.com" \
  --team-id "YOURTEAMID" \
  --password "@keychain:notarization-password" \
  --wait

# Staple notarization ticket to DMG
xcrun stapler staple ./build/MeetingFlow.dmg

# Verify
xcrun stapler validate ./build/MeetingFlow.dmg
```

---

## 4. Auto-Update System (Sparkle Framework)

### Integration

```swift
// Package.swift — add Sparkle dependency
.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.0.0")
```

```swift
// AppDelegate.swift
import Sparkle

class AppDelegate: NSObject, NSApplicationDelegate {
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
}
```

### Appcast XML (hosted on your server)

```xml
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Meeting Flow</title>
    <item>
      <title>Version 1.2.0</title>
      <sparkle:version>1.2.0</sparkle:version>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <enclosure
        url="https://your-cdn.com/releases/MeetingFlow-1.2.0.dmg"
        sparkle:edSignature="..."
        length="..."
        type="application/octet-stream"/>
      <sparkle:releaseNotesLink>https://your-site.com/changelog</sparkle:releaseNotesLink>
    </item>
  </channel>
</rss>
```

---

## 5. Permissions Setup (First Launch)

On first launch, the app must request macOS permissions:

```swift
class PermissionsManager {
    
    /// Request microphone permission (required)
    func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            promptToOpenSystemSettings(section: "Privacy & Security > Microphone")
            return false
        @unknown default: return false
        }
    }
    
    /// Request Screen Recording permission (for overlay)
    func requestScreenRecordingAccess() -> Bool {
        // Screen recording permission is handled by macOS when app tries to access screen content
        // Check: CGPreflightScreenCaptureAccess()
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            return false
        }
        return true
    }
    
    /// Request Accessibility permission (for global hotkey)
    func requestAccessibilityAccess() -> Bool {
        let options: [String: Bool] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}
```

---

## 6. Distribution Channels

| Channel | Audience | Process |
|---|---|---|
| Direct DMG download | Beta testers / direct sales | Notarize + host on CDN |
| GitHub Releases | Open-source / developer | Tag release + upload DMG |
| Mac App Store | General consumers | Submit via App Store Connect |
| Homebrew Cask | Developer audience | Submit Cask PR to Homebrew |

### Mac App Store Considerations

> **Note:** App Store version cannot use some stealth features due to sandbox restrictions (no global hotkeys via CGEventTap, limited window levels). Deliver a separate "standard" build for App Store.

---

## 7. Versioning Strategy

```
MAJOR.MINOR.PATCH
  │     │     └── Bug fixes
  │     └────────── New features
  └──────────────── Breaking changes / major revisions

Build number: Auto-incremented in CI using:
  CURRENT_PROJECT_VERSION = $(git rev-list HEAD --count)
```

---

## 8. Crash Reporting (Privacy-Preserving)

Use **Sentry** with PII scrubbing enabled:

```swift
import Sentry

SentrySDK.start { options in
    options.dsn = "https://your-sentry-key@sentry.io/project"
    options.beforeSend = { event in
        // Strip any user-identifiable information
        event.user = nil
        event.request = nil
        // Never include conversation content in crash reports
        event.extra = event.extra?.filter { !$0.key.contains("conversation") }
        return event
    }
    options.sendDefaultPii = false
    options.enableAutoSessionTracking = false
}
```
