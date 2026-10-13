# macOS ↔ Windows Platform Parity Audit

**Updated:** 2026-10-13

The current audit and Windows-host verification are in [the October parity report](2026-10-13-macos-windows-parity.md). The dated sections below are historical findings, not the final state of the current implementation.
**Source of truth:** `Sources/MeetingFlow/` (macOS)
**Target:** `windows/MeetingFlow.WinUI/` (.NET 10 / WinUI 3)

## Current assessment

Full functional parity is **not yet verified**. Comparing current macOS behavior with Windows revealed substantive gaps after the August audit. The earlier blanket claim of functional parity is withdrawn. The changes below are implemented locally; they are not a Windows release or end-to-end certification.

---

## Differential re-audit — 2026-09-16 (macOS host, source-level only)

A fresh differential pass over the current tree rather than a re-reading of this
ledger. Method: diff `AppConfig.swift` against `AppConfig.cs` literal by literal,
then diff *shared-core consumption* — every `#[uniffi::export]` function against
the Swift and C# call sites — so a behaviour that lives in the core but is only
invoked by one client shows up as a gap even when both clients "have" the module.

**No build or test ran for this pass.** `dotnet` is not installed on this host
and no Windows machine was reachable, so every Windows change below is
source-level. The gates in §9 and the seven items under "Open completion gates"
are untouched by this pass and remain open.

### Fixed: Windows never suspended an idle Flux lane (severity: high — cost)

macOS closes a live STT lane whose local VAD has been quiet for
`fluxIdleSuspendSeconds` (15 s), which ends its relay lease and stops the
Deepgram meter; speech onset reopens it and replays a 1.5 s pre-roll ring so the
first syllable is not clipped. Windows had **none** of it: no config constants,
no `suspend`/`resume` on `DeepgramFluxEngine`, no idle sweep in
`WindowsSpeechPipeline`. Both lanes stayed connected for the whole meeting.

Deepgram bills connected stream-minutes, not spoken minutes, and live STT is
roughly 88 % of what an assisted meeting minute costs. In a two-party call each
lane is silent for most of the duration, so the Windows client was billing close
to twice what macOS bills for the same meeting — silently, and only in the
provider invoice.

Ported, mirroring the macOS structure:

- `AppConfig.cs` — `FluxIdleSuspendSeconds` 15.0, `FluxResumePreRollSeconds` 1.5,
  `FluxResumeMaxAttempts` 4, `FluxResumeRetryDelaySeconds` 0.3, plus a
  `FluxIdleAuditIntervalSeconds` 2.0 tick.
- `RecentSampleBuffer.cs` (new) — port of the macOS bounded ring: two range
  copies per append, never a per-sample loop, because this sits on the capture
  path.
- `DeepgramFluxEngine` — `IsSuspended`, `SuspendAsync`, `ResumeAsync`. `Send`
  diverts to the pre-roll whenever there is no send queue, so audio arriving
  while the socket reopens is replayed in capture order rather than lost. A
  suspension reuses `DisconnectAsync`, which already sets `_expectedDisconnect`,
  so no `Disconnected` event fires and the caller cannot mistake a suspension
  for a failure and fall back to batch Nova-3.
- `TranscriptTurnCoordinator.IsTurnOpen` — mirrors `TurnAssembly.isTurnOpen`. The
  sweep never cuts a lane mid-turn: Flux finalizes after 1.8 s of silence, so an
  open turn means the speaker is still going.
- `WindowsSpeechPipeline.Flux.cs` — idle sweep, per-lane last-speech clock,
  resume-on-onset from `SendFluxChunk`, and `FluxSuspendedSeconds` accounting.
  A resume that exhausts its retries hands the whole path back to the batch
  engine rather than leaving a lane silently closed.

The sweep reads turn state **outside** `_fluxGate` and re-checks under it: the
commit path takes the coordinator lock first, so holding both in the other order
would invert the lock ordering.

Covered by `MeetingFlow.Tests/FluxIdleSuspensionParityTests.cs` (ring semantics,
`IsTurnOpen`, config literals). Socket suspend/resume against the real relay is a
Windows-host gate and is **not** claimed.

### Fixed: Windows shipped no offline plan catalogue (severity: medium)

macOS seeds `allPlans` from a hardcoded `fallbackPlans` table at init and falls
back to it on every fetch failure. Windows started from `new()` and only ever
populated from the server or the DPAPI grace cache. On a first launch with no
network there is no cache either, so the Plans page rendered nothing,
`MaxProfiles` collapsed to 1, and `AllowedModels` was empty — `IsModelAllowed`
rejected *every* model, including the free-tier one. macOS in the same state
showed the full catalogue and correct free-tier entitlements.

The Windows file already carried `FallbackCreditPacks` and a log line reading
"keeping cached/fallback cards", so the omission was the data, not the design.
`BuildFallbackPlans()` now mirrors the macOS rows exactly (ids, prices, credit
limits, RPM, profile/language/history caps, vision tier, Stripe price ids,
`-1` for unlimited) and is used at init, on `Reset`, on an empty fetch, and in
the fetch catch. Covered by
`MeetingFlow.Tests/FallbackPlanCatalogueParityTests.cs`.

### Fixed: no grounding penalty on Windows (severity: medium)

`grounding_penalty` / `ungrounded_figures` are exported by the shared core and
called by macOS on every response: an answer that quotes figures nobody in the
meeting said is charged against its substance score, which is the one failure the
shape-based penalties cannot see. Windows called neither. A Windows user got no
protection at all from a confidently invented number.

`ConversationContextManager.GroundingContext` now mirrors the macOS property
(summary + transcript + screen context, deliberately excluding prompt
scaffolding, whose own numbers are instructions rather than meeting facts), and
`ValidateWithSessionCoherence` folds the core's penalty into `SubstancePenalty`
exactly as `applyGroundingPenalty` does.

### Fixed: cached responses were published unvalidated on Windows (severity: low)

`TryPublishCachedResponseAsync` handed `cached.Text` straight to
`PublishCompletedResponseAsync`. The store has a seven-day TTL, so an entry
written by an earlier build is published by this one. macOS revalidates every
hit. Windows now runs cache hits through `IsInvalidGeneratedOutput` and
`FinalizeResponseText` and withholds the entry if it no longer passes — policy
fitting omitted, matching macOS, because the cached path runs before the
generation plan exists.

### Confirmed equivalent (checked, not a gap)

Worth recording so they are not re-raised:

- **Deterministic final guards.** macOS calls `ensure_client_call_client_first`,
  `ensure_interview_minimum_depth` and `ensure_ambiguous_follow_up_grounded`
  explicitly. Windows does not — but `finalize_response_text`, which both
  clients call, applies all three internally. Same output.
- **Output sanitizer.** Windows never calls `sanitize_response_output`; it is the
  first thing `finalize_response_text` does.
- **Alternatives.** macOS `split_response_alternatives` vs Windows
  `parse_response_alternatives(…, 20)` — the second is the first plus the
  length/dedup validation macOS applies at its own call site.
- **Burst limits.** macOS `AppConfig.burstLimitsPerMinute` and Windows
  `CurrentPlan.MaxRpm` resolve to the same 10/20/40/60. Different plumbing, same
  numbers; no Windows constant was added, because an unused table is drift.
- **`streamMinCharactersBeforeTimeout`.** Declared in `AppConfig.swift` and never
  read — dead on macOS, so its absence on Windows is not a gap.

### Still open after this pass

- **`hasProfileFactConflict` is macOS-only.** macOS retries a response that
  contradicts an exact metric in the résumé or extra context, and withholds a
  cache hit that does. The implementation is ~140 lines of Swift-native regex
  work in `ResponseQualityValidator+FactAccuracy.swift`, not in the shared core.
  Porting it to C# would create a second copy of regex-heavy logic — exactly the
  kind that drifts. The correct fix is to move it **into the Rust core** and have
  both clients call it, which needs a binding regeneration and a Windows DLL
  rebuild. Not attempted here.
- **Screen capture backend.** Windows still captures with `PrintWindow` +
  `PW_RENDERFULLCONTENT` only. The industry-standard counterpart to macOS's
  ScreenCaptureKit is **Windows.Graphics.Capture** (what Teams, Zoom and OBS
  use); `PrintWindow` returns black for GPU-composited and many DirectX windows.
  This is the largest remaining functional divergence and needs a Windows host to
  develop against.
- **Audio pipeline lag.** macOS measures capture-to-processing lag against
  `audioPipelineLagWarningSeconds` and warns when the pipeline falls behind real
  time. Windows `AudioChunk` carries no capture timestamp, so the measurement is
  impossible without touching every construction site. Diagnostics only; no
  constant was added on the Windows side to avoid dead config.
- Everything already listed under "Open completion gates" below.

---

## Windows-host pass — 2026-09-06 (executed on Windows 11, VS 18 / .NET 10 SDK 10.0.204)

This is the first pass in this ledger where the build and test gates were run on
an actual Windows host rather than cross-checked from macOS. It found and fixed
one memory-safety defect, two behavioural divergences and one class of
accessibility gap, then re-ran the gates.

### Fixed: use-after-free on every shared-core object call (severity: high)

