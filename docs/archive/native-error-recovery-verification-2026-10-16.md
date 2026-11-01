# Native error recovery: implementation and verification

Date: 16 October 2026 (Asia/Dhaka). Changes are local; no commit, push, deployment or production transaction was performed.

## Implemented behavior

| Scenario | macOS | Windows |
|---|---|---|
| Selected model cannot run / low memory | Model-specific memory admission, critical-pressure gate, persistent explanation and retry. | Architecture and model-memory admission, plus AVX/AVX2/FMA/F16C checks for the bundled x64 CPU runtime before native calls. |
| Low storage | Destination-volume check includes conservative working-space budget and counts the selected cached variant only. Cocoa/POSIX write failures have actionable copy. | Per-model download/scratch-space budget replaces the shared 250 MB threshold. Disk-full HRESULTs and permission failures have safe recovery copy. |
| Download/load interruption | Explicit idle/downloading/loading/ready/failed/paused/cancelled states, persistent Settings/overlay notice, retry, and scoped cache repair when loading fails. Cancelled/superseded work cannot restore a released model or update newer progress. | Persistent state and retry in Settings; live warning points there. Empty and truncated known-length downloads are rejected; partial HTTP-like streams restart without duplicated bytes. Only a model-load exception invalidates cached weights; missing runtime libraries do not. |
| Memory-pressure interruption | Model unload explains why; failed/paused models require explicit retry. | Model unload explains why; failed/paused models require explicit retry. Inference and initialization share serialization locks. |
| Preflight | Unavailable models no longer claim to be loading. Actual failure or loading state is shown. | Explicit phase copy replaces readiness-only loading claims. Cloud preflight correctly distinguishes online and offline. |
| Microphone/speaker/capture failures | Startup and capture messages use the safe formatter; known permission instructions remain. | Unknown driver and format failures are normalized. Known device recovery instructions remain. |
| Auth, AI and limits | Existing friendly mapping preserved; code-analysis and capture bypasses removed. | Only typed authored errors can supply visible copy. Unknown authentication and JSON/parser errors no longer pass through. Authored credit, plan, verification and update instructions remain actionable. |
| Billing/account deletion | Visible cancellation/portal/checkout failures, browser-open failure handling, safe promo copy; uncertain deletion/purchase outcomes do not claim rollback. | Visible checkout/portal/refresh failures, promo HTTP-status checks before decoding, safe promo errors; uncertain deletion does not claim rollback. Existing purchase request IDs remain unchanged. |
| History saving | Failed sessions stay in memory; persistent History & Data message and retry. Deleting an unsaved session removes it from the retry set. Account scope is checked before async callbacks update recovery state. | Failed sessions stay in memory; persistent History & Data message and retry. Deletes and account switches clear matching pending state. |
| Updates | Sparkle remains responsible for signed update UI and verification. | Update-check/download failures use safe resource/network copy and retain retry. Installed-app behavior and shutdown policies remain covered by existing tests. |

Resource budgets are conservative admission/working-space policies, not benchmark certifications or download-size claims. Native model initialization remains the final capability check. Cloud transcription is never selected automatically by these changes; internet and credit requirements are disclosed. Recovery notices for a local model are hidden after choosing cloud-only routing.

## Executed verification

| Layer | Result | Scope |
|---|---|---|
| macOS build and focused tests | **178 passed** (172 XCTest + 6 Swift Testing) | Error/auth/proxy mappings, preflight, STT, language handling, memory-relief policy, system-audio health, response reliability, encryption/persistence, save retry and deletion safety. |
| macOS production component rendering | **12 captures** at 640 / 760 / 900 points | Storage, memory, unsupported-model and download/load recovery cards. Representative 640-point captures inspected for readable text and recovery buttons. These are rendered components, not full app/device fault injection. |
| Windows portable policy tests | **89 passed** | Production formatter/resource policy, update policies, existing portable UI/source contracts. The 12 native Rust FFI cases were excluded because this Mac lacks their loadable library; they still require the native test environment. |
| Windows managed integration tests | **7 passed**, Release | Links production Whisper service/state against Whisper.net 1.9.0. Covers serialized unload, persistent resource failures, explicit retry, warning deduplication, complete/resumed/non-seekable downloads, and rejection of empty/truncated files. UI dispatch/config/logging/Rust language lookup are deterministic substitutes. No native model inference occurs. |
| Windows message probes | **23 passed, 0 failed** | Production formatter plus extracted current auth/promo methods using mocked services. All seven previous Windows safe-copy/recovery failures now pass. |
| Native + panel recovery contract tests | **9 passed** | Guards against raw UI errors, unknown deletion rollback claims, missing recovery controls and entering the speech runtime before resource/CPU checks. |
| Web Cloudflare test suite | **36 passed** | Includes User/Admin error normalization, billing references, authentication recovery, promotion/security copy, and existing web behavior. |
| Static validation | Passed | 170 Windows C# files parse with no syntax errors; both modified XAML documents and Border content contracts parse; CI YAML parses; git diff whitespace checks pass. |

