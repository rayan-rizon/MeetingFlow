# Development Phases — Meeting Flow

> **Total estimated timeline: 20–26 weeks** from kickoff to production-hardened v1.0.

---

## Phase 1: Core macOS App (Weeks 1–8)

**Goal:** Functional macOS application with real-time speech recognition and Gemini AI integration.

### Milestone 1.1 — Project Setup (Week 1)
- [x] Xcode project with Swift Package Manager
- [x] Folder structure and module boundaries
- [x] CI/CD pipeline (GitHub Actions, macOS 14 runners)
- [x] Linting (SwiftLint), formatting (SwiftFormat) configured
- [x] Core protocols defined (`STTServiceProtocol`, `AIClientProtocol`, `SecureStorageProtocol`)

### Milestone 1.2 — Audio Pipeline (Weeks 2–3)
- [ ] `AudioCaptureService`: Core Audio (AVAudioEngine) microphone tap
- [ ] VAD integration (Silero ONNX model via ONNX Runtime Swift)
- [ ] Basic noise cancellation (AVAudioUnitEQ)
- [ ] Audio chunking (100ms sliding window)
- [ ] Unit tests: VAD accuracy, noise filtering

### Milestone 1.3 — STT Engine (Weeks 3–4)
- [ ] Whisper.cpp Swift FFI wrapper (`WhisperEngine`)
- [ ] CoreML model export (`whisper-base.en`) for Apple Silicon acceleration
- [ ] Streaming transcription with partial results
- [ ] Language auto-detection
- [ ] Unit tests: accuracy benchmarks on fixture audio files

### Milestone 1.4 — Gemini API Client (Weeks 4–5)
- [ ] `GeminiAPIClient` with SSE streaming
- [ ] System prompt builder (`buildSystemPrompt()`)
- [ ] `ConversationContextManager` with token-limited history
- [ ] `QuestionClassifier` (behavioral/technical/situational/competency)
- [ ] `RateLimitManager` with exponential backoff
- [ ] `KeychainService` for secure API key storage
- [ ] Unit tests: rate limiting, context window enforcement

### Milestone 1.5 — Response Manager & Cache (Week 5)
- [ ] `ResponseCache` (LRU, 256MB cap, AES-256 SQLCipher)
- [ ] Confidence scoring algorithm
- [ ] Alternative response generation (temperature variation)
- [ ] Pre-loaded question templates (50 common questions)
- [ ] Offline fallback mode

### Milestone 1.6 — UI Overlay (Weeks 6–7)
- [ ] `NSPanel` transparent floating window (non-activating)
- [ ] SwiftUI streaming text display with typewriter animation
- [ ] Confidence badge and alternative answer toggle
- [ ] Global hotkey system (⌥Space via CGEventTap)
- [ ] Auto-dismiss (10s timer) with manual override
- [ ] Dark/light mode adaptive design

### Milestone 1.7 — Integration & Polish (Week 8)
- [ ] End-to-end pipeline integration test
- [ ] First-launch permissions flow (microphone, accessibility, screen recording)
- [ ] Settings panel (hotkey config, model selection, language, theme)
- [ ] Error handling UI (API unavailable, no microphone, etc.)
- [ ] Performance profiling (target: <500ms E2E latency)

**Phase 1 Deliverable:** `MeetingFlow v0.1-alpha` — internal testing build

---

## Phase 2: Platform Integrations + Stealth UI (Weeks 9–14)

**Goal:** Reliable operation inside Zoom and Google Meet with undetectable UI.

### Milestone 2.1 — Screen Share Detection (Week 9)
- [ ] `ScreenShareDetector` using `SCStreamManager` / `CGWindowListCreateImage`
- [ ] Auto-hide overlay when screen sharing is active
- [ ] Notification center listener for screen configuration changes
- [ ] Test: overlay hidden in OBS, QuickTime Screen Recording, Zoom share

### Milestone 2.2 — Audio Isolation (Weeks 9–10)
- [ ] Virtual audio device tap for capturing system audio (not just mic)
- [ ] Speaker diarization (distinguish interviewer vs. candidate)
- [ ] Feedback loop prevention (mute capture during playback)
- [ ] Test: no audio bleed between app and video call

### Milestone 2.3 — Zoom Integration (Weeks 10–11)
- [ ] Detect active Zoom session (process monitor: `zoom.us`)
- [ ] Audio pipeline: tap Zoom's audio output stream via Core Audio HAL
- [ ] Overlay positioning: avoid Zoom's toolbar regions
- [ ] Test suite: Zoom session simulation with test audio fixtures

### Milestone 2.4 — Google Meet Integration (Weeks 11–12)
- [ ] Detect active Chrome/Safari Meet tab (Accessibility APIs)
- [ ] Audio tap from browser audio output
- [ ] Overlay z-order above browser windows
- [ ] Test suite: Google Meet session simulation

### Milestone 2.5 — Microsoft Teams & WebEx (Weeks 12–13)
- [ ] Teams: process detection (`Microsoft Teams`), audio tap
- [ ] WebEx: process detection (`Webex`), audio tap
- [ ] Overlay window management for multi-window scenarios

### Milestone 2.6 — Stealth Hardening (Week 14)
- [ ] Response timing randomization (200–600ms human-like delay)
- [ ] Window NOT appearing in window list APIs
- [ ] Overlay transparency / reduced opacity option
- [ ] Hotkey conflict detection (warn if hotkey conflicts with Zoom shortcuts)