`windows/scripts/sync-rust-core.ps1` post-processed the generated UniFFI binding
to replace `action(CloneRustArcPtr())` with `action(this.pointer)` inside
`CallWithPointer`, on the stated theory that "the Rust ABI borrows those
pointers". It does not — UniFFI's method scaffolding **consumes** one strong
reference per call, which is precisely why the generator clones the Arc first.

Consequence: the first method call on any long-lived core object released its
last strong reference, and every later call read freed memory. Affected objects
include `SystemPromptCache`, `CircuitBreaker`, `RateLimitManager`,
`DeadLetterQueue`, `VADProcessor` and `ConversationContextManager`. It presented
as silently wrong results while the freed block happened to survive, and as an
`0xC0000005` access violation that killed the test host once the allocator
reused the block.

- The rewrite is removed; the `protected` → `internal` accessibility change and
  the genuine `Lower` ownership fix are kept, with a comment saying why the
  borrow rewrite must not come back.
- Regression coverage: `MeetingFlow.Tests/RustArcLifetimeTests.cs` exercises a
  core object across forced collections, so the failure is deterministic rather
  than allocator-dependent.

The checked-in `meeting_flow_core.dll` was also stale against the checked-in
bindings (`uniffi_meeting_flow_core_checksum_func_compatible_whisper_model` was
missing), which failed 34 of 166 app tests and 12 of 26 policy tests on a clean
checkout. Both were resolved by a real Windows `sync-rust-core.ps1` run; all
three binding copies are byte-identical again.

### Fixed: model identity and per-model credit cost

| Divergence | macOS | Windows before | Now |
|---|---|---|---|
| `gemini-2.5-pro` / `gemini-3.0-pro` → core enum | own variants | both collapsed to `Gemini25Flash` | own variants |
| `Gemini25Pro` / `Gemini3Pro` → model id | own ids | both returned `gemini-2.5-flash` | own ids |
| Credit cost of a Pro answer | 6.0 (`creditCostPro`) | 0.5 (fell through to Flash Lite) | 6.0 |
| Credit cost of `gemini-2.0-flash` | 1.5 | 0.5 (fell through) | 1.5 |

Windows now carries the full macOS credit-tier constant set in `AppConfig.cs`
(`CreditCostFlashLite/Flash/Pro`, vision, alternatives, intent bubble, Nova and
Flux per-lane rates) instead of inlining two of them. Covered by
`GeminiModelParityTests`.

### Fixed: sign-in screen UI parity

The Windows auth screen had drifted from `AuthGateView.swift` /
`AuthFormCard.swift`. Brought across:

| macOS element | Windows before | Now |
|---|---|---|
| Warm ramp `#0D0D11 → #07070A → black` + one `#FF5500` radial at (0.5, 0.16) | flat `#07070A` with three drifting blue/purple/teal blobs | same ramp, one static warm radial (macOS removed the animation deliberately) |
| Three feature pills (Live transcription / AI answers / Invisible) | absent | present |
| `AuthTextField`: leading symbol, amber focus tint, in-field reveal toggle | bare `TextBox`/`PasswordBox`, no icon, no reveal | new `Controls/AuthTextField.cs` |
| Sign-up strength meter (3 segments + Too short/Weak/Good/Strong) | absent | new `Controls/PasswordStrengthBar.cs`, scoring mirrored in `AuthViewModel.ScorePassword` |
| `GoogleLogoView` four-path mark | gradient-filled letter "G" | new `Controls/GoogleLogoView.cs`, same 18×18 path data |
| Flat 16pt card, one hairline; flat amber submit | 20pt card with gradient specular stroke + `ThemeShadow`; 3-stop gradient submit | flat, matching the treatment macOS moved to |
| Forgot-password sheet (always shown, prefilled) | fired the reset silently when the email box was non-empty | dialog matches the macOS sheet |
| `.onSubmit` from any field | click-only | Enter submits from any field |
| Adaptive light/dark from the shared tokens | ad-hoc palette | tokens taken from `AuthFormCard`/`AuthGateView`/`Color+Theme` |

Also fixed the XAML compiler warning `WMC1506` on `AuthWindow.xaml`: the
forgot-password link was bound to a non-notifying code-behind `IsNotSignUp`
getter and never re-evaluated, so it stayed on screen in sign-up mode. It now
binds to a notifying `AuthViewModel.IsSignIn`. The Windows build is warning-free.

### Fixed: W-23 accessibility — interactive controls without an accessible name

SwiftUI names controls from their labels for free; WinUI does not, and a
`ToolTip` is not an accessible name. Audit found 158 interactive controls with
40 `AutomationProperties.Name` attributes — icon-only buttons announced as
"button", and every settings `ToggleSwitch` announced as "on"/"off" with no
subject.

All interactive controls in `AuthWindow`, `OverlayWindow`, `SettingsWindow`,
`OnboardingWindow`, `CodePanelView`, `MeetingReportPanel` and
`TranscriptSearchBar` now expose a name (95 attributes), guarded by
`MeetingFlow.PolicyTests/AccessibleNameTests.cs`, which fails on any interactive
control that has neither an explicit name nor its own `Content`/`Header`/
`PlaceholderText`.

### Fixed: build script robustness

Windows PowerShell 5.1 under `$ErrorActionPreference = "Stop"` promotes any
native stderr line to a terminating `NativeCommandError`.
`rustup target add` printing "component rust-std is up to date" aborted
`sync-rust-core.ps1` on a successful no-op. rustup, cargo and
`uniffi-bindgen-cs` now run through an `Invoke-NativeStep` helper that judges
each step by its exit code.

The script also wrote the bindings with `Set-Content -Encoding utf8`, which
emits a byte-order mark on Windows PowerShell 5.1 but not on pwsh/macOS, so
regenerating on the two platforms produced files differing by three bytes. It
now writes UTF-8 without a BOM, so a Windows regeneration of an unchanged core
is a no-op diff.

### Gate results on the Windows host

| Gate | Result |
|---|---|
| `sync-rust-core.ps1` (x86_64-pc-windows-msvc) | pass; three binding copies hash-identical |
| Debug solution build (VS 18 MSBuild) | pass, 0 warnings |
| `MeetingFlow.Tests` | **202 passed, 0 failed** (was 132 passed / 34 failed on entry) |
| `MeetingFlow.PolicyTests` | **39 passed, 0 failed** (was 14 passed / 12 failed on entry) |

### Still open after this pass

The gates in §9 that need devices, a network, a provider account or a signing
identity remain open and are **not** claimed here: audio capture, live STT and
provider reconnects, real screen capture (`PrintWindow` vs Windows Graphics
Capture), DPAPI persistence and checkout return, multi-DPI and multi-monitor
rendering proof, companion pairing, ARM64 publish, and W-03 packaging/signing/
update. Localization (P3) is still hardcoded English on both platforms.

## Architecture and implemented corrections

Reusable coaching, transcription language decisions, model compatibility, and cloud routing policy live in the Rust core and are exported through UniFFI. WinUI owns native capture, dispatcher delivery, UI presentation, and platform storage. Session capture persistence is independent of the panel lifetime and uses session generations to reject late results from an earlier meeting.

| Area | Current implementation |
|---|---|
| Live coaching | Shared coverage frameworks, clarification prompts, and delivery guidance; Windows renders coverage/checklist progress. Facts use the last six committed history turns. History changes drive refresh, avoiding subscription-order lag; navigating answers updates glance guidance. |
| Live transcript | Independent lanes preserve real partial text across empty frames, avoid VAD-only placeholder bubbles, and hand off matching finals with a 650 ms linger. Flux bypasses batch hypothesis stabilization. |
| Language and privacy | Shared language normalization, multilingual Whisper model selection, script rejection, and final-only local English translation. Local Privacy and Smart Saver microphone transcription cannot enter cloud rescue. Auto-detect is available in settings. |
| Overlay | Explicit Boolean-to-Visibility converters for ordinary WinUI bindings; corrected profile-picker command lookup; accessible names on icon commands; coverage and screen results rendered in the existing overlay. |
| Capture | Explicit external-window selection; no display capture or desktop-pixel fallback. Revalidate process/window identity and bounds, reject minimized targets, scope duplicate detection to target, and clear context on session end. Capture requires a running meeting and vision entitlement. |
| Screen insight/report | All analysis types appear in the Screen panel; solutions are conditional. Persist text-only capture analysis/solution metadata with session reports and include it in report UI/PDF output. Late results cannot populate a new session. |
| Session shutdown | Serialize start/stop and enqueue report snapshot after final transcript delivery on the UI dispatcher. |
| Feature limits | Per-action rolling-hour limits for capture, regeneration, intent classification, and alternatives match macOS cap values. Atomic admission prevents concurrent oversubscription; cooldowns/caps use the current plan sort order. |
| Build reliability | Regenerated all three C# bindings. PowerShell build/sync commands check native exit codes. Portable policy tests exercise actual linked production policies and the shared core. |

## Validation and evidence boundaries

