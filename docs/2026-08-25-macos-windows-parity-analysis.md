# macOS ↔ Windows Parity Analysis

**Date:** 2026-08-25
**Source of truth:** macOS app (`Sources/MeetingFlow/`, Swift/SwiftUI)
**Target:** Windows app (`windows/MeetingFlow.WinUI/`, WinUI 3 / .NET 10)
**Status:** Windows is functionally close but **behind macOS** in several areas. This document is the definitive gap ledger and the remediation plan to bring Windows to full, industry-standard parity.

---

## 1. Executive Summary

| Dimension | macOS | Windows | Verdict |
|---|---|---|---|
| Source files | ~138 Swift (~Core 23, Services 64, UI 50) | ~108 C# (~30k LOC) | Comparable scale |
| Shared Rust core adoption | Full (all Tier-2 logic) | Full for shipping path | ✅ Aligned |
| Live STT (Flux dual-lane) | ✅ | ✅ | ✅ Parity |
| AI response pipeline (stream/cache/retry/speculative) | ✅ | ✅ | ✅ Parity |
| Screen/code context capture | ✅ Window/screen picker + vision analysis + screen-insight prompts | ⚠ GDI full-screen BitBlt only; no window/region picker; no screen-insight prompt wiring | ❌ **Gap P0** |
| Glance bullets / live facts strip | ✅ (`glance_mode.rs`, `live_facts.rs` consumed) | ❌ No C# consumer | ❌ **Gap P1** |
| Live interview guidance / confidence coach depth | ✅ On-device guidance snapshots + coaching UI | ⚠ Confidence coach present; guidance service missing | ❌ **Gap P1** |
| Packaging / signing / auto-update | Bundle + notarization pipeline (Makefile) | ❌ Unpackaged only; no MSIX, no signing, no updater | ❌ **Gap P0 (release blocker)** |
| Crash reporting / telemetry export | ✅ Sentry wired | ❌ Local-only profiler, no exporter | ❌ **Gap P1** |
| Broken code in tree | — | 8 converters throw `NotImplementedException` (`Converters/ValueConverters.cs`) | ❌ **Fix immediately** |
| Backpressure-header handling (ai-proxy) | ✅ Parses `x-budget-remaining`, `x-shed-background`, `retry-after` | ❌ Not parsed | ❌ **Gap P1** |
| Windows-host validation gates | N/A | ❌ Not yet run (per 2026-08-18 contract) | ⚠ Pending |

**Bottom line:** The core runtime (audio → STT → AI → overlay) is at parity. The remaining distance is: (1) screen-capture capability, (2) three Rust-core features with no Windows surface, (3) release engineering (packaging/signing/update/crash reporting), and (4) real-device validation gates that have never been executed on a Windows host.

---

## 2. Platform Architecture Overview

### 2.1 macOS (source of truth)

```
Sources/MeetingFlow/
├── Core/
│   ├── App/            main.swift, AppDelegate.swift (lifecycle, Sentry, deep links,
│   │                   permission recovery, meeting start/stop orchestration)
│   ├── Infrastructure/ AppConfig (408 L constants), EventBus, CircuitBreaker,
│   │                   RateLimitManager, DeadLetterQueue, SessionStore,
│   │                   LocalWebServer (761 L companion), LocalDataScope,
│   │                   MemoryPressureHandler, NetworkMonitorService,
│   │                   PerformanceProfiler, SettingsResetUtility
│   ├── Models/         AppModels (701 L domain types), MeetingReport,
│   │                   ProfileManager, ToggleHotkeyBinding
│   └── Security/       KeychainService (tokens + DB encryption key)
├── RustCore/           TypeConversions.swift (543 L Swift↔UniFFI bridge)
├── Services/
│   ├── AI/             GeminiAPIClient (994 L SSE), ResponseManager (1943 L),
│   │                   ConversationContextManager (1487 L), AdaptiveResponsePolicy
│   │                   (609 L), quality validators (9 files), speculative,
│   │                   prefetch, follow-ups, resume parsing, screen insight
│   ├── Audio/          AVAudioEngine mic, ScreenCaptureKit system loopback,
│   │                   VADProcessor, mute monitor, chime, chunk buffer
│   ├── Auth/           SupabaseService (972 L): email + Google OAuth,
│   │                   Keychain session persistence, restore watchdog (30 s)
│   ├── STT/            STTService (2541 L) + 6 extensions, DeepgramFluxEngine
│   │                   (540 L), WhisperKit engine, Apple Speech engine,
│   │                   Nova-3 batch engine, turn assembly, attribution/dedup
│   ├── Response/       ResponseCache (613 L SQLite+memory encrypted),
│   │                   stream consumer/recovery ladder, delivery normalizer,
│   │                   sanitizers, budgets, preview policy, live assist
│   ├── ScreenCapture/  CGWindowList target enumeration + capture + resize
│   ├── Subscription/   SubscriptionService (901 L): plans, credits, checkout,
│   │                   portal, promo, offline grace cache (24 h / max 72 h)
│   └── Report/         MeetingReportService + PDF export
└── UI/                 50 SwiftUI files: unified floating panel, transcript
                        timeline, streaming answer card, code panel (1207 L),
                        onboarding (1274 L), settings (6 tabs), report view,
                        history, auth gate, status bar, stealth modifier
```