**Phase 2 Deliverable:** `MeetingFlow v0.5-beta` — closed beta

---

## Phase 3: Advanced Features (Weeks 15–18)

**Goal:** Production-quality response quality, multi-language, and UX polish.

### Milestone 3.1 — Response Ranking (Week 15)
- [ ] Confidence scoring v2 (semantic similarity, question-answer coherence)
- [ ] Alternative answer ranking (show top 3 options)
- [ ] User feedback loop (thumbs up/down → improve future suggestions)
- [ ] A/B testing framework for prompt variations

### Milestone 3.2 — Multi-Language Support (Weeks 15–16)
- [ ] Auto language detection (Whisper + `NaturalLanguage` framework)
- [ ] UI localization (initial: English, Spanish, French, German, Mandarin)
- [ ] Language-appropriate system prompts
- [ ] RTL layout support (Arabic, Hebrew)

### Milestone 3.3 — Interview Mode Templates (Week 16)
- [ ] Role-specific modes: SWE, PM, Marketing, Finance, Medical
- [ ] Company-specific prep packs (FAANG interview patterns)
- [ ] Template import/export (JSON format)
- [ ] Community template sharing (optional feature, future roadmap)

### Milestone 3.4 — Conversation Dashboard (Weeks 17–18)
- [ ] Session history browser (past interviews, searchable)
- [ ] Per-question confidence history chart
- [ ] Export session transcript (PDF / Markdown)
- [ ] Weak area identification (questions with consistently low confidence)

**Phase 3 Deliverable:** `MeetingFlow v1.0-rc` — open beta

---

## Phase 4: Performance Optimization (Weeks 19–21)

**Goal:** Target hardware from MacBook Air M1 to Mac Pro, battery-efficient.

### Milestone 4.1 — GPU Acceleration (Week 19)
- [ ] Whisper CoreML model on Neural Engine (Apple Silicon)
- [ ] Metal-accelerated VAD (via MPSGraph)
- [ ] Performance profiling: Instruments Time Profiler + Metal Debugger
- [ ] Battery impact benchmarks

### Milestone 4.2 — Intelligent Prefetching (Week 20)
- [ ] Follow-up question predictor (based on conversation category)
- [ ] Background pre-fetch during response display
- [ ] Prefetch accuracy measurement (hit rate target: >40%)

### Milestone 4.3 — Network Optimization (Weeks 20–21)
- [ ] HTTP/2 connection pooling for Gemini API
- [ ] Adaptive model selection (Pro → Flash based on latency)
- [ ] Dead letter queue for LTE/WiFi transitions
- [ ] Network quality monitor (warn user if latency > 200ms)

**Phase 4 Deliverable:** `MeetingFlow v1.0 Release Candidate`

---

## Phase 5: Security Hardening + Anti-Detection (Weeks 22–26)

**Goal:** Production-security grade with vulnerability assessment completed.

### Milestone 5.1 — Encryption Hardening (Week 22)
- [ ] SQLCipher 4 integration (AES-256-CBC)
- [ ] Automatic key rotation (every 30 days)
- [ ] Secure memory wipe for sensitive buffers

### Milestone 5.2 — Code Hardening (Week 23)
- [ ] Runtime integrity check (code signature verification)
- [ ] Anti-debug: `PT_DENY_ATTACH` in production builds
- [ ] String obfuscation for API endpoint literals
- [ ] Binary stripping (remove debug symbols)
- [ ] Third-party security audit (HackerOne or equivalent)

### Milestone 5.3 — Privacy Features (Week 24)
- [ ] Session auto-wipe (configurable: 1h / 24h / 7d / manual)
- [ ] "Panic mode" hotkey: instantly clear all session data
- [ ] VPN/proxy support with auth (SOCKS5 / HTTP)
- [ ] No-logs mode: disable all local storage

### Milestone 5.4 — Notarization & Distribution (Weeks 25–26)
- [ ] Apple Developer ID code signing
- [ ] Apple Notarization (all builds)
- [ ] Gatekeeper assessment: all checks pass
- [ ] Sparkle auto-update integration
- [ ] DMG installer with drag-to-Applications
- [ ] Website + licensing system
- [ ] Launch blog post + documentation site

**Phase 5 Deliverable:** `MeetingFlow v1.0 GA` — public launch 🚀

---

## Risk Register

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Apple notarization rejection | Low | High | Review entitlements early, avoid restricted APIs |
| Whisper accuracy < target | Medium | Medium | Use whisper-small or cloud fallback |
| Gemini API latency > 500ms | Medium | High | Parallel requests, Flash model fallback |
| Screen share detection miss | Medium | Medium | Conservative: hide on any unclear state |
| Audio capture permission denied | Low | High | Clear first-run onboarding flow |
| API key compromise | Low | Critical | Keychain-only storage, device binding |
| macOS OS update breaks audio tap | Low | High | Monitor Apple developer releases, beta testing |

---

## Resource Requirements

| Role | Phase | FTE |
|---|---|---|
| macOS / Swift Engineer (Senior) | All phases | 1.0 |
| ML / Audio DSP Engineer | Phase 1–2 | 0.5 |
| UI/UX Designer | Phase 1, 3 | 0.25 |
| Security Engineer | Phase 5 | 0.5 |
| QA Engineer | Phase 2–5 | 0.5 |

**Minimum viable team: 1 senior Swift engineer** (solo founder model: ~30–36 weeks). With 2–3 engineers, timeline compresses to the estimates above.
