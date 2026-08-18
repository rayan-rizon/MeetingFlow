# macOS to Windows Native Parity Contract

Date: 2026-08-18

## Decision

The shipping macOS app is the behavioral source of truth. Windows must preserve
the same workflows, state transitions, business rules, provider routing,
failure behavior, visible information hierarchy, and persistence semantics.
Platform mechanics stay native: SwiftUI/AppKit/CoreAudio/Keychain on macOS and
WinUI/DWM/WASAPI/DPAPI on Windows. Pixel identity is not the target; equivalent
Windows-native behavior and visual hierarchy are.

## Architecture boundary

1. Pure policy and business logic belongs in `shared/crates/core` and is called
   through the generated Swift and C# façades.
2. Capture, windowing, credentials, hotkeys, and UI composition remain native.
3. Provider credentials stay server-side. Desktop clients call only the
   authenticated Supabase relays, which remain the metering boundary.
4. A provider socket is usable only after its explicit readiness event, not
   merely after an HTTP/WebSocket upgrade.
5. Local, Windows-host, signed-package, and real-meeting validation are separate
   release states and must never be reported as interchangeable.

## Source-to-render parity matrix

| Contract | macOS source | Windows equivalent | Current state |
|---|---|---|---|
| Authentication and session refresh | `Services/Auth/SupabaseService.swift`, `UI/Auth` | `SupabaseService.cs`, `AuthWindow` | Implemented; Windows-host flow still required |
| Onboarding and permission gates | `UI/Onboarding.swift` | `OnboardingWindow` | Implemented; native device matrix required |
| Mic plus other-party audio | CoreAudio/ScreenCaptureKit | WASAPI mic/loopback | Native equivalents implemented |
| Local final/draft safety lane | WhisperKit plus Apple Speech | Whisper.net | Initialized for every STT mode so cloud fallback remains usable |
| Batch cloud STT | Nova-3 relay path; 500 ms cold subscription-readiness ceiling | Same relay and readiness ceiling | Implemented |
| Nova live drafts | Native local draft cadence; bounded Nova fallback if the local lane fails | Whisper.net draft cadence; same 1.0 s / 2.4 s / 4.0 s / four-request fallback | Implemented in this parity pass |
| Live STT | Two authenticated Flux sockets | Two authenticated Flux sockets | Implemented in this parity pass |
| Flux lifecycle | Connected, draft, eager EOT, resume, final | Same captured-wire event model | Implemented and portable semantic-build verified |
| Turn finalization | Provider EOT or bounded batch continuation | Same | Implemented |
| Transcript cleanup | Shared Rust casing/hallucination policy | Same Rust policy | Implemented in this parity pass |
| Speaker attribution | Source lane, peak RMS, bounded reconciliation | Same | Peak-RMS and source-lane parity added; real-device matrix required |
| Cross-lane deduplication | Prefer proven system-audio turn | Source-aware bounded dedupe | Implemented for normal ordering; adversarial late-system ordering remains a Windows-host test case |
| Speculative AI | 12-word likely-question gate, 0.85 reuse threshold, ROI guard | Same | Implemented in this parity pass |
| Response cache/live stream/fallback | `ResponseManager` pipeline | `WindowsResponseManager` | Shared budgets, retry decisions, stream recovery, validation, finalization, policy fitting, and retryable failure UI implemented |
| Silence coach | 30-second quiet gate, candidate-participation gate, shared silence prompt/parser | WinUI timer and authenticated shared-core suggestion path | Implemented; Windows-host timing/UI test required |
| Overlay transcript/answer/warnings | SwiftUI overlay | WinUI overlay | Equivalent surfaces; recoverable warning banner added |
| Code/screen context | Screen capture and code panel | Windows Graphics Capture and WinUI code panel | Implemented; native visual test required |
| Reports/history | Report view and session store | Report panel and session store | Implemented; content fixture comparison required |
| Settings | Six macOS settings surfaces | Six Windows navigation surfaces | Equivalent information architecture |
| Mobile companion | Local WebSocket companion | Local WebSocket companion | Implemented; paired-device test required |
| Stealth/window behavior | AppKit sharing exclusion | DWM display affinity | Native equivalents; Zoom/Meet/Teams verification required |

## Failure contracts

- If Flux cannot become provider-ready, audio remains owned by the initialized
  batch/local lane and the overlay shows a recoverable warning.
- If either live lane drops, both lanes return to batch mode together; no dead
  socket may continue swallowing audio.
- Candidate bleed suppression never starves VAD state. A silence pump keeps the
  live provider stream continuous while a lane is intentionally suppressed.
- Partial decoding uses only the newest eight seconds; final decoding retains
  the complete bounded turn.
- Nova normally drafts locally at the 300 ms cadence. If that native lane
  fails, Nova partials are limited to a one-second minimum, 2.4-second refresh,
  newest four-second window, and four paid requests per speech segment.
- A completed interviewer question commits after 350 ms. Ambiguous or candidate
  speech retains the 1.2 s continuation window.
- Speculative output is never rendered until the final transcript is at least
  0.85 Jaccard-similar and the response passes the shared quality validator.
- Offline, quota-exhausted, invalid, or unrecoverable model output is not
  rendered as canned AI prose. The overlay keeps the failed turn and exposes a
  native Retry action.
- Silence suggestions are requested only after more than 30 seconds without
  mic/system speech and only after candidate participation; new speech clears
  the state and cancels in-flight suggestion work.

## Verification gates

### Portable/local gates

- Rust and Swift regression tests.
- C# syntax validation for every edited source.
- Semantic build of the real Windows service/model/binding graph with Windows
  package references while PRI/XAML packaging is disabled.
- Captured-wire Flux parser fixtures and deterministic timing/policy fixtures.
- XML validation of every XAML resource.

### Windows-host gates

- Full `MeetingFlow.Tests` run and Release WinUI build.
- Launch/auth/onboarding/settings navigation at 100%, 125%, 150%, and 200% DPI.
- Mic-only and mic-plus-loopback sessions in Zoom, Google Meet, and Teams.
- Flux ready, rejected, mid-turn drop, renewal, and quota-exhaustion scenarios.
- Signed unpackaged launch, DPAPI persistence, DWM capture exclusion, hotkeys,
  report persistence, companion pairing, and clean upgrade/uninstall behavior.

Until those Windows-host gates pass, this work is locally implemented and
semantically compiled, not a verified Windows release.
