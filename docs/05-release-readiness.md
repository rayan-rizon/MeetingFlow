# Release Readiness and Certification Standards

This document establishes the release criteria, verification gates, and platform acceptance standards required before publishing production distributions of Meeting Flow.

For specific release packaging steps, see:
- [Releasing macOS](release-macos.md) (Developer ID, Notarization, Sparkle)
- [Releasing Windows](release-windows.md) (Velopack, Authenticode Signing, Cloudflare R2)
- [Windows Release Verification](windows-release-verification.md)
- [macOS ↔ Windows Parity](macos-windows-parity.md)

---

## 1. Platform Release Gates

### macOS (Apple Silicon, macOS 14+)
- [x] Application bundle built with hardened runtime (`make bundle-release`).
- [x] Signed with valid Apple Developer ID Application certificate (`Z7X8K952S3`).
- [x] Notarized via `xcrun notarytool` and stapled (`spctl -a -vv` passes).
- [x] Sparkle auto-update feed (`appcast.xml`) signed with EdDSA private key.
- [x] DMG image created, notarized, and stapled for direct download.
- [x] Permissions handled cleanly: Microphone, Speech Recognition, Screen Capture.

### Windows (x64 / ARM64, Windows 10/11)
- [x] Built with .NET 10 SDK and Windows App SDK / WinUI 3.
- [x] Rust core static/dynamic library (`Libraries/meeting_flow_core.dll`) synchronized via `windows/scripts/sync-rust-core.ps1`.
- [x] Binaries and installer signed with a valid Authenticode Code Signing Certificate.
- [x] Self-contained Velopack Setup package (`MeetingFlow-win-x64-Setup.exe`) generated.
- [x] Update manifest (`releases.win-x64.json`) and SHA-256 checksums verified for Cloudflare R2 upload.
- [x] Stealth mode and capture affinity verified against screen-sharing platforms.

---

## 2. Core Service and Runtime Verification

### Speech Recognition and Turn Finalization Gate
Before promoting any release that touches audio capture, VAD, attribution, or STT routing, pass the regression contract:
- Contract: [STT Regression Contract](qa/stt-regression-contract.md)
- Script: `bash scripts/verify-stt.sh`
- Verification criteria:
  - Source continuity: Microphone audio never misattributed to remote speaker and vice versa.
  - VAD and Turn Joining: Interrupted pauses up to 3.0s rejoined into a single turn; completed questions honored within 1.5s.
  - Attribution Arbiter: Dual-channel acoustic correlation correctly discriminates headphones from laptop speakers.
  - Cloud STT Leases: Deepgram Flux idle suspension triggers at 15s quiet; 1.5s pre-roll ring buffer preserved on speech resume.

### AI Model and Proxy Gate
- Primary model (`openai/gpt-6-luna`) and fallback (`deepseek/deepseek-v4-flash`) verified through `supabase/functions/ai-proxy`.
- Token budgets and first-token latency (TTFT) <= 1.5s p95 verified.
- Speculative turn generation respects question-intent gating and does not bill unasked turns.
- Exact profile facts: Resume and candidate background normalized without synthetic embellishments.
- Prompt goldens agree across Rust and Swift harnesses (`cargo test --lib golden_matches` and `ContextManagerGoldenTests`).

### Security, Data Protection, and Web Gate
- Local encryption: macOS uses Keychain + AES-256-GCM; Windows uses DPAPI (`CurrentUser`).
- Supabase RLS and RPCs enforce plan entitlements and rate limiting.
- Cloudflare Web Protection: Turnstile challenge, IP/Action rate limiters, HSTS, and OpenNext worker deployment green.

---

## 3. Automated Pre-Release Verification Checklist

Execute these verification suites prior to tagging a release:

```bash
# 1. Rust Shared Core
cd shared && cargo test -p meeting-flow-core
MEETINGFLOW_QA_PROBES=1 cargo test -p meeting-flow-core --test qa_context_probes

# 2. macOS Swift Suite (on macOS)
make test
make test-probes
make bundle-release

# 3. Windows WinUI 3 Suite (on Windows)
powershell ./windows/scripts/verify-winui-parity.ps1 -Configuration Release
dotnet test windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj
dotnet test windows/MeetingFlow.PolicyTests/MeetingFlow.PolicyTests.csproj
dotnet test windows/MeetingFlow.RecoveryTests/MeetingFlow.RecoveryTests.csproj

# 4. Web Application (Next.js / Cloudflare)
cd web && npm ci && npm run lint && npm run build
```