**Native stack:** SwiftUI/AppKit · CoreAudio · ScreenCaptureKit · Keychain · WhisperKit · Apple Speech · Sentry · SQLite.swift

### 2.2 Windows

```
windows/
├── MeetingFlow.WinUI/          ~108 C# files, ~30k LOC
│   ├── Services/
│   │   ├── Audio/ (16)         NAudio WASAPI mic + loopback, FluxEngine (364 L)
│   │   │                       + protocol parser, Whisper.net (481 L), VAD,
│   │   │                       TranscriptTurnCoordinator, WindowsSpeechPipeline
│   │   │                       (1115 L + 4 partials)
│   │   ├── AI/ (17)            WindowsResponseManager (2055 L + 4 partials,
│   │   │                       ~3472 L total), ConversationContextManager
│   │   │                       (1147 L), ResponseCache (449 L), quality
│   │   │                       validator (838 L), prefetch, follow-up façade
│   │   ├── Infrastructure/ (12) SupabaseService (754 L), SubscriptionService
│   │   │                       (582 L), SessionStore, EventBus, rate limiter,
│   │   │                       circuit breaker, DLQ, profiler, memory pressure
│   │   └── Platform/ (8)       LocalWebServer (902 L), WindowHelper (537 L),
│   │                           HotkeyService, CredentialService (DPAPI),
│   │                           ScreenCaptureService (GDI BitBlt, 117 L),
│   │                           UrlSchemeRegistrar, WindowStealthManager (DWM)
│   ├── Views/                  OverlayWindow, SettingsWindow, OnboardingWindow,
│   │                           AuthWindow, HotkeyRow
│   ├── ViewModels/             OverlayViewModel (1697 L), SettingsViewModel
│   │                           (1049 L), AuthViewModel, MainViewModel
│   ├── Controls/ (18)          CodePanelView, MeetingReportPanel, confidence
│   │                           coach, syntax highlighter, metric cards…
│   ├── Themes/                 Light/Dark/Shared XAML + ThemeManager + Mica/Acrylic
│   └── Bindings/               Generated UniFFI C# bindings
├── MeetingFlow.Core/           Generated binding copy
├── MeetingFlow.Tests/          8 files, ~197 tests (MSTest/xunit)
└── scripts/                    sync-rust-core.ps1, verify-winui-parity.ps1
```

**Native stack:** WinUI 3 / Windows App SDK 1.8 · WASAPI (NAudio) · Whisper.net 1.9.0 · DPAPI Credential Manager · DWM display affinity · QRCoder · PdfPig · H.NotifyIcon

---

## 3. Feature Parity Matrix

Legend: ✅ parity · ⚠ partial/divergent · ❌ missing on Windows