A managed recovery test step was added to Windows CI. It has not run remotely because these changes have not been pushed.

## Verification boundaries

- The configured Windows machine at 192.168.50.182 remains unreachable: SSH returns `No route to host`.
- The full WinUI build was attempted. NuGet runtime package downloads timed out, followed by package restore errors. A complete Windows build and XAML compilation are **not verified** by the passing portable checks or C# syntax scan.
- Actual Windows dialogs, OS permissions, Bluetooth/USB disconnection, real low-storage/low-memory behavior, native inference, and signed installer/updater failures still require a Windows host. Equivalent physical-device and signed-update checks were not performed on macOS either.
- Tests simulate resource failures and write failures; they do not fill the user’s disk or exhaust system memory. No real payment, deletion, or provider fault injection was performed.
- Failed history remains in memory until retry; users are instructed to keep the app open and retry before signing out. Forced termination cannot persist data while storage remains unavailable.

## Reproduce

```sh
swift test --filter 'HistorySaveRecoveryTests|NativeRecovery|ErrorPresentationTests|InterviewPreflightTests|ProxyErrorMappingTests|STTHardeningTests|MemoryPressureResponderTests|SystemAudioHealthTests|UserFacingMessageTests|ResponseManagerReliabilityTests|OAuthRegressionTests|Onboarding|LanguageHandlingTests|LocalDataProtectionTests|ResponseCachePersistenceSecurityTests|SavedProfile'
dotnet test windows/MeetingFlow.RecoveryTests/MeetingFlow.RecoveryTests.csproj --configuration Release
dotnet test windows/MeetingFlow.PolicyTests/MeetingFlow.PolicyTests.csproj --filter 'FullyQualifiedName!~LiveAnswerCoachingParityTests'
node --test Tests/security/native-recovery.test.mjs Tests/security/panel-error-states.test.mjs
# From web/ with Node >=22:
npm run test:cloudflare
```

Local logs, probe fixtures and rendered PNGs: `/tmp/mf-native-fix-evidence/`.

### Required Windows host checks before release

Build both shipped architectures; run the full native test project with the Rust DLL available. Then verify denied microphone access, absent/disconnected audio endpoints, unsupported CPU/runtime, resource admission, interrupted/corrupt downloads, history-save recovery, offline/expired-session/credit failures, checkout/portal browser failures and an actual signed old-to-new upgrade. Confirm actionable visible text and usable retry/settings controls for each failure.

## Final offline-transcription copy crosscheck

Removed the contact-support control from macOS and Windows offline recovery, including the macOS model-load failure sentence. Recovery now offers the failure explanation, Retry setup, scoped Download again when appropriate, and transcription-option instructions. Added regression checks to prevent support controls/copy returning to this flow.

Final rerun: 178 macOS checks, 89 Windows portable policy checks, 7 Windows managed integration checks and 9 native/panel contract checks passed. Regenerated all 12 macOS recovery captures; inspected 640-point load-failure and unsupported-device cards to confirm no support button or support wording. Windows recovery XAML parses and retains failure text and retry. The Windows host was checked again and still returned No route to host; on-device verification remains unavailable.

## Support contact eligibility crosscheck (2026-10-16)

Support is offered when the request contains information a support/admin operator can investigate: account restrictions, traceable admin permission/configuration failures, server-side billing failures, unresolved account deletion, admin setup failure, and ambiguous purchase outcomes. Support controls are gated on a safe reference, server status, or typed failure classification. Next.js error-boundary support links require a server digest. An admin action error includes its generated reference and safe database code.

Connectivity/session expiry, validation and promo errors, missing records, transaction conflicts, device permissions/capability, local storage/memory, offline model setup, and browser launch failures use retry, sign-in, edit, refresh, or settings guidance without a support link.

Final focused checks for this pass: 11 macOS recovery/history tests; 90 Windows portable policy tests (native Rust FFI cases excluded); 7 Windows managed recovery integration tests; 11 native/panel UI contracts; 36 web Cloudflare tests; web lint and TypeScript checks. A full Windows WinUI build could not run on this Mac because the Windows project assets were not restored; the Windows device remains unreachable, so dialogs and bindings still require host verification.

Commit preflight compiled the production exception declarations and error formatter in an isolated .NET executable with warnings treated as errors. All 9 status, safe-copy and support-eligibility checks passed. Account-deletion failures now pass their HTTP status to the base service exception, so concrete and interface consumers read the same status. The 11 native/panel contracts also passed again.
