## Plan: WinUI 3 Full Parity With macOS Source

Deliver full feature and UI/UX parity in WinUI 3 within 4-6 weeks by treating the macOS app as canonical behavior, preserving shared core architecture, and hard-gating release on CI build success, automated parity tests, and manual regression checks. Keep WPF as fallback until WinUI GA. Use a parity matrix + golden behavioral baselines so future changes remain cross-platform safe.

**Steps**
1. Phase 0 - Parity Baseline and Freeze (2-3 days): establish source-of-truth artifacts from macOS and lock parity targets before coding. Produce a screen-by-screen and feature-by-feature parity matrix referencing concrete symbols and flows. Record animation specs (durations, easing, sequencing), interaction rules, and state transitions. Mark all required parity items as Must/Should/Nice-to-have. This phase blocks all other phases.
2. Phase 1 - Shared Core Extraction and Contract Hardening (parallelizable by module, 4-5 days): move cross-platform domain/services from Windows app projects into a shared Windows core library consumed by both WPF and WinUI. Keep platform shims for windowing, tray, hotkeys, stealth, and capture. Introduce explicit cross-platform contracts for EventBus events, Response pipeline, session orchestration, and settings/profile persistence. Depends on 1.
3. Phase 2 - UI Parity Implementation in WinUI 3 (7-10 days): rebuild/align each macOS screen and component in WinUI with macOS-first visual fidelity while still respecting Windows accessibility/platform behavior. Implement parity for overlay states, transcript panel, streaming response rendering, settings/onboarding/auth flows, status/tray interactions, and all micro-interactions. Use a tokenized design system (spacing, typography, colors, elevation, radii, motion tokens) to prevent drift. Depends on 1; can run partially parallel with 2 per screen domain.
4. Phase 3 - Behavior and Interaction Parity (4-5 days): close functional gaps in hotkeys, stealth mode, compact/expanded transitions, transcript search/pin/undo/clear, follow-up suggestions, teleprompter/metronome behaviors, and session restoration. Validate all event ordering and cancellation semantics against macOS truth flows. Depends on 2 and 3.
5. Phase 4 - Parity Test Harness and Golden Baselines (4-5 days): port missing macOS behavioral tests to Windows parity tests and add cross-platform golden assertions for prompt/system-instruction construction, adaptive response banding, settings impact, and naturalness constraints. Add WinUI-specific integration tests for window/tray/hotkey/stealth flows and async streaming cancellation. Depends on 2 and 3; can overlap late with 4.
6. Phase 5 - Performance, Reliability, and GA Readiness (3-4 days): profile startup, memory, UI render, STT latency, and response streaming latency. Tune dispatcher usage, virtualization, and batching to match macOS behavior and smoothness. Run full regression matrix on Windows 10/11 environments and finalize release checklist. Depends on 4 and 5.
7. Cutover and Rollout: release WinUI behind staged ring deployment while keeping WPF fallback toggle and rollback path until WinUI meets stable production thresholds for at least one full usage cycle.

**Parallelization and Dependencies**
1. Blocking path: 1 -> 2 -> 3 -> 4 -> 5 -> 6 -> 7.
2. Parallel track A (while 3 is active): design token system and reusable WinUI component primitives.
3. Parallel track B (while 3 and 4 are active): parity test authoring for service/domain layers.
4. Parallel track C (while 5 is active): performance instrumentation and scenario replay tooling.