| # | Feature | macOS | Windows | Notes |
|---|---|---|---|---|
| 1 | Email/password auth | ✅ | ✅ | Both via Supabase |
| 2 | Google OAuth browser flow | ✅ ASWebAuthenticationSession | ✅ System browser + scheme + state validation | Parity |
| 3 | Session persistence & restore watchdog | ✅ Keychain + 30 s watchdog | ✅ DPAPI credential chunks | Parity |
| 4 | Onboarding wizard | ✅ 6 steps incl. animated preview | ✅ Multi-page wizard | Windows lacks animated demo step polish |
| 5 | Mic capture | ✅ AVAudioEngine → 16 kHz mono | ✅ NAudio WASAPI → 16 kHz mono | Parity |
| 6 | System audio capture | ✅ ScreenCaptureKit loopback | ✅ WASAPI loopback | Parity |
| 7 | Mic mute monitoring | ✅ CoreAudio device-mute polling | ❓ Not found | Verify/add |
| 8 | VAD state machine | ✅ Rust core | ✅ Rust core | Parity |
| 9 | Deepgram Flux live STT (dual lane) | ✅ silence pump, suspend/resume, 1.5 s pre-roll | ✅ same model, 80 ms frames, queue cap 256 | Parity |
| 10 | Local Whisper lane | ✅ WhisperKit + bundled ggml-base.en | ✅ Whisper.net + auto-download w/ disk precheck | Parity |
| 11 | Apple Speech fallback lane | ✅ streaming drafts + batch finals | n/a (platform-native equivalent = none needed) | OK by design |
| 12 | Batch cloud STT (Nova-3 via ai-proxy) | ✅ | ✅ incl. cloud-rescue gates | Parity |
| 13 | Turn commit timing (2.0 s / 5.0 s / 1.2 s / 0.35 s) | ✅ | ✅ identical literals | Parity |
| 14 | Speaker attribution (source-lane + peak RMS) | ✅ 1.5 s / 4.0 s / 0.15 s | ✅ same values | Parity; adversarial ordering still untested on host |
| 15 | Cross-lane dedup + bleed suppression | ✅ | ✅ same thresholds (0.004 energy, 0.8 s window, 0.55 containment) | Parity |
| 16 | Transcript post-processing (Rust casing/hallucination policy) | ✅ | ✅ | Parity |
| 17 | Gemini responses via ai-proxy (SSE) | ✅ | ✅ | Parity |
| 18 | Model roster + primary/fallback (deepseek-v4-flash → gemini-2.5-flash-lite) | ✅ | ✅ | Parity |
| 19 | Adaptive model selection (300 ms downgrade) | ✅ | ✅ | Parity |
| 20 | Adaptive response policy bands (Rust core) | ✅ | ✅ | Parity |
| 21 | Speculative answers (≥12 words, Jaccard ≥0.85, 40 % hit-rate, 3 warm-up) | ✅ | ✅ | Parity |
| 22 | Response cache (256 MB / 500 items / 7-day TTL, per-profile scope) | ✅ encrypted SQLCipher-style | ✅ prompt-keyed cache | ⚠ Windows encryption-at-rest unverified |
| 23 | Stream health (idle 2.8 s, abort 14 s, first-token 6 s, repetition 0.85/200 chars) | ✅ | ✅ + 200 k-char ceiling | Parity |
| 24 | Quality validator + retry coordinator (0.5× token multiplier) | ✅ 9-axis | ✅ 838 L validator + refinement loop | Parity |
| 25 | Output sanitizer / delivery normalizer / text processor | ✅ | ✅ via WindowsResponseManager | Parity |
| 26 | Alternatives generation + cycling | ✅ | ✅ | Parity |
| 27 | Intent bubbles (Elaborate/Example/Next Point) | ✅ InteractionBubblesView | ⚠ present in ResponseManager; UI surface parity unverified | Verify UI |
| 28 | Follow-up predictor + prefetch (concurrency 3, TTL 180 s) | ✅ | ✅ | Parity |
| 29 | Silence coach (>30 s gate) | ✅ | ✅ | Parity; host timing test pending |
| 30 | **Glance bullets + live facts strip** | ✅ `LiveAssistService` + `OverlayView` | ❌ No consumer of `glance_mode.rs` / `live_facts.rs` | **Gap P1** |
| 31 | **Live interview guidance (on-device snapshots)** | ✅ `LiveInterviewGuidanceService` + `LiveAnswerCoaching` + UI | ❌ Missing (confidence coach exists) | **Gap P1** |
| 32 | Metronome pacing dot | ✅ OverlayView.MetronomeDot | ⚠ Params exist (80–160 WPM); UI presence unverified | Verify UI |
| 33 | Teleprompter mode | ✅ 18 px/s | ⚠ Speed param exists; surface unverified | Verify UI |
| 34 | Transcript timeline + search + draft stabilizer | ✅ 3-hypothesis stabilizer | ✅ search bar present; stabilizer equivalent unverified | Verify |
| 35 | Typewriter streaming render | ✅ | ✅ StreamingResponseView equivalent | Parity |
| 36 | **Screen/window capture target picker** | ✅ CGWindowList enumeration + picker UI | ❌ GDI full-primary-screen BitBlt only | **Gap P0** |
| 37 | Code analysis + solution panel | ✅ Rust prompts/parsers + syntax highlight | ✅ CodeAnalysisService.cs + SyntaxHighlightedCodeBlock | Parity (but see #36/#38) |
| 38 | **Screen-insight prompt wiring** | ✅ `buildScreenInsightPrompt()` in analysis path | ❌ Not detected in C# call sites | **Gap P1** |
| 39 | Capture dedup signature cache (90 s) | ✅ CaptureSignature.swift | ❓ Not found | Verify/add |
| 40 | Plan-gated capture cooldowns (2.0/1.0/0.75 s) | ✅ | ❓ Not found | Verify/add |
| 41 | Meeting report + PDF export | ✅ CGContext PDF | ✅ hand-rolled PDF writer | Parity |
| 42 | Session history store + wipe | ✅ per-user scoped + migration | ✅ JSON store | Parity |
| 43 | Multi-profile management | ✅ debounced save, per-account scope | ✅ ProfileManager.cs 388 L | Parity |
| 44 | Resume parsing/import | ✅ Rust parsing + file import | ✅ PdfPig extraction + Rust façade | Parity |
| 45 | Settings surfaces | ✅ 6 tabs | ✅ single window, equivalent IA (739 L code-behind) | Equivalent IA ✓ |
| 46 | Mobile companion WebSocket | ✅ HMAC pairing + XOR-HMAC keystream, 5 s handshake | ✅ challenge injection + token WS upgrade, 15 s heartbeat | ⚠ Crypto scheme differs from macOS — confirm relay compatibility |
| 47 | Stealth mode | ✅ AppKit sharing exclusion | ✅ WDA_EXCLUDEFROMCAPTURE + retries | Parity; Zoom/Meet/Teams verification pending |
| 48 | Global hotkeys | ✅ Option+Space default + custom bindings | ✅ 10 actions registered | Parity |
| 49 | Subscription/billing/credits/promo | ✅ incl. offline grace cache 24 h→72 h | ✅ incl. BDT pricing, limit thresholds | ⚠ Grace-period cache parity unverified |
| 50 | Backpressure headers from ai-proxy | ✅ parsed (`x-budget-remaining`, `x-shed-background`) | ❌ not parsed | **Gap P1** |
| 51 | Crash reporting | ✅ Sentry (DSN + trace sampling) | ❌ none | **Gap P1** |
| 52 | Memory pressure handling | ✅ 512 MB → 128 MB | ✅ same budgets | Parity |
| 53 | Performance profiling | ✅ feeds auto-downgrade | ✅ local-only | Parity-ish |
| 54 | Packaging / signing / notarization | ✅ Makefile bundle + checksum-guarded TCC preservation | ❌ unpackaged, unsigned, no MSIX, no updater | **Gap P0** |
| 55 | ARM64 build | n/a (arm64 native) | ⚠ csproj win-x64 only; sync script supports aarch64 | **Gap P2** |
| 56 | Localization | English hardcoded both | English hardcoded both | Gap P3 (both) |

---

## 4. Behavioral Parameter Comparison

All verified literals match between platforms:

| Parameter | macOS | Windows | Match |
|---|---|---|---|
| Sample rate / chunk | 16 000 Hz / 0.3 s | 16 000 Hz / 0.3 s | ✅ |
| VAD threshold / hangover / onset | 0.010 / 800 ms (max 1800) / 100 ms | same | ✅ |
| System-audio VAD / hangover | 0.004 / 1400 ms | same | ✅ |
| Suppression: energy / active window / containment | 0.004 / 0.8 s / 0.55 | same | ✅ |
| Turn commits: local / cloud / post-final / question | 2.0 / 5.0 / 1.2 / 0.35 s | same | ✅ |
| Attribution: resolution / pending-final / poll | 1.5 / 4.0 / 0.15 s | same | ✅ |
| Partial window / first partial / interval | 8.0 / 0.3 / 0.3 s | same | ✅ |
| Nova fallback: min audio / interval / window / max reqs | 1.0 / 2.4 / 4.0 s / 4 | same | ✅ |
| Cloud gates: min duration / min RMS / subscription wait | 1.0 s / 0.005 / 0.5 s | same | ✅ |
| Flux frames / stall / models | 80 ms / ×1.5 / flux-general-en·multi | same | ✅ |
| Primary/fallback model | deepseek-v4-flash-0731 / gemini-2.5-flash-lite | same | ✅ |
| Max output tokens / temperature | 2048 / 0.4 | same | ✅ |
| Context budget / summarize after / verbatim turns | 10 000 tok / 20 / 12 | same | ✅ |
| Prompt char caps (company/JD/resume/extra) | 80 / 1200 / 1600 / 900 | same | ✅ |
| API timeout / first-token / idle / abort | 12 / 6 / 2.8 / 14 s | same | ✅ |
| Repetition check / Jaccard | 200 chars / 0.85 | same | ✅ |
| Speculative: words / similarity / hit-rate / warm-up | 12 / 0.85 / 40 % / 3 | same | ✅ |
| Cache: size / items / TTL | 256 MB / 500 / 7 days | same | ✅ |
| DLQ expiry / retries; backoff | 60 s / 3; 1→30 s | same | ✅ |
| Rate-limit bursts by tier | 10/20/40/60 per min | same | ✅ |
| Memory budget | 512 MB → 128 MB | same | ✅ |
| Cooldowns: regen / bubbles / capture | [2.0,1.5,1.0,0.75] / [1.5,1.0,0.75,0.5] / [—,2.0,1.0,0.75] | regen+bubbles same; capture ❓ | ⚠ |
| Silence coach gate | 30 s | 30 s | ✅ |
| Overlay auto-dismiss / alpha | 12 s / 0.94 | same | ✅ |
| Metronome band / teleprompter | 80–160 WPM / 18 px/s | params present | ✅ |
| Companion heartbeat | 5 s handshake (macOS) | 15 s heartbeat (Windows) | ⚠ divergent cadence — align |
| Credit costs (FlashLite/Flash/Pro/vision/Nova/Flux) | 0.5/1.5/6.0/2.0·0.8/5.44/min/7.8–9.36/lane-min | server-authoritative + mirrors | ✅ |

**Conclusion:** the numeric contract is essentially fully aligned. Remaining divergence is *capability*, not *constants*.

---

## 5. Confirmed Gaps (prioritized)

### P0 — Release blockers

| ID | Gap | Evidence | Remediation |
|---|---|---|---|
| W-01 | **Screen capture is GDI full-screen BitBlt only** — no window/region target picker, no multi-monitor secondary screens, ≤1280 px JPEG q60 | `Platform/ScreenCaptureService.cs` (117 L) vs macOS `ScreenCapture/ScreenCaptureService.swift` + `CaptureTargetPickerView` | Port to **Windows Graphics Capture** with window/monitor enumeration + picker UI mirroring macOS information architecture; add capture-signature dedup cache (90 s) and plan-gated cooldowns (2.0/1.0/0.75 s) |
| W-02 | **No packaging, signing, or update story** — `<WindowsPackageType>None</WindowsPackageType>`, no MSIX/appxmanifest, no code-signing config, no auto-updater | `MeetingFlow.WinUI.csproj`, `BUILD-RUN-WINUI.md` | Add MSIX packaging or signed self-contained distribution + auto-update channel (industry standard: MSIX + Store OR signed installer + WinGet/Sparkle-equivalent e.g. Velopack/Squirrel-style). Mirror macOS notarization gate |
| W-03 | **8 dead converters throwing `NotImplementedException`** | `Converters/ValueConverters.cs` lines 16, 28, 40, 65, 90, 115, 128, 143 | Implement or delete; add unit tests |
| W-04 | **Windows-host validation gates never executed** (DPI matrix, Zoom/Meet/Teams dual-speaker, Flux failure scenarios, signed launch, DPAPI, upgrade/uninstall) | `docs/plans/2026-08-18…` §Verification gates | Execute the full Windows-host gate list before any release claim |

### P1 — Feature parity gaps

| ID | Gap | Evidence | Remediation |
|---|---|---|---|
| W-05 | **Glance bullets + live facts strip missing** — `glance_mode.rs` and `live_facts.rs` have zero C# consumers; PARITY.md doesn't track them | macOS `LiveAssistService.swift`, `OverlayView.GlanceBulletsView/LiveFactsStrip` | Add C# façades over the two Rust modules + overlay UI sections; register modules in PARITY.md ledger |
| W-06 | **Live interview guidance missing** — `live_interview_guidance.rs` unconsumed; macOS has on-device guidance snapshots + `LiveInterviewGuidanceView` | macOS `AI/LiveInterviewGuidanceService.swift`, `LiveAnswerCoaching.swift` | Port façade + guidance UI; extend existing ConfidenceCoachView surface |
| W-07 | **ai-proxy backpressure headers ignored** — macOS adapts to `x-budget-remaining` / `x-shed-background` / `retry-after`; Windows reacts only after rejection | macOS `GeminiAPIClient.swift`; absent in `WindowsResponseManager.Streaming.cs` | Parse headers in edge-function client; feed shed-signal into prefetch/speculative gating |
| W-08 | **Screen-insight prompt not wired** into Windows code-analysis path | macOS `CodeAnalysisService.swift` calls `buildScreenInsightPrompt()`; no C# call site | Route through generated binding once W-01 lands |
| W-09 | **No crash reporting** | macOS Sentry configured in AppDelegate; Windows has nothing | Integrate Sentry .NET (or equivalent) with matching DSN/sampling policy |
| W-10 | **Mic mute monitoring absent** | macOS `MicrophoneMuteMonitor.swift`; no Windows counterpart | Poll WASAPI device mute state; surface warning banner |
| W-11 | **Companion crypto/cadence divergence** — macOS: HMAC-SHA256 proof + XOR-HMAC keystream, 5 s handshake; Windows: challenge injection + token upgrade, 15 s heartbeat | `LocalWebServer.swift` vs `Platform/LocalWebServer.cs` | Align on one documented companion protocol version; verify cross-pairing works |
| W-12 | **Cache encryption-at-rest unverified on Windows** | macOS encrypts cache values with derived DB key | Apply DPAPI-based value encryption in `ResponseCache.cs` |

### P2 — Hardening / distribution quality

| ID | Gap | Remediation |
|---|---|---|
| W-13 | ARM64 Windows unsupported in csproj (win-x64 only) while Rust sync supports aarch64 | Add `win-arm64` RID + publish matrix |
| W-14 | Intent-bubble UI surface, metronome dot, teleprompter, transcript draft-stabilizer equivalence unverified | Audit OverlayViewModel/XAML against macOS `OverlayView` section list; fill missing surfaces |
| W-15 | Subscription offline grace cache (24 h → max 72 h) parity unverified | Port macOS grace semantics to `SubscriptionService.cs` |
| W-16 | No accessibility annotations (AutomationProperties) in XAML | Add names/labels across interactive controls |
| W-17 | Test coverage holes: LocalWebServer E2E, SubscriptionService network paths, Whisper inference, UI automation | Extend `MeetingFlow.Tests` |
| W-18 | PARITY.md ledger stale — omits `glance_mode`, `live_facts`, `live_interview_guidance` | Update ledger when W-05/W-06 land |

### P3 — Nice-to-have

- Localization infrastructure (both platforms hardcoded English).
- Diagnostics/log-export UI on Windows.
- Secondary-monitor capture UX documentation.

---

## 6. Cross-Platform Drift Risks (shared infra)

1. **Flux relay 110 s hard session cap** (`MAX_SESSION_MS` in `flux-relay`) is environment-bound (Supabase Free wall-clock). Both clients encode renewal timers around it — revisit if project leaves Free tier.
2. **Billing region lock** (`lock_profile_billing_region()`) makes region server-owned; neither client's handling of read-only region fields was verified.
3. **Subscription sync retry semantics differ**: macOS polls DB on failed sync (`AppDelegate.swift:471`); Windows uses a generic single edge-function call. Align retry/poll behavior.
4. **Turn assembly remains intentionally native** on both sides; adversarial late-system-final ordering is an acknowledged open Windows-host test case.
5. **Duplicate generated bindings** (`MeetingFlow.Core/meeting_flow_core.cs` + `WinUI/Bindings/`) risk desync — sync script copies to both, but build guard should assert hash equality.

---

## 7. Remediation Roadmap (industry-standard sequencing)

```mermaid
gantt
    dateFormat YYYY-MM-DD
    title Windows parity to macOS source-of-truth
    section P0 Blockers
    Fix dead converters (W-03)          :w03, 2026-08-25, 1d
    WGC capture + picker (W-01)         :w01, 2026-08-26, 5d
    Packaging/signing/update (W-02)     :w02, 2026-08-26, 7d
    Windows-host gate execution (W-04)  :w04, after w01 w02, 5d
    section P1 Features
    Glance/live-facts port (W-05)       :w05, 2026-08-31, 3d
    Live guidance port (W-06)           :w06, after w05, 3d
    Backpressure headers (W-07)         :w07, 2026-08-31, 2d
    Screen-insight wiring (W-08)        :w08, after w01, 1d
    Sentry + mute monitor (W-09,10)     :w09, 2026-09-02, 2d
    Companion protocol align (W-11)     :w11, 2026-09-03, 2d
    Cache encryption (W-12)             :w12, 2026-09-03, 1d
    section P2 Hardening
    ARM64 + a11y + tests (W-13..17)     :w13, 2026-09-07, 5d
```

**Definition of done (per feature):** implemented against shared Rust core where applicable → C# syntax check → semantic build → unit test in `MeetingFlow.Tests` → PARITY.md updated in same PR → relevant Windows-host gate executed.

---

## 8. Verification Checklist (from the 2026-08-18 contract — still open)

- [ ] Full `MeetingFlow.Tests` run + Release WinUI build
- [ ] Launch/auth/onboarding/settings at 100/125/150/200 % DPI
- [ ] Mic-only and mic+loopback sessions in Zoom, Google Meet, Teams
- [ ] Flux: ready / rejected / mid-turn drop / renewal / quota-exhaustion
- [ ] Signed unpackaged launch, DPAPI persistence, DWM exclusion, hotkeys
- [ ] Report persistence, companion pairing, clean upgrade/uninstall
- [ ] *(new)* WGC capture picker across single + multi-monitor
- [ ] *(new)* Cross-platform companion pairing (macOS host ↔ Windows phone flow and vice versa)

---

## Appendix A — macOS-only capabilities inventory (port targets)

| macOS artifact | Purpose | Windows action |
|---|---|---|
| `Services/ScreenCapture/ScreenCaptureService.swift` | Window/screen enumeration + capture + resize/base64 | Replace GDI with WGC (W-01) |
| `UI/Components/CaptureTargetPickerView.swift` | Target picker UI | Build WinUI picker dialog |
| `AI/CaptureSignature.swift` | 90 s perceptual dedup cache | Port (W-01) |
| `AI/LiveInterviewGuidanceService.swift` + `LiveAnswerCoaching.swift` + `UI/Components/LiveInterviewGuidanceView.swift` | On-device guidance snapshots | Consume `live_interview_guidance.rs` (W-06) |
| `Services/Response/LiveAssistService.swift` + `OverlayView` glance/facts sections | Glance bullets + live facts | Consume `glance_mode.rs` + `live_facts.rs` (W-05) |
| `Audio/MicrophoneMuteMonitor.swift` | Hardware mute detection | WASAPI mute polling (W-10) |
| `GeminiAPIClient` backpressure header parsing | Server shed-signal adaptation | Port to edge-function client (W-07) |
| `KeychainService.obtainOrCreateDatabaseKey()` + cache encryption | Encrypted response cache | DPAPI equivalent (W-12) |
| Makefile bundle/notarization pipeline | Signed, TCC-preserving distribution | MSIX/signing/updater (W-02) |

## Appendix B — Sources analyzed

- `PARITY.md`, `docs/plans/2026-08-18-macos-windows-native-parity-design.md`
- `Sources/MeetingFlow/**` (138 Swift files)
- `windows/MeetingFlow.WinUI/**`, `windows/MeetingFlow.Tests/**`, `windows/scripts/*.ps1`, `windows/BUILD-RUN-WINUI.md`
- `shared/crates/core/src/**`, `shared/build-swift-bindings.sh`
- `supabase/functions/*/index.ts`, `supabase/migrations/*`
- `web/**` (Next.js marketing + dashboard + admin), `Package.swift`, `Makefile`
