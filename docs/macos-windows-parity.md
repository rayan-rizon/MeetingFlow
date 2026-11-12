# macOS ↔ Windows Platform Parity Specification

Meeting Flow delivers a synchronized, native desktop experience on both macOS and Windows. This document defines the single source of truth for platform ownership, behavioral contracts, verified feature parity, and deliberate platform-specific differences.

## 1. Ownership and Architectural Authority

- **macOS Reference**: `Sources/MeetingFlow/` (Swift 5.9+, SwiftUI, AppKit). macOS serves as the behavioral and presentation reference for UI hierarchy, timings, and interaction flows.
- **Windows Implementation**: `windows/MeetingFlow.WinUI/` (.NET 10, WinUI 3, Windows App SDK). The primary Windows client mirrors macOS layouts, animations, and system integrations. (`windows/MeetingFlow.Windows/` WPF remains an internal fallback).
- **Shared Business Logic**: `shared/crates/core/` (Rust). Cross-platform decision logic, prompt construction, exact profile fact filtering, text sanitization, token budgets, and perceptual hashing are centralized in Rust and bound via UniFFI to Swift (`shared/bindings/swift/`) and C# (`shared/bindings/csharp/`).

---

## 2. Core Feature Parity Matrix

| Feature Domain | macOS Reference | Windows WinUI 3 Implementation | Parity Status |
| :--- | :--- | :--- | :--- |
| **Audio Capture** | CoreAudio input tap & ScreenCaptureKit system audio | WASAPI Loopback (`SystemAudioService`) & default input tap | **Verified Parity** |
| **VAD & Segmentation** | Dual-source energy VAD with adaptive hangover (800ms base, 1800ms max) | Dual-source energy VAD matching macOS constants | **Verified Parity** |
| **Flux STT Lifecycle** | Deepgram Flux with 15s idle suspension and 1.5s pre-roll ring buffer | `RecentSampleBuffer` & `WindowsSpeechPipeline` idle sweep | **Verified Parity** |
| **Local Speech Engine** | WhisperKit (CoreML/Metal) | Whisper.net (.NET native bindings) | **Verified Parity** |
| **Source Attribution** | `AttributionArbiter` (mic = candidate / system = interviewer) | `AttributionArbiter` port with acoustic correlation check | **Verified Parity** |
| **Turn Continuation** | 3.0s join window for unfinished speech, 1.5s finished join | `TurnContinuationPolicy` mirroring shared Rust turn admission | **Verified Parity** |
| **AI Model Routing** | Primary: `openai/gpt-6-luna`, Fallback: `deepseek/deepseek-v4-flash` | Same OpenRouter model identifiers and routing rules | **Verified Parity** |
| **Live Turn Routing** | `LiveTurnRoutingPolicy` (`openrouter_decision`) | `LiveTurnRouting.cs` & `WindowsResponseManager.Routing.cs` | **Verified Parity** |
| **Speculative Answers** | Fallback model, question intent only, capped at 320 tokens | Fallback model, question intent only, capped at 320 tokens | **Verified Parity** |
| **Exact Profile Facts** | Shared Rust core normalization, prevents invented resume facts | Shared Rust core bindings with bounded recovery | **Verified Parity** |
| **Overlay Geometry** | 920px default, 900px min, 44px bar, 36px minimized, 28px corners | `OverlayLayoutPolicy` matching logical points with DPI scaling | **Verified Parity** |
| **Visual Appearance** | Dark translucent glass, brand accents, Opposing speaker lanes | Dark translucent WinUI acrylic/mica and theme brush tokens | **Verified Parity** |
| **Glance Mode** | Bullets replace full response; unmuting mic restores full answer | Reactive bullet visibility and presentation state notifications | **Verified Parity** |
| **Screen Insight** | ScreenCaptureKit selected-window capture; 24-entry hash cache | `Windows.Graphics.Capture` compositor pool; identical hash cache | **Verified Parity** |
| **Settings UI** | 6-section navigation, capsule selectors, matching paddings | WinUI 3 Navigation split view matching order and controls | **Verified Parity** |
| **Device Sync** | Supabase REST RPC sync for profile text and 4 shared preferences | `BasicSyncService` and DPAPI-protected sync store | **Verified Parity** |
| **Mobile Companion** | Local LAN HTTP/WebSocket pairing server | Local LAN companion server with pairing QR | **Verified Parity** |
| **Auto-Updates** | Sparkle framework (signed DMG & appcast) | Velopack installer & Cloudflare R2 feed (`releases.win-x64.json`) | **Verified Parity** |

---

## 3. Deliberate Platform-Specific Differences

Certain capabilities utilize platform-native frameworks where an identical implementation would degrade host performance:

1. **Window Capture Engine**:
   - macOS uses `ScreenCaptureKit` to stream target window frames.
   - Windows uses `Windows.Graphics.Capture` with a free-threaded DirectX frame pool and scoped HWND interop. Both feed into the shared perceptual hash cache (`CaptureSignature` in Rust).
2. **Audio Capture**:
   - macOS taps CoreAudio output streams directly.
   - Windows taps WASAPI loopback, listening to default-output changes and rebuilds via `IMMNotificationClient`.
3. **Motion and Transitions**:
   - macOS leverages SwiftUI spring animations (mass 1, stiffness 500, damping 44).
   - Windows uses Windows Composition spring animations with identical damping and periods, respecting the Windows OS Reduced Motion preference.
4. **Data Protection at Rest**:
   - macOS stores secrets and profile caches in Apple Keychain and AES-256-GCM.
   - Windows encrypts local cache and session tokens using Windows DPAPI (`DataProtectionScope.CurrentUser`).

---

## 4. Verification and Regression Testing

Before promoting changes affecting cross-platform contracts:

### Shared Core & Policy Verification
```bash
# Rust core unit tests, probes, and prompt golden
cargo test -p meeting-flow-core
MEETINGFLOW_QA_PROBES=1 cargo test -p meeting-flow-core --test qa_context_probes
```

### macOS Verification
```bash
make test          # Full Swift suite
make test-probes   # QA probes
bash scripts/verify-stt.sh # STT regression gate
```

### Windows Verification
```powershell
# In PowerShell:
./windows/scripts/verify-winui-parity.ps1 -Configuration Release
dotnet test windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj
dotnet test windows/MeetingFlow.PolicyTests/MeetingFlow.PolicyTests.csproj
dotnet test windows/MeetingFlow.RecoveryTests/MeetingFlow.RecoveryTests.csproj
```