- Latest Rust run: **390 unit + 10 integration tests passed**.
- Latest portable C# run: **26 tests passed**, including live transcript, coaching/language/routing FFI, XAML visibility contracts, capture session generations, and concurrent/hour-boundary action limits.
- Earlier in this implementation pass, focused macOS suites passed: 99 live-answer/transcript/model/STT tests and 48 guidance/language/capture tests. These selections may overlap; they are not a combined unique-test count.
- Latest C# semantic compilation against restored application references passed using temporary XAML field stubs. This checks C# type consistency, including shutdown and limiter integration; it does **not** validate generated WinUI XAML or rendering.
- All source XAML parses; all three checked-in generated binding copies match. PowerShell fail-fast helpers were parsed and exercised with simulated native exit codes earlier in this pass.
- The actual WinUI build on macOS reaches the Windows XAML compiler and cannot execute its Windows binary. A successful macOS semantic compile is not a successful Windows app build.
- The configured Windows host `meeting-flow-windows` (`192.168.50.182`) is currently unreachable over SSH. No current Windows DLL rebuild, app launch, device capture, authenticated provider test, or rendered UI proof was obtained.

## Open completion gates

1. Rebuild the Windows Rust DLL and run `windows/scripts/verify-winui-parity.ps1 -Configuration Release` on Windows. Verify native ABI loading and both shipping architectures independently.
2. Exercise microphone/system audio, final transcript delivery at stop, language changes/local translation, provider reconnects, and confirm local-only routing with network observations.
3. Render the overlay, coaching, settings/onboarding, profile picker, window picker, and reports at supported DPI scales. Check keyboard/screen-reader navigation and multi-monitor transitions.
4. Verify explicit-window capture with ordinary and GPU-rendered apps. Current `PrintWindow` capture may fail or return black pixels for some targets; Windows Graphics Capture support remains open. Never restore a full-display fallback to mask failure.
5. Test encrypted persistence/DPAPI, session report reload/PDF export, companion pairing, authenticated usage refresh, billing gates, and account transitions on Windows.
6. Review model-switch/disposal concurrency under active Whisper decoding on Windows; the current initialization and transcription locks do not establish one shared decoder-lifetime gate.
7. Complete packaging, signing, installation/update behavior, and accessibility breadth. These remain product/release gaps, not test passes.

No commit, push, deployment, or production mutation was performed for this parity work. Existing unrelated worktree changes were preserved.

---

## Historical audit — 2026-08-26/27

The remainder records the earlier audit, not current verification. Its inventories, hashes, display-capture behavior, and host results are historical; the current assessment above supersedes conflicting claims.

### Implementation update — 2026-08-26

| Area | Local implementation result | Evidence boundary |
|---|---|---|
| Screen capture | `ScreenCaptureService` now enumerates visible windows and displays, accepts a selected target, captures secondary monitors/windows with fallback, and keeps the 1280px JPEG contract. `ScreenCaptureViewModel` exposes targets and applies capture cooldowns. | Source-level only; Win32 capture and picker behavior still need Windows-host testing. |
| UniFFI C# bindings | Regenerated from `shared/target/release/libmeeting_flow_core.dylib`; all three copies hash to `49c365b83c3c193524961507e48898a57de3c1307d18ee5a00af4c2d6eb9ab70`. Sync script now fails if copies diverge. | macOS binding generation/hash proof; Windows DLL ABI/build proof remains open. |
| Screen insight + live assist | Windows now calls the shared screen-insight prompt/parser and renders deterministic glance bullets, live facts, checklist/recovery guidance, answer-ready state, and optional 4-second-gated notification chime. | Source-level/binding-shape proof; live WinUI rendering, audio, and native core loading remain open. |
| Hardening | Converter reverse paths return `UnsetValue`; response-cache disk entries use DPAPI with legacy migration; session restore has a cancellable 30-second watchdog; post-checkout calls `sync-subscription`; backpressure headers gate background work. | Source-level proof; DPAPI, network, and UI behavior require Windows-host tests. |

### Latest macOS UI cross-check — 2026-08-26

| macOS source change | Windows parity action | Local evidence boundary |
|---|---|---|
| `ProfileHeaderView` now exposes an active-profile picker, profile-limit copy, add/delete controls, and server-backed saved-profile slots. | Interview Setup now has the same active-profile header; add/delete uses the Windows profile manager, plan limit, and `saved_profile_slots` claim/release contract. | C#/XAML and REST contract checked locally; authenticated Windows slot enforcement still needs host proof. |
| `AudioModelSettingsView` now uses Smart Saver / Cloud Quality / Local Privacy routing, reveals engine details only when applicable, and locks answer models outside the active plan. | Windows persists the same raw routing values, displays the same three modes, routes Smart Saver microphone audio locally and interviewer audio through Nova-3, constrains cloud/local engine choices, and clamps locked answer-model selections after subscription refresh. | Source-level routing/entitlement parity; Windows audio devices and live STT behavior remain host gates. |
| `SubscriptionView` was redesigned around a Plans & billing header, monthly/annual toggle, unified usage hero, two-column plan cards, and Credit Boosts. | Windows now has the same page hierarchy, annual price/detail state, plan taglines/badges, credit/profile/model summary lines, signed-out hero, usage hero, and non-expiring credit boost cards. | XAML bindings and pricing calculations checked locally; checkout rendering and regional payment behavior remain host-open. |
| `HistoryDataView` / `SessionHistoryView` added search/filter controls, report-ready counts, recent-session rail, detail metrics, transcript legend, first-session selection, and clearer empty states. | Windows keeps its working two-pane reader and adds the search/filter toolbar, report count, filtered recent-session rail, detail metrics, transcript legend, first-session selection, and matching no-session/no-transcript states. | XAML/view-model structure checked locally; rendered WinUI layout and DPI behavior remain host-open. |
| macOS reduced the overlay expanded minimum height to 240 pt and removed broad response-change animation. | Windows expanded overlay minimum height is now 240 logical px; existing WinUI transitions remain scoped to expand/collapse rather than every transcript update. | Source-level geometry/transition check; host rendering remains open. |
| `PreviewStep` has a staged question → listening → transcript → answer animation. | The final Windows onboarding page now carries the same staged live-overlay preview, including ready/listening state, speaker/candidate transcript, architecting state, and answer reveal. | Source-level/XAML proof; visual timing needs a successful WinUI host build. |
| macOS configures Sentry with an environment-supplied DSN, build-aware trace sampling, and no default PII. | Windows now initializes Sentry from the same `MEETINGFLOW_SENTRY_*` configuration contract and captures both AppDomain and WinUI unhandled exceptions without sending default PII. | Source-level/package restore proof; production DSN event delivery remains a release test. |

The rest of this document is the corrected ledger. Rows marked “implemented — host open” are not release claims.

---

## 2. Platform Inventories

### 2.1 macOS — source of truth (`Sources/MeetingFlow/`, 138 Swift files, ~45,000 LOC)

| Group | Files | Lines | Notable contents |
|---|---|---|---|
| `Core/App` | 2 | 1,110 | `AppDelegate.swift` (1,096 L: lifecycle, Sentry init, deep links, subscription sync), `main.swift` |
| `Core/Infrastructure` | 15 | 3,179 | `AppConfig.swift` (constants), `LocalWebServer.swift` (761 L companion), `SessionStore`, `CircuitBreaker`, `RateLimitManager`, `DeadLetterQueue`, `MemoryPressureHandler`, `NetworkMonitorService`, `PerformanceProfiler`, `LocalDataScope`, `SettingsResetUtility`, `HardwareInfo`, `EventBus`, `Logger` |
| `Core/Models` | 5 | 1,633 | `AppModels.swift` (726 L), `ProfileManager`, `MeetingReport`, `ToggleHotkeyBinding` |
| `Core/Security` | 1 | 155 | `KeychainService` (tokens + DB encryption key) |
| `RustCore` | 1 | 543 | `TypeConversions.swift` (Swift↔UniFFI bridge) |
| `Services/AI` | 13 | 4,937 | `GeminiAPIClient` (1,009 L SSE), `ConversationContextManager` (1,729 L), `AdaptiveResponsePolicy` (609 L), `LiveInterviewGuidanceService`, `LiveAnswerCoaching`, `ScreenInsight`, `CaptureSignature`, `CodeAnalysisService`, `ResumeParsingService`, `FollowUpPredictor`, `AdaptiveModelSelector`, `SystemPromptCache` |
| `Services/Audio` | 7 | 1,499 | `AudioCaptureService` (mic), `SystemAudioCaptureService` (548 L ScreenCaptureKit), `MicrophoneMuteMonitor`, `VADProcessor`, `AnswerReadyChime`, `FloatSampleChunkBuffer`, `SystemAudioStatus` |
| `Services/Auth` | 1 | 1,031 | `SupabaseService` (email + Google OAuth, Keychain persistence, 30 s restore watchdog) |
| `Services/Preflight` | 1 | 256 | `InterviewPreflight` (degraded-state surfacing) |
| `Services/Report` | 1 | 368 | `MeetingReportService` (CGPDFContext export) |
| `Services/Response` | 22 | 5,755 | `ResponseManager` (1,997 L), `ResponseCache` (613 L encrypted SQLite), quality validator family (9 files), stream consumer/recovery, delivery normalizer, sanitizers, budgets, preview policy, `LiveAssistService` (glance/facts) |
| `Services/STT` | 17 | 6,445 | `STTService` (2,611 L + 5 extensions), `DeepgramFluxEngine` (707 L), `WhisperEngine` + resolver, `AppleSpeechEngine`, `OpenAITranscriptionEngine` (Nova-3 batch), turn assembly, attribution/dedup |
| `Services/ScreenCapture` | 1 | 374 | Window/screen enumeration + capture + resize/base64 + plan-gated cooldowns |
| `Services/Subscription` | 1 | 915 | Plans, credits, checkout, portal, promo, credit packs, offline grace cache |
| `UI/**` | 49 | ~14,700 | Overlay (1,929 L), UnifiedView, ControlBar (1,020 L), CodePanel (1,207 L), Onboarding (1,274 L), Settings 8 files incl. SubscriptionView (1,244 L), Report view (826 L), SessionHistory (858 L), CaptureTargetPicker, LiveInterviewGuidanceView, InteractionBubblesView, TranscriptDraftStabilizer, TypewriterText |