**Relevant files**
- Sources/MeetingFlow/Core/App/main.swift - macOS app lifecycle and startup truth.
- Sources/MeetingFlow/UI/Main/UnifiedWindowController.swift - canonical floating window behavior, hotkeys, sizing/movement semantics.
- Sources/MeetingFlow/UI/Main/UnifiedView.swift - primary container, resizing behavior, global state composition.
- Sources/MeetingFlow/UI/Main/ControlBarView.swift - control/header interactions and popover/menu behaviors.
- Sources/MeetingFlow/UI/Main/OverlayView.swift - largest parity surface (transcript, streaming responses, actions, indicators, coaches, visual states).
- Sources/MeetingFlow/UI/Components/TypewriterText.swift - streaming text animation behavior reference.
- Sources/MeetingFlow/UI/Components/InteractionBubblesView.swift - follow-up interaction model.
- Sources/MeetingFlow/UI/Settings/SettingsView.swift - settings IA and flow parity.
- Sources/MeetingFlow/UI/Auth/AuthGateView.swift - auth gating flow and transitions.
- Sources/MeetingFlow/Services/STT/STTService.swift - STT runtime behavior, VAD/partial/final timing model.
- Sources/MeetingFlow/Services/Response/ResponseManager.swift - end-to-end response orchestration truth.
- Sources/MeetingFlow/Services/AI/ConversationContextManager.swift - prompt/system-instruction context-building truth.
- Sources/MeetingFlow/Services/AI/AdaptiveResponsePolicy.swift - adaptive response rules truth.
- windows/MeetingFlow.WinUI/App.cs - WinUI lifecycle and startup wiring.
- windows/MeetingFlow.WinUI/Program.cs - WinUI bootstrapping and dispatcher initialization.
- windows/MeetingFlow.WinUI/Views/OverlayWindow.xaml - WinUI overlay parity implementation.
- windows/MeetingFlow.WinUI/Views/SettingsWindow.xaml - settings visual/interaction parity.
- windows/MeetingFlow.WinUI/Views/AuthWindow.xaml - auth parity surface.
- windows/MeetingFlow.WinUI/Views/OnboardingWindow.xaml - onboarding parity surface.
- windows/MeetingFlow.WinUI/Services/HotkeyService.cs - global shortcut parity.
- windows/MeetingFlow.WinUI/Services/WindowStealthManager.cs - stealth and capture behavior parity.
- windows/MeetingFlow.WinUI/Services/AnimationHelper.cs - motion parity implementation.
- windows/MeetingFlow.WinUI/Services/ThemePalette.cs - visual token/brand fidelity mapping.
- windows/MeetingFlow.Windows/* - WPF fallback reference and temporary production safety path.
- windows/MeetingFlow.Tests/ResponseAndSpeechTests.cs - existing Windows tests to extend for parity.
- Tests/MeetingFlowTests/AdaptiveResponsePolicyTests.swift - test behavior to mirror in C# parity suite.
- Tests/MeetingFlowTests/PromptRegressionTests.swift - prompt/system instruction golden test source.
- Tests/MeetingFlowTests/SettingsImpactTests.swift - settings-driven behavior parity source.
- Tests/MeetingFlowTests/NaturalnessValidationTests.swift - quality/naturalness parity source.

**Verification**
1. Build gate: dotnet build windows/MeetingFlow.sln -c Release succeeds on Windows CI.
2. Unit/service parity gate: Windows parity test suite mirrors critical macOS test categories and passes at 100% for defined parity cases.
3. Integration gate: WinUI app scenario tests pass for auth, overlay lifecycle, start/stop capture, transcript streaming, response streaming, settings persistence, and hotkeys.
4. Visual parity gate: screenshot/video diff checklist passes on all core screens/states against macOS references.
5. Manual UX regression gate: deterministic checklist for flows and interactions (hover/focus/keyboard/timing/animations) passes.
6. Reliability gate: long-session soak tests (60-90 min) show no critical leaks/crashes and acceptable latency stability.
7. Rollback gate: WPF fallback path remains buildable and launchable until WinUI GA signoff.

**Decisions**
- Include scope: full parity v1 with macOS as source of truth.
- Include scope: keep WPF as fallback until WinUI is GA-ready.
- Include scope: macOS visual fidelity prioritized where conflict exists, while preserving Windows accessibility and system integration.
- Include scope: release only when CI build, automated parity tests, and manual checklist all pass.
- Exclude scope for this cycle: new net-new product features unrelated to parity, non-Windows platform rewrites, and major backend architectural changes not required for parity.

**Scalability and Future-Proofing**
1. Establish a canonical behavior spec: maintain a versioned parity contract document tied to symbols/tests so macOS and Windows evolve without drift.
2. Shared core first: move all business/domain logic into a shared library with thin platform adapters to reduce duplicate fixes and accelerate new platforms.
3. Design token pipeline: store visual tokens/motion tokens centrally and generate platform-specific resources to avoid future pixel drift.
4. Golden prompt snapshots: use approved baseline prompt/response-policy fixtures to catch subtle regressions immediately.
5. Observability layer: standardized event/latency/error telemetry schema across platforms for real-world parity monitoring.
6. Release rings and feature flags: ship risky changes behind flags and staged rollout to de-risk parity updates.

**Risks and Mitigations**
- Risk: command-state drift between frameworks. Mitigation: command abstraction + explicit CanExecute invalidation tests.
- Risk: WinUI binding/converter differences. Mitigation: ViewModel-computed properties where converter parity is weak.
- Risk: global hotkey and stealth edge cases on OS variants. Mitigation: dedicated platform matrix tests on Windows 10/11.
- Risk: animation mismatch despite functional parity. Mitigation: motion token specs + frame-level validation clips for critical interactions.