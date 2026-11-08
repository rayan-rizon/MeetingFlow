# macOS / Windows parity audit — 7 November 2026

Status: **confirmed source differences fixed; full native and visual parity remains unverified**.

Reference: current macOS source at base commit `575d834a3`, with the local Windows changes described below. No release, deployment, push, or production backend change was made. Historical Windows test reports are not evidence that this source builds or behaves identically today.

## Method and evidence boundaries

Used Graphify for navigation, SwiftUI Pro for the macOS reference, Better Interface and its accessibility/layout/type/color/UI/writing checks for presentation, test-driven development for the behavioral regression, and Verification Before Completion. Inspected current platform services, settings and overlay sources; ran the repository STT regression contract and the existing cross-platform policy/presentation suites. Inspected the running Mac settings accessibility tree. Resumed the user-selected local Windows 11 ARM VMware VM for native verification.

The portable Windows suite compiles selected real C# production files and calls the optimized **macOS** Rust library through C# bindings. Some UI tests assert XAML/source contracts. These are useful regression checks, but are not a Windows app build, Windows DLL ABI test, screenshot comparison, or end-to-end service test.

Mac capture protection made ordinary app screenshots blank. Accessibility inspection and source review remain usable; no screenshot-based visual match is claimed. No real meeting, payment, microphone/device-switch test, or live AI/provider replay was performed in this audit.

## Confirmed differences fixed

| Priority | Area | Before | Current local change | Evidence |
| --- | --- | --- | --- | --- |
| P1 | Answer acceptance | Windows maintained a stale copy of text-integrity and relevance heuristics while Mac called Rust. Windows missed dangling straight/curly quotes and merged words, and counted newline-separated words differently. | Windows now delegates the five relevance/integrity/cleanup entry points to the same Rust functions Mac uses. Existing scoring remains unchanged. | New tests invoke the actual production partial class. Seven regression cases pass, including previously failing cases. |
| P2 | Meeting Setup hierarchy | Reference Documents preceded Smart Profile Fill and Target Job Details on Windows. Profile actions preceded the parsed identity fields. | Reordered those sections and identity/actions to match Mac's current reading order. | Mac `InterviewSetupView.swift`; Windows `SettingsWindow.xaml`. |
| P2 | Answer format | Windows used a dropdown; Mac exposed both choices in a 230-point pill segment. | Two equal radio segments, “Full answer” / “Key points,” using the existing persisted “Talking points” value, focus visuals, and hover/pressed/disabled/checked states. | Mac `AnswerPreferencesSettings.swift`; Windows `SettingsWindow.xaml` and `SettingsWindow.AnswerFormat.cs`. Native XAML compilation and keyboard behavior require verification. |
| P2 | Extra setup surface | Windows showed an additional “Optional job link” expander absent from the current Mac screen. | Removed the extra form; retained the persisted model property. Matched the job-description prompt. | Current setup source on both platforms. |
| P2 | Accessible names | Several editable setup fields and both transcript searches lacked explicit programmatic names. | Named resume, company, job description, extra instructions, and transcript search fields. | XAML metadata inspection; Narrator not exercised. This does not certify all fields on either platform. |
| P3 | Settings selection motion | Windows used a 130 ms cubic animation; Mac uses a mass 1 / stiffness 500 / damping 44 spring. | Windows Composition spring uses the corresponding period and damping ratio; reduced-motion and keyboard guards remain. | `SettingsMotion.selection` and `AnimationHelper.MoveSettingsSelection`. Perceptual match needs native playback. |

The offline-model recovery UI was already implemented. Two source-contract assertions still referenced its retired view-model names; those tests now inspect the current `OfflineModel` message/retry bindings and recovery card. This was a test correction, not a newly added recovery feature.

## Coverage matrix

“Covered” below means the stated source/portable evidence, not full product certification.