**Native stack:** SwiftUI/AppKit · CoreAudio · ScreenCaptureKit · Keychain · WhisperKit · Apple Speech · Sentry-Cocoa ≥ 8.40 · SQLite.swift · CryptoKit

### 2.2 Windows (`windows/`, 112 C# + 14 XAML files, ~35,500 LOC incl. bindings)

| Group | Files | Notable contents |
|---|---|---|
| `Services/Audio` | 16 | NAudio WASAPI mic + loopback, `DeepgramFluxEngine.cs` + protocol parser, `WhisperService.cs` (Whisper.net), `VADProcessor`, `TranscriptTurnCoordinator`, `WindowsSpeechPipeline` (1,115 L + 4 partials), `OpenAITranscriptionService`, `STTServiceAdapter`, `TranscriptionEnvelope` |
| `Services/AI` | 18 | `WindowsResponseManager` (2,055 L + Generation/Refinement/Streaming/Coaching partials), `ConversationContextManager` (1,348 L), `ResponseQualityValidator` (838 L), `ResponseCache`, `PrefetchManager`, `FollowUpPredictor`, `AdaptiveModelSelector`, `AdaptiveResponsePolicy`, `QuestionClassifier`, `LanguageDetectionService`, `MeetingTypeNormalizer`, `ResponseAnalyzer`, `SpeechConfidenceAnalyzer`, `SystemPromptCache` |
| `Services/Infrastructure` | 12 | `SupabaseService` (754 L), `SubscriptionService` (582 L incl. DPAPI grace cache), `SessionStore`, `EventBus`, `RateLimitManager`, `CircuitBreaker`, `DeadLetterQueue`, `MemoryPressureHandler`, `PerformanceProfiler`, `NetworkMonitor`, `LocalDataScope`, `AppLogger` |
| `Services/Platform` | 8 | `LocalWebServer` (902 L companion), `ScreenCaptureService` (target-aware Win32 capture + JPEG bounds), `WindowStealthManager` (DWM affinity), `HotkeyService` (Win32), `CredentialService` (DPAPI), `UrlSchemeRegistrar`, `WindowHelper`, `HardwareInfo` |
| `Services/Session` | 4 | `MeetingSessionService`, `CodeAnalysisService`, `ReportPdfBuilder`, `ResumeParsingService` (PdfPig) |
| `Services/Config` | 4 | `AppConfig.cs` (93 constants), `AppPreferences`, `ProfileManager`, `ThemePalette` |
| `Views` | 10 | OverlayWindow (1,986 L XAML + 1,204 L code-behind), SettingsWindow (1,448 L XAML + 739 L), OnboardingWindow, AuthWindow, HotkeyRow |
| `ViewModels` | 6 | OverlayViewModel (1,697 L), SettingsViewModel (1,049 L), AuthViewModel, MainViewModel, ScreenCaptureViewModel (336 L), WinUIRelayCommand |
| `Controls` | 22 | CodePanelView, MeetingReportPanel, ConfidenceCoachView, StreamingResponseView, TranscriptSearchBar, SyntaxHighlightedCodeBlock, TypewriterTextBlock, InstantText, AudioLevelBars, PillButton, LiquidBackground, … |
| `Themes` | 4 | Light/Dark/Shared XAML + ThemeManager (Mica/Acrylic) |
| `Converters` | 2 | `ValueConverters.cs` (reverse paths return WinUI `UnsetValue`), `InverseBooleanToVisibilityConverter` |
| `Bindings` | 1 | Generated UniFFI C# (`meeting_flow_core.cs`, 11,275 L) — regenerated locally on 2026-08-26; Windows DLL rebuild remains open |
| `MeetingFlow.Tests` | 8 files | 85 test methods (MSTest/xUnit): AdaptivePolicyParity (5), DeepgramFluxParity (12), Integration (24), OAuthRegression (3), ResponseAndSpeech (18), TranscriptionAndReportParity (7), WinUIParity (12), WindowStealthManager (4) |

**Build config:** `net10.0-windows10.0.19041.0`, `win-x64;win-arm64`, `<WindowsPackageType>None</WindowsPackageType>`, unsafe enabled, self-contained=false, WinAppSDK 1.8, NAudio 2.2.1, Whisper.net 1.9.0, H.NotifyIcon, QRCoder, PdfPig. Build guard requires `Libraries\meeting_flow_core.dll` (produced by `windows/scripts/sync-rust-core.ps1`; DLL itself is not committed). Publish/signing proof for both RIDs remains open.

---

## 3. Feature Parity Matrix

Legend: ✅ parity · ⚠ partial/divergent · ❌ missing on Windows · ➖ n/a by design

### Auth & lifecycle

| # | Feature | macOS | Windows | Verdict |
|---|---|---|---|---|
| 1 | Email/password auth | ✅ SupabaseService | ✅ | ✅ |
| 2 | Google OAuth browser flow | ✅ ASWebAuthenticationSession | ✅ system browser + scheme + state validation, 5-min wait guard | ✅ |
| 3 | Session persistence | ✅ Keychain refresh token | ✅ DPAPI Credential Manager chunks | ✅ |
| 4 | Session restore | ✅ async restore + 30 s watchdog fallback to sign-in | ✅ refresh-based recovery + cancellable 30 s watchdog | ✅ implemented; host network test open |
| 5 | Deep links (`meetingflow://`) | ✅ checkout return, OAuth | ✅ UrlSchemeRegistrar + checkout/portal/OAuth handling | ✅ |
| 6 | Onboarding wizard | ✅ 6 steps incl. animated demo | ✅ multi-page wizard with staged live-overlay demo | ✅ source parity; rendered motion proof open |
| 7 | Interview preflight degraded states | ✅ `InterviewPreflight` + view | ✅ non-invasive start checklist for mic/audio/STT/network/AI/screen context | ✅ source parity; host dialog proof open |

### Audio & STT

| # | Feature | macOS | Windows | Verdict |
|---|---|---|---|---|
| 8 | Mic capture 16 kHz mono / 0.3 s chunks | ✅ AVAudioEngine | ✅ NAudio WASAPI | ✅ |
| 9 | System audio loopback | ✅ ScreenCaptureKit (6 s startup grace, 4 s stall timeout) | ✅ WASAPI loopback | ✅ |
| 10 | Mic mute monitoring (system-level) | ✅ CoreAudio mute polling; drives verbosity policy | ✅ NAudio Communications-endpoint polling; visible muted chip; positive mute only | ✅ source parity; endpoint proof open |
| 11 | VAD state machine | ✅ Rust core | ✅ Rust core | ✅ |
| 12 | Deepgram Flux dual-lane live STT | ✅ silence pump, suspend/resume, 1.5 s pre-roll, ×4 resume retries @ 0.3 s, 80 ms keep-alive | ✅ same model, lease renewal scheduled before relay's 110 s boundary | ✅ |
| 13 | Local Whisper lane | ✅ WhisperKit base.en, 30 s context | ✅ Whisper.net base.en, auto-download w/ disk precheck | ✅ |
| 14 | Apple Speech lane | ✅ streaming drafts + batch finals | ➖ platform-native equivalent not required | ➖ |
| 15 | Nova-3 batch cloud STT | ✅ OpenRouter relay, 10 s timeout | ✅ incl. cloud-rescue gates | ✅ |
| 16 | Turn commit timing (2.0/5.0/1.2/0.35 s) | ✅ | ✅ identical literals | ✅ |
| 17 | Speaker attribution (1.5/4.0/0.15 s) | ✅ + system-audio active window 0.45 s/2.0 s/10 s flow timeout | ✅ same attribution windows | ✅ |
| 18 | Cross-lane dedup + bleed suppression | ✅ text dedup 8 s@0.50; cross-speaker 8 s@0.65; sequence 0.60; short-turn 1.5 s; containment 0.55 | ✅ same thresholds | ✅ |
| 19 | Transcript post-processing (casing/hallucination policy) | ✅ Rust core | ✅ `CoreMethods.PostProcessTranscript` + blocked-hallucination filter | ✅ |
| 20 | Answer-ready chime | ✅ `AnswerReadyChime` (4 s min interval) | ✅ optional `LiveAssistService` notification sound with 4 s gate | ✅ implemented; host audio test open |
| 21 | Transcript draft stabilizer (multi-hypothesis) | ✅ `TranscriptDraftStabilizer` (4-partial budget) | ✅ three-hypothesis agreement, common prefix, guarded trailing word across Nova/Flux | ✅ source parity; live STT host proof open |

### AI response pipeline

| # | Feature | macOS | Windows | Verdict |
|---|---|---|---|---|
| 22 | Gemini/OpenRouter SSE via ai-proxy | ✅ | ✅ | ✅ |
| 23 | Model roster + fallback (deepseek-v4-flash-0731 → gemini-2.5-flash-lite) | ✅ | ✅ identical literals | ✅ |
| 24 | Adaptive model selection (300 ms downgrade threshold) | ✅ | ✅ | ✅ |
| 25 | Adaptive response policy bands | ✅ Rust core | ✅ Rust core | ✅ |
| 26 | Speculative answers (12 words / Jaccard 0.85 / 40 % hit-rate / 3 warm-up) | ✅ | ✅ identical | ✅ |
| 27 | Response cache (256 MB / 500 items / 7-day TTL) | ✅ + AES-GCM field-level value encryption (Keychain key) | ✅ limits match; DPAPI-protected per-entry disk payload with legacy migration | ✅ implemented; host DPAPI test open |
| 28 | Stream health (first-token 6 s / abort 14 s / idle 2.8 s / repetition 0.85 per 200 chars) | ✅ | ✅ + 200 k-char ceiling | ✅ |
| 29 | Quality validator + retry coordinator (0.5× token multiplier) | ✅ 9-axis | ✅ validator + refinement loop via core | ✅ |
| 30 | Output sanitizer / delivery normalizer / text processor | ✅ | ✅ via WindowsResponseManager + core | ✅ |
| 31 | Alternatives generation + cycling | ✅ | ✅ | ✅ |
| 32 | Intent bubbles (Shorter/Add example/More technical/Stronger result/Clarify) | ✅ InteractionBubblesView + focused rewrite API | ✅ five WinUI controls call `GenerateIntentResponse` and route to the existing response pipeline | ✅ implemented; host AI smoke test open |
| 33 | Follow-up predictor + prefetch (concurrency 3, TTL 180 s) | ✅ | ✅ | ✅ |
| 34 | Silence coach (>30 s gate) | ✅ ConfidenceCoachView + SpeechConfidenceAnalyzer | ✅ SilenceGateContext + prolonged-silence suggestions + ConfidenceCoachView control | ✅ |
| 35 | System prompt cache (cached-content header) | ✅ | ✅ `select_cached_content_header` consumed | ✅ |
| 36 | ai-proxy backpressure headers (`x-budget-remaining`, `x-shed-background`) | ✅ parsed by `GeminiAPIClient`; sheds background generation while preserving interactive work | ✅ parsed into `ProxyBackpressureState`; gates speculation/prefetch | ✅ source parity; proxy contract test remains open |

### Live assistance surfaces

| # | Feature | macOS | Windows | Verdict |
|---|---|---|---|---|
| 37 | Glance bullets | ✅ `LiveAssistService` → `GlanceBulletsView` (max 5), mute-aware | ✅ `LiveAssistService` + overlay panel; shared `glance_bullets` binding regenerated | ✅ implemented; host render test open |
| 38 | Live facts strip | ✅ `LiveFactsStrip` (max 6 facts via `extract_live_facts`) | ✅ `LiveAssistService` uses shared `extract_live_facts` (max 6) | ✅ implemented; host render test open |
| 39 | Live interview guidance snapshots | ✅ service + coaching + dedicated view | ✅ checklist/recovery façade and overlay panel use shared functions | ✅ implemented; host render test open |
| 40 | Metronome pacing dot (80–160 WPM) | ✅ OverlayView | ✅ dot + label in OverlayWindow.xaml:1006+, params in AppConfig.cs | ✅ *(upgraded)* |
| 41 | Teleprompter mode (18 px/s) | ✅ | ⚠ setting toggle plus `OverlayWindow` response auto-scroll at 18 px/s; host timing/render proof remains | ⚠ source parity; host proof open |
| 42 | Transcript timeline + search + pin filter | ✅ TranscriptPanelView + search bar | ✅ TranscriptItems + FilteredTranscriptItems + search query + pinned-only filter | ✅ |
| 43 | Typewriter streaming render | ✅ | ✅ StreamingResponseView + TypewriterTextBlock | ✅ |

### Screen capture & code context

| # | Feature | macOS | Windows | Verdict |
|---|---|---|---|---|
| 44 | Window/screen target enumeration + picker | ✅ CGWindowList + CaptureTargetPickerView + ScreenCaptureViewModel | ⚠ Win32 visible-window/display enumeration and selected-target capture API; UI picker still needs host review | ⚠ source implemented; picker/host proof open |
| 45 | Multi-monitor secondary screens | ✅ | ✅ `EnumDisplayMonitors` target enumeration + bounded capture | ✅ source implemented; host proof open |
| 46 | CaptureSignature dedup (90 s, 4-component match) | ✅ | ✅ 17×16 grayscale dHash, 90 s cache, Hamming threshold 4 | ✅ source implemented; host proof open |
| 47 | Plan-gated capture cooldowns [0, 2.0, 1.0, 0.75 s] | ✅ indexed by plan sort_order | ✅ shared plan-indexed cooldown gate in `SubscriptionService` | ✅ implemented; host timing test open |
| 48 | Screen-insight prompt wiring | ✅ `buildScreenInsightPrompt()` + parser in analysis path | ✅ `BuildScreenInsightPrompt` + `ParseScreenInsightResponse` from regenerated binding | ✅ source implemented; Windows DLL ABI test open |
| 49 | Code analysis + solution panel | ✅ | ✅ CodeAnalysisService.cs + SyntaxHighlightedCodeBlock | ✅ |

### Reports, history, profiles, settings

| # | Feature | macOS | Windows | Verdict |
|---|---|---|---|---|
| 50 | Meeting report + PDF export | ✅ CGPDFContext | ✅ ReportPdfBuilder | ✅ |
| 51 | Session history store + wipe | ✅ per-user scoped index | ✅ JSON store + SessionHistoryItem UI | ✅ |
| 52 | Multi-profile management | ✅ debounced save, per-account scope, server-backed saved-profile slot claim/release | ✅ ProfileManager.cs + `saved_profile_slots` claim/release + plan-aware active-profile header | ✅ source parity; authenticated host enforcement open |
| 53 | Resume parsing/import | ✅ Rust parsing + file import | ✅ PdfPig extraction + Rust façade | ✅ |
| 54 | Settings IA | ✅ 6 tabs with latest profile, routing, history, and subscription surfaces | ✅ 6 nav sections plus active-profile header, three-way STT routing, search/filter history, Plans & billing hierarchy, adaptive liquid-material frame, and light/dark navigation palette | ✅ source/UI parity; WinUI render proof open |
| 55 | Stealth mode | ✅ `sharingType = .none` | ✅ WDA_EXCLUDEFROMCAPTURE + retries | ✅ |
| 56 | Global hotkeys | ✅ Carbon rebindable, default Option+Space | ✅ Win32 RegisterHotKey, toggle/stop/next/prev/move actions | ✅ |

### Subscription & billing

| # | Feature | macOS | Windows | Verdict |
|---|---|---|---|---|
| 57 | Plans display + checkout + portal | ✅ Plans & billing header, monthly/annual pricing, unified usage hero, two-column cards | ✅ matching hierarchy, annual display, plan capability lines, checkout/portal contracts | ✅ source parity; Windows checkout host proof open |
| 58 | Promo codes | ✅ validate_promo_code RPC | ✅ same RPC | ✅ |
| 59 | Credit packs purchase UI | ✅ `creditPacks` list + Credit Boosts mini cards, non-expiring balance copy | ✅ matching Credit Boosts cards, regional price display, Coming soon state for BDT, and `pack_id` checkout | ✅ source parity; Windows checkout host proof open |
| 60 | Offline grace cache | ✅ 24 h warn / 72 h degrade to free | ✅ identical 24 h / 72 h DPAPI-cached | ✅ *(confirmed)* |
| 61 | Post-checkout self-heal sync | ✅ calls `sync-subscription` edge function (+ AppDelegate poll on failure) | ✅ subscription/billing deep link calls `sync-subscription` then refreshes | ✅ implemented; host checkout return test open |
| 62 | Usage metering path | ✅ server-authoritative settle | ✅ read-only usage/plan summaries for display; `ai-proxy` enforces the service-role-only limit RPC for both clients | ✅ source parity; host/network proof open |

### Companion, telemetry, distribution