| Surface / behavior | Current evidence | Remaining acceptance |
| --- | --- | --- |
| Answer lifecycle, stream recovery, retries, focused answers, context and refinements | Existing Rust, Swift and portable C# cases; production relevance/cleanup functions consolidated in this change | Same-input live provider runs, interruption/reconnect, personal-detail prompts and billing outcomes on both native apps |
| Typed question / steering-note language | Multilingual examples pass; current Mac and Windows implementations inspected | **Implementation difference remains:** Mac uses `NLLanguageRecognizer` for sufficient text and Rust for short script evidence; Windows uses Rust throughout. The examples do not prove identical guesses on arbitrary text. |
| STT finalization, continuity, speaker/echo rules and captions | STT contract read; full deterministic gate passes, including finalization and caption fixtures | Provider replays, real microphone plus loopback, Bluetooth/device changes, mute/resume, echo in a physical room, long sessions |
| Local speech engines | Platform adapters and recovery paths present; portable recovery tests pass | WhisperKit on Mac and Whisper.net on Windows need a shared recording corpus and native latency/accuracy checks |
| Overlay dimensions, reading cards, lanes, banners, capture state and shortcuts | Existing presentation/layout/control/binding policy tests pass against current source | Rendered comparison at matching logical size, all expanded/collapsed states, keyboard focus, mixed DPI/multi-monitor, high contrast and reduced motion |
| Meeting setup and answer preferences | Current Mac AX tree and source inspected; confirmed hierarchy/control differences fixed | Native segment interaction, persistence/profile switching, long/localized text, clipping at minimum width |
| Auth, onboarding and error recovery | Existing onboarding, auth-layout, recovery and boundary tests pass | Fresh Windows install, browser OAuth callback, expired session, first model download, offline launch |
| History, notes, recap and reports | Existing portable meeting-workflow/notes/recap contracts pass | Native stop/reload/export, report grouping/durations and long-session persistence |
| Screen capture and phone companion | Source-boundary/control contracts pass | Actual Windows Graphics Capture, target switching, screen/solution interaction, companion connection and reconnect |
| Billing, sync, calendar and account data | Implementation inventory and existing local policy tests only | Live authenticated workflows and cross-device data consistency; no transactions or production mutations performed |
| Updates and packaging | Both native updater implementations exist (Sparkle / Velopack); generated C# binding copies have identical hashes | Current signed Windows artifact, Windows Rust DLL, clean-machine startup/update; separate ARM64 distribution verification |

## Verification results

Evidence directory: `out/parity-validation/2026-11-07/` (local, ignored build output). Full deterministic gate evidence: `out/stt-validation/20261107T080214Z/`.

| Check | Result |
| --- | --- |
| `bash scripts/verify-stt.sh` | Passed after changes |
| Rust | 815 unit tests, 2 integration tests, 10 context probes and 1 benchmark passed; separate optimized neural cold-start test passed |
| Swift | 1,785 XCTest cases executed, 62 skipped, zero failures; 6 Swift Testing tests passed |
| Windows portable policy / C# bindings | 611 passed, zero failures/skips, on macOS |
| Managed recovery suite | 14 passed |
| Native recovery / Windows single-source / companion boundary / panel error source contracts | 16 Node tests passed |
| `make bundle` | Passed for macOS |
| XAML XML / independent template namescopes | Parsed; no duplicate names within their scopes |
| CodeScene | Changed supported files reviewed; validator improved from 7.66 to 9.09, animation helper stable at 8.81, new behavioral/test/view helper files scored 10; safeguard passed |
| Graphify | AST update completed: 39,754 nodes / 95,384 edges. Existing parser warnings mean some Swift files are only partially extracted. |

Provider replay: **not run**. Native device acceptance: **not run**. The Swift skips are not passes. Existing source assertions and repeated/subset runs are not additional unique end-to-end coverage.

## Native Windows verification

The configured remote Windows host was unavailable. The user selected the local VMware Windows VM instead. The guest is Windows 11 ARM; its pre-existing `dotnet --list-sdks` returned no SDKs. An isolated official Microsoft SDK was prepared for compilation without installing a service or changing machine-wide configuration. The Windows Rust DLL is absent from this checkout, so a compile-only check cannot establish a runnable native app.

A fresh attempt extracted the official ARM64 .NET SDK and project source under `C:\Users\Rayan\mf-parity-qa`; NuGet restore succeeded for both `MeetingFlow.Core` and `MeetingFlow.WinUI`. A plain `-t:Compile` probe produced missing generated-XAML names because it bypassed XAML generation, so those errors are not treated as source defects. The XAML-aware direct MSBuild probe then failed with `WMC1007` (“Cannot resolve metadata for WinUI types”) even after restore. No successful full app build or launch resulted. The Windows Rust core DLL is absent from this checkout, which also prevents a runnable native app. The latest VM reading shows C: has 30,730,336,288 bytes free (about 28.6 GiB); E: has 0 bytes free. Thus disk space is no longer the immediate C: blocker, though E: remains full. No app screen was available for visual comparison, and no UI parity pass is claimed. Isolated SDK/source QA files remain in the VM; no machine-wide SDK installation or security-setting change was made. Full parity remains open until the WinUI build metadata issue and native Rust DLL are resolved, then the Windows app is launched and compared against the Mac reference.

## Completion criteria still open

1. Build the current Windows Rust DLL and complete the native app build; run the full Windows-native tests.
2. Compare real screens and interactions on both apps: onboarding, all eight settings tabs, idle/live/minimized overlay, transcript/search/pins, answer/refinements, screen insight, errors, history/report and companion. Check light/dark, keyboard and screen reader, reduced motion, narrow windows, DPI and monitors.
3. Resolve the language-detector difference with a representative shared corpus and an agreed deterministic policy, preserving Mac behavior for ambiguous text.
4. Run the STT/provider/device cases above, then clean-machine installation, deep links and signed update acceptance.

This audit does **not** certify the Windows release as identical to macOS. It provides verified local fixes and explicitly separates the remaining native, visual and live-service work.