| # | Feature | macOS | Windows | Verdict |
|---|---|---|---|---|
| 63 | Mobile companion WebSocket | ✅ pairing key + HMAC challenge + XOR-HMAC-keystream frames (`mf-v1-frame`, 16 B nonce, HMAC-SHA256 tag), fixed-time compare | ✅ **same scheme** (`EncryptFrameText`: nonce+ciphertext+tag JSON, `CryptographicOperations.FixedTimeEquals`) | ✅ *(crypto converged since last audit)* |
| 64 | Companion heartbeat | ✅ 15 s RFC 6455 ping, 5 s handshake timeout, max 8 WS / 32 pending | ✅ 15 s heartbeat (`HeartbeatIntervalMs = 15_000`, documented "Matches macOS") | ✅ *(aligned)* |
| 65 | Crash reporting | ✅ Sentry-Cocoa (DSN, env-driven debug + trace sampling) | ✅ Sentry .NET (same environment contract, build-aware sampling, no default PII, AppDomain + WinUI exception capture) | ✅ source parity; production event proof open |
| 66 | Memory pressure budgets | ✅ 512 MB → 128 MB | ✅ identical | ✅ |
| 67 | Performance profiling | ✅ feeds auto-downgrade | ✅ local profiler | ✅ |
| 68 | Packaging / signing | ⚠ `.app` bundle + hardened-runtime codesign (dev identity or ad-hoc); **no notarization/stapling targets** | ❌ unpackaged, unsigned, no MSIX, no updater | ❌ Gap P0 (both sides incomplete; Windows further behind) |
| 69 | ARM64 | ✅ native arm64 | ⚠ project declares `win-x64;win-arm64`; publish/signing proof remains | ⚠ source parity; host package proof open |
| 70 | Localization | English hardcoded | English hardcoded | ⚠ Gap P3 (both) |

---

## 4. Behavioral Parameter Cross-Check (verified today)

All sampled literals match between `AppConfig.swift` and `AppConfig.cs`:

| Parameter | macOS | Windows | Match |
|---|---|---|---|
| Sample rate / chunk duration | 16 000 Hz / 0.3 s | same | ✅ |
| VAD threshold / hangover / max hangover / onset | 0.010 / 800 ms / 1800 ms / 100 ms | same | ✅ |
| System-audio VAD threshold / hangover / flush grace | 0.004 / 1400 ms / 2 chunks | same | ✅ |
| Turn commits local/cloud/post-final/question | 2.0 / 5.0 / 1.2 / 0.35 s | same | ✅ |
| Attribution resolution / pending-final / poll | 1.5 / 4.0 / 0.15 s | same | ✅ |
| Max partial audio / min partial | 8.0 / 0.3 s | same | ✅ |
| Online-Nova partials (min audio / interval / window / max reqs) | 1.0 / 2.4 / 4.0 s / 4 | same | ✅ |
| Cloud gates (min duration / min RMS / subscription wait) | 1.0 s / 0.005 / 0.5 s | same | ✅ |
| Primary / fallback model | deepseek/deepseek-v4-flash-0731 / gemini-2.5-flash-lite | same | ✅ |
| Max output tokens / temperature | 2048 / 0.4 | same | ✅ |
| Context tokens / history turns / summarized retention | 10 000 / 20 / 12 | same | ✅ |
| API timeout / first-token / idle / abort | 12 / 6 / 2.8 / 14 s | same | ✅ |
| Stream health interval / repetition threshold | 200 chars / 0.85 | same | ✅ |
| Speculative (words / similarity / hit-rate / warm-up) | 12 / 0.85 / 40 % / 3 | same | ✅ |
| Cache size / TTL / items | 256 MB / 7 days / 500 | same | ✅ |
| Follow-up suggestion TTL | 180 s | same | ✅ |
| Prefetch concurrency | 3 | same | ✅ |
| Memory budget | 512 MB → 128 MB | same | ✅ |
| Overlay auto-dismiss / alpha | 12 s / 0.94 | same | ✅ |
| Metronome band / teleprompter speed | 80–160 WPM / 18 px/s | same | ✅ |
| Prolonged-silence coach gate | 30 s | same | ✅ |
| Grace cache warn / degrade | 24 h / 72 h | same | ✅ |
| Whisper model / context | base.en / 30 s | same | ✅ |
| Streamed-response char ceiling | — (macOS manages via health checks) | 200 000 chars | ✅ superset |
| Regeneration cooldowns [2.0,1.5,1.0,0.75] | ✅ | ✅ SubscriptionService.TryBeginRegeneration | ✅ source |
| Intent-bubble cooldowns [1.5,1.0,0.75,0.5] | ✅ | ✅ `SubscriptionService.TryBeginIntentClassification` consumed by `GenerateIntentResponse` | ✅ source |
| Screen-capture cooldowns [0,2.0,1.0,0.75] | ✅ | ✅ `SubscriptionService.TryBeginScreenCapture` consumed by `ScreenCaptureViewModel` | ✅ source |

**Conclusion:** numeric contract aligned. All three Windows cooldown gates now have consumers: capture, response retry/regeneration, and focused intent-response rewrites.

---

## 5. Shared Rust Core — Consumption Matrix

`shared/crates/core/src/lib.rs` declares 34 modules. Binding status was rechecked against the regenerated C# (`meeting_flow_core.cs`, 11,275 lines) and Swift call sites:

| Module | Swift consumer | C# consumer | Status |
|---|---|---|---|
| circuit_breaker | CircuitBreaker.swift | CircuitBreaker.cs | ✅ |
| rate_limiter | RateLimitManager.swift | RateLimitManager.cs | ✅ |
| dead_letter_queue | DeadLetterQueue.swift | DeadLetterQueue.cs | ✅ |
| vad | VADProcessor.swift | VADProcessor.cs | ✅ |
| question_classifier | QuestionClassifier.swift | QuestionClassifier.cs (`ClassifyQuestion`) | ✅ |
| gemini_client | GeminiAPIClient.swift | WindowsResponseManager.Streaming.cs (`ParseSseChunk`) | ✅ |
| context_manager | ConversationContextManager.swift | ConversationContextManager.cs | ✅ |
| adaptive_model_selector | AdaptiveModelSelector.swift | AdaptiveModelSelector.cs | ✅ |
| adaptive_response_policy | AdaptiveResponsePolicy.swift | AdaptiveResponsePolicy.cs | ✅ |
| system_prompt_cache | SystemPromptCache.swift | SystemPromptCache.cs (`select_cached_content_header`) | ✅ |
| models (TranscriptionEnvelope) | TypeConversions.swift | TranscriptionEnvelope.cs | ✅ |
| resume_parsing | ResumeParsingService.swift | ResumeParsingService.cs (`parse_resume_profile`) | ✅ |
| code_analysis | CodeAnalysisService.swift | CodeAnalysisService.cs (code-solution plus shared screen-insight façade) | ✅ |
| speech_confidence | SpeechConfidenceAnalyzer.swift | SpeechConfidenceAnalyzer.cs | ✅ |
| follow_up_context / follow_up_predictor | FollowUpPredictor.swift | FollowUpPredictor.cs (`build_follow_up_snapshot`, `predict_*`) | ✅ |
| prefetch_prompts | PrefetchManager.swift | via WindowsResponseManager silence path | ✅ |
| language_detection | via binding (unwired) | LanguageDetectionService.cs (`detect_language`) | ✅ |
| meeting_type_normalizer | via binding (unwired) | MeetingTypeNormalizer.cs | ✅ |
| response_analyzer | via binding (unwired) | ResponseAnalyzer.cs (direct uniffi calls) | ✅ |
| response_text_processor / streaming_budget / alternatives / retry / sanitizer / quality | Response family | WindowsResponseManager.* + ResponseQualityValidator.cs | ✅ |
| transcript_post_processing | STTService+TranscriptPostProcessing.swift | WindowsSpeechPipeline.Policies.cs | ✅ |
| turn_assembly | TurnAssembly.swift (native runtime state) | TranscriptTurnCoordinator.cs (native) | ✅ by design |
| **glance_mode** | LiveAssistService (`glance_bullets`, max 5) | Services/Response/LiveAssistService.cs | ✅ binding + façade implemented; host UI open |
| **live_facts** | LiveAssistService (`extract_live_facts`, max 6) | Services/Response/LiveAssistService.cs | ✅ binding + façade implemented; host UI open |
| **live_interview_guidance** | LiveInterviewGuidanceService + LiveAnswerCoaching | Services/Response/LiveAssistService.cs checklist/recovery façade | ✅ binding + façade implemented; host UI open |
| **screen_insight** | CodeAnalysisService.swift (`build_screen_insight_prompt`, `parse_screen_insight_response`) | Services/Session/CodeAnalysisService.cs | ✅ regenerated binding + façade; Windows DLL ABI open |

### Binding correction completed locally

The Rust functions were already exported and re-exported; the checked-in C# binding was stale. Regeneration on macOS produced an 11,275-line binding containing `BuildQuestionChecklist`, `BuildScreenInsightPrompt`, `ExtractLiveFacts`, `GlanceBullets`, and `ParseScreenInsightResponse`. The three checked-in copies are byte-identical at SHA-256 `49c365b83c3c193524961507e48898a57de3c1307d18ee5a00af4c2d6eb9ab70`.

**Consequence:** the C# façades can now be compiled against the updated contract. The Windows script still must build the Windows DLL and regenerate from that DLL on the Windows host; no macOS-only binding proof is treated as Windows ABI proof.

### Binding hygiene

- All three checked-in copies are currently **hash-identical** (`49c365b83c3c193524961507e48898a57de3c1307d18ee5a00af4c2d6eb9ab70`); `windows/scripts/sync-rust-core.ps1` now asserts that equality after every Windows regeneration.
- The shared-core ownership ledger from the former standalone parity file is merged into Appendix B below.

---

## 6. Backend Contract Notes (shared by both clients)

- **ai-proxy** exposes `x-budget-remaining` (every success), `x-shed-background: 1` (below background floor + on 429), `Retry-After` (429). Both clients now consume the background-shed signal before speculative/prefetch work; interactive answers remain allowed.
- **flux-relay**: `MAX_SESSION_MS = 110 s` (Supabase Free wall-clock bound), close code 1000 "Session renewal required". Both clients schedule renewals around it (`WindowsSpeechPipeline.Flux.cs:215–232`; macOS resume/pre-roll logic). Environment-bound — revisit on tier upgrade.
- **deepgram-token** is retired (HTTP 410); neither client calls it. ✅
- **Model-roster drift risk (server-side)**: migration `20260825210225` reintroduces `gemini-3.0-flash`/`gemini-3.0-pro` into `allowed_models`, IDs that an earlier migration removed as invalid and that are absent from ai-proxy's `TOKEN_PRICES` (would bill at the unknown-model ceiling). Also `docs/01-architecture.md` names the unpinned alias while both clients pin `-0731`. Fix belongs in migrations/docs, not clients.
- **Plan authority** lives in `subscription_plans` + server-side RPCs (`check_usage_limit_v2`, `consume_request_budget`). Both desktop clients use read-only usage summaries for display while `ai-proxy` remains the enforcement boundary; the restricted service-role RPC is not called directly by either client.
- **Billing region** is server-owned (`lock_profile_billing_region` trigger); both clients correctly omit `currency` from checkout bodies. ✅

---

## 7. Prioritized Gap Ledger (current)

### P0 — Release blockers

| ID | Gap | Evidence | Remediation |
|---|---|---|---|
| W-01 | Screen capture needed target-aware capture, multi-monitor support, dedup, and cooldowns | `Platform/ScreenCaptureService.cs` now has window/display enumeration, selected-target capture, bounded JPEG encoding, fallback, and 90 s dHash dedup; Windows Graphics Capture/picker polish remains open | Complete the Windows-host picker/capture test |
| W-02 | C# binding copies were stale | Regenerated binding contains live/screen exports; three copies hash to `49c365b8…`; sync script has hash guard | Rebuild the Windows DLL and run the Windows sync/build gate |
| W-03 | No packaging/signing/update story (Windows); no notarization (macOS) | csproj `WindowsPackageType=None`; Makefile has no notarytool/stapler | Windows: MSIX or signed installer + auto-update (e.g., Velopack). macOS: add notarize+staple targets. Mirror each other as release gates |
| W-04 | 8 dead converters throw `NotImplementedException` | All eight reverse paths now return WinUI `DependencyProperty.UnsetValue`; regression test added | Run the Windows test project |
| W-05 | Windows-host validation gates incomplete | **Build/test/runtime gate fixed 2026-08-27.** Rust-core sync completed; Visual Studio MSBuild produces the Release app and test binaries; all 149 tests pass (31 focused parity tests); the freshly built app launches and is responsive. The pass also fixed an invalid compiled-binding format, duplicate constant, missing Win32 declaration, ambiguous JPEG encoder, stale credit-limit fallback, and overlay `Window`-rooted binding incompatibility. | Execute remaining device- and distribution-specific gates in §9 (capture hardware, DPAPI persistence, checkout return, multi-DPI rendering, signing/package) before any release claim |

### P1 — Feature parity gaps

| ID | Gap | Remediation |
|---|---|---|
| W-06 | Glance bullets + live facts strip | `LiveAssistService.cs` calls shared functions and the overlay has live-assist sections; host UI proof remains | Run Windows WinUI rendering/session test |
| W-07 | Live interview guidance | `LiveAssistService.cs` derives checklist/recovery state from shared functions and the overlay renders it | Run Windows transcript/guidance test |
| W-08 | Screen-insight prompt unwired | `CodeAnalysisService.cs` uses shared screen-insight prompt/parser and maps the code result | Build against the Windows DLL and run a real capture |
| W-09 | Mic mute monitoring absent | **Fixed in source.** `MicrophoneMuteMonitor` polls the Communications capture endpoint, drives a visible muted chip, and only treats positive system mute as authoritative; Windows-host endpoint proof remains |
| W-10 | Response cache encryption host proof | `ResponseCache.cs` now DPAPI-protects entries, atomically writes them, and migrates legacy plaintext | Run Windows DPAPI persistence/wipe test |
| W-11 | No crash reporting | **Fixed 2026-08-27.** `CrashReporter` initializes Sentry only when `MEETINGFLOW_SENTRY_DSN` is supplied, keeps macOS-equivalent debug/trace defaults, excludes default PII, and receives AppDomain and WinUI unhandled exceptions. |
| W-12 | `sync-subscription` host-return proof | Billing/subscription deep link now syncs then refreshes before opening settings | Run checkout-return test on Windows |
| W-13 | Credit-pack purchase surface missing | **Fixed in source.** Windows now loads the server pack catalogue/balance, renders non-expiring packs, and uses the same `pack_id` checkout contract; BDT remains explicitly unavailable until its provider is connected |
| W-14 | Cooldown gate host proof | `SubscriptionService` owns all three plan-indexed gates; capture, retry/regeneration, and focused intent-response rewrites consume them | Run timing/entitlement tests on Windows |
| W-15 | `x-budget-remaining`/`x-shed-background` unconsumed on macOS | **Fixed in source.** `GeminiAPIClient` records proxy pressure and sheds background generation on both clients; run the proxy contract test |

### P2 — Hardening

| ID | Gap | Remediation |
|---|---|---|
| W-16 | ARM64 publish proof | **Fixed in project source.** WinUI now declares `win-x64;win-arm64`; run both publish targets on the Windows host |
| W-17 | Teleprompter host rendering proof | **Fixed in source.** `OverlayWindow` auto-scrolls the response panel at the shared 18 px/s setting while the toggle is enabled; run the host scrolling test |
| W-18 | Session restore watchdog host proof | Windows now has cancellable 30 s restore watchdog + sign-in fallback | Run delayed-network restore test on Windows |
| W-19 | Usage path bypasses `check_usage_limit_v2` | **Reclassified.** The RPC is service-role-only and is correctly enforced inside `ai-proxy`; both desktop clients use read-only usage summaries for display. Windows now also consumes live credit limits/vision tier from plan rows |
| W-20 | Interview preflight degraded-state UX missing | **Fixed in source.** Windows now shows a non-invasive start checklist for mic, system audio, transcription, network, AI access, and optional screen context; capture remains the final authority |
| W-21 | Answer-ready chime host proof | Windows optional notification sound with 4 s minimum interval is implemented | Run collapsed-overlay audio test on Windows |
| W-22 | Transcript draft stabilizer missing | **Fixed in source.** Windows now uses the same three-hypothesis/common-prefix/guarded-tail behavior for live partials, including the online-Nova and Flux lanes |
| W-23 | Accessibility: only 11 `AutomationProperties.Name` in XAML | Audit all interactive controls |
| W-24 | Test coverage holes (companion E2E, subscription network paths, Whisper inference, UI automation) — 85 tests across 8 files | The new stabilizer has a regression test; companion/network/inference/UI automation still require Windows-host coverage |
| W-25 | Parity documentation split across multiple files | **Fixed.** This audit now contains the shared-core ledger, gap ledger, and host gates; parity-specific duplicate Markdown files were removed |
| W-26 | Latest macOS settings redesign was not reflected in Windows | **Fixed in source.** Windows now mirrors the active-profile header, three-way transcription routing, plan-aware answer-model picker, Plans & billing hierarchy, annual plan cards, Credit Boosts, and history search/filter/detail/legend states. Its frame now uses the same restrained liquid-material treatment; the always-visible overlay control bar and popovers use adaptive light/dark glass brushes. Run Windows visual/DPI smoke checks and authenticated profile/checkout flows. |

### P3 — Nice-to-have

- Localization infrastructure (both platforms hardcoded English).
- WinUI XAML compiler diagnostic failure on the current host; unblock this before asserting rendered-motion parity.
- Diagnostics/log-export UI (Windows).

---

## 8. Corrections to the 2026-08-25 Audit

| Previous claim | Current reality |
|---|---|
| "macOS parses backpressure headers" (W-07 framed as Windows-only gap) | **Resolved.** Both desktop clients parse the proxy background-shed headers and protect interactive work from being starved by background generation. |
| "Companion crypto diverges; cadence 5 s vs 15 s" (previous audit W-11) | **Resolved.** Both sides now use the same XOR-HMAC-keystream frame scheme (`mf-v1-frame`, HMAC-SHA256 tag, fixed-time compare) and 15 s heartbeat. |
| "Intent bubbles UI surface unverified on Windows" (#27) | **Resolved in source.** Five WinUI controls now invoke focused rewrite intents through `GenerateIntentResponse`; Windows-host AI smoke proof remains open. |
| "Metronome/teleprompter surfaces unverified" (#32/#33) | Metronome dot and teleprompter scrolling are now present in the Windows source; host rendering proof remains open. |
| "Subscription grace cache parity unverified" (#49) | **Confirmed parity** — 24 h/72 h DPAPI-cached in `SubscriptionService.cs:228–334`. |
| "WinUI missing many services (WAF-era analysis)" (older memory note) | Obsolete — WinUI is now the only Windows variant and carries the full service set. |
| Flux cap described as client-encoded only | Both clients actively schedule renewals around the 110 s boundary; server closes with 1000 "Session renewal required". |

---

## 9. Verification Checklist (from the 2026-08-18 contract — Windows host still open)

### Completed locally on macOS

- [x] Direct source cross-check against macOS Swift, Windows C#/XAML, shared Rust, and sync script.
- [x] Regenerated all three C# binding copies and verified SHA-256 equality.
- [x] Added binding hash guard to `windows/scripts/sync-rust-core.ps1`.
- [x] Added source-level parity implementations for capture targets, shared screen insight/live assist, converters, DPAPI cache, cooldowns, focused intent rewrites, restore watchdog, subscription sync, and Windows backpressure gating.
- [x] Added source-level parity implementations for Windows mute monitoring, credit packs, teleprompter scrolling, interview preflight, ARM64 RID declaration, and transcript draft stabilization; macOS now consumes proxy background-shed headers too.
- [x] Cross-checked the latest macOS settings/history/overlay commits and updated Windows active-profile management, profile-slot enforcement, three-way transcription routing, plan-aware model roster, Plans & billing UI, annual pricing, Credit Boosts, history search/filter/detail/legend states, first-session selection, and 240 px overlay geometry.
- [x] Added regression coverage for converter reverse paths, proxy backpressure state, and transcript draft stabilization.
- [x] Rust/core behavior remains the source of truth; no Windows runtime claim was inferred from the Mac-only checks.

### Must run on the Windows machine

- [ ] Full `MeetingFlow.Tests` run + Release WinUI build
- [ ] `.\windows\scripts\sync-rust-core.ps1` succeeds for the Windows DLL and regenerated binding
- [ ] `.\windows\scripts\verify-winui-parity.ps1 -Configuration Release` succeeds
- [ ] Confirm the three generated C# copies remain hash-identical after Windows regeneration
- [ ] Launch/auth/onboarding/settings at 100/125/150/200 % DPI
- [ ] Mic-only and mic+loopback sessions in Zoom, Google Meet, Teams
- [ ] Flux: ready / rejected / mid-turn drop / renewal / quota-exhaustion
- [ ] Signed unpackaged launch, DPAPI persistence, DWM exclusion, hotkeys
- [ ] Report persistence, companion pairing, clean upgrade/uninstall
- [ ] Target-aware capture across visible windows, primary display, and secondary display; verify perceptual dedup *(W-01 host gate)*
- [ ] Cross-platform companion pairing (macOS host ↔ mobile, Windows host ↔ mobile)
- [ ] *(new)* Regenerated C# bindings compile + glance/facts/guidance façade smoke tests
- [ ] *(new)* Intent bubble rewrite smoke test: each of the five controls replaces the current answer without adding a fake interviewer turn
- [ ] *(new)* Screen-insight parse and code-solution path against a real Windows capture
- [ ] *(new)* DPAPI cache persistence/wipe, 30-second restore timeout, checkout return sync, and notification chime
- [ ] *(new)* Visual parity smoke: active profile create/delete limits, Smart Saver lane summary, monthly/annual toggle, Credit Boosts regional state, and history search/filter at 100/125/150/200% DPI

---

## 10. Remediation Roadmap

```mermaid
gantt
    dateFormat YYYY-MM-DD
    title Windows parity to macOS source-of-truth
    section P0 Blockers
    Run converter regression/build (W-04) :w04, 2026-08-26, 1d
    Rebuild Windows DLL + bindings (W-02) :w02, 2026-08-26, 1d
    Capture host picker proof (W-01)         :w01, 2026-08-27, 3d
    Packaging/signing/update (W-03)       :w03, 2026-08-27, 7d
    Host gate execution (W-05)            :w05, after w01 w03, 5d
    section P1 Features
    Glance/live-facts host smoke (W-06)   :w06, after w02, 1d
    Live guidance host smoke (W-07)       :w07, after w06, 1d
    Screen-insight host smoke (W-08)     :w08, after w02, 1d
    Cache encryption host test (W-10)     :w10, 2026-09-01, 1d
    Sentry production-event smoke (W-11)  :w11, 2026-09-02, 1d
    sync-subscription host return (W-12)  :w12, 2026-09-02, 1d
    Cooldown host tests (W-14)            :w14, 2026-09-03, 1d
    section P2 Hardening
    ARM64 + teleprompter + preflight host proof (W-16..20) :w16, 2026-09-08, 3d
    Accessibility + tests (W-23..24)    :w23, 2026-09-11, 3d
```

**Definition of done (per feature):** implemented against shared Rust core where applicable → regenerated bindings if core changed → C# syntax check → semantic build → unit test in `MeetingFlow.Tests` → this parity audit updated in the same change → relevant Windows-host gate executed.

---

## Appendix A — Sources analyzed (this audit)

- `Sources/MeetingFlow/**` (138 Swift files, inventoried per directory)
- `windows/MeetingFlow.WinUI/**` (112 C# + 14 XAML), `windows/MeetingFlow.Tests/**` (8 files, 85 tests), `windows/scripts/*.ps1`, `windows/BUILD-RUN-WINUI.md`
- `shared/crates/core/src/lib.rs` + module list; generated bindings hash-compared (pre-fix baseline `f6cb9cb4…`, current `49c365b8…`)
- `supabase/functions/*` (ai-proxy, flux-relay, create-checkout, create-portal, stripe-webhook, sync-subscription, admin-users, deepgram-token)
- `supabase/migrations/**` (plans, credits, leases, promo, region lock)
- `web/lib/plans.ts`, pricing page, Makefile, `Package.swift`, and this audit

## Appendix B — Shared-core ownership ledger

This section is the consolidated replacement for the former standalone parity
ledger. The rule remains: new business decisions land in the shared Rust core
first; Swift and C# own only platform UI, permissions, capture, and transport
orchestration.

| Shared module | Swift façade | C# façade | Status |
|---|---|---|---|
| Circuit breaker / rate limiter / dead-letter queue | `Core/Infrastructure/*.swift` | `Services/Infrastructure/*.cs` | ✅ |
| Response cache keying and eviction | `Services/Response/ResponseCache.swift` | `Services/AI/ResponseCache.cs` | ✅; Windows adds DPAPI at rest |
| Response quality, sanitizer, alternatives, retry, streaming budget | `Services/Response/*` | `Services/AI/WindowsResponseManager.*` | ✅ |
| Question classification and VAD thresholds | `Services/STT/QuestionClassifier.swift`, `VADProcessor.swift` | `Services/AI/QuestionClassifier.cs`, `Services/Audio/VADProcessor.cs` | ✅ |
| Conversation context and prompt contracts | `Services/AI/ConversationContextManager.swift` | `Services/AI/ConversationContextManager.cs` | ✅ |
| Gemini/SSE parsing and model selection | `Services/AI/GeminiAPIClient.swift` | `Services/AI/WindowsResponseManager.Streaming.cs`, `AdaptiveModelSelector.cs` | ✅ |
| System-prompt cache and transcription envelope | `Services/AI/SystemPromptCache.swift`, `RustCore/TypeConversions.swift` | `Services/AI/SystemPromptCache.cs`, `Services/CoreMappings.cs` | ✅ |
| Adaptive response, resume parsing, code analysis | `Services/AI/*` | `Services/AI/*`, `Services/Session/*` | ✅ |
| Speech confidence, follow-up context/predictor, prefetch prompts | `Services/STT/*`, `Services/AI/*` | `Services/AI/*` plus response manager façades | ✅ |
| Transcript post-processing and turn assembly decisions | `Services/STT/*` | `Services/Audio/WindowsSpeechPipeline.*` | ✅; native ordered state by design |
| Glance mode, live facts, live interview guidance | `Services/Response/LiveAssistService.swift` | `Services/Response/LiveAssistService.cs` | ✅ |
| Screen insight prompt/parser | `Services/AI/CodeAnalysisService.swift` | `Services/Session/CodeAnalysisService.cs` | ✅ |

The generated C# binding copies remain synchronized by hash, and
`windows/scripts/sync-rust-core.ps1` verifies that equality after regeneration.
The remaining binding/build/capture assertions in §9 are Windows-host evidence
gates, not unresolved ownership gaps.

Native by design on macOS: CoreAudio/ScreenCaptureKit, Keychain, process
disguise, hotkeys, and SwiftUI. Native by design on Windows: WASAPI loopback,
DPAPI credentials, DWM stealth, hotkeys, URI registration, and WinUI/XAML.
Both platforms keep OAuth/session HTTP and Whisper host bindings native while
sharing the backend contract and Rust decision modules.
