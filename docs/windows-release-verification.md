# Windows release verification — 14 October 2026

Status: **release candidate; public release gates remain open**. macOS is the UI and behavior reference. This evidence concerns Windows x64, not ARM64 certification.

## Real application test

Tested the actual app with `--ui-review` (screen-visible review mode), without synthetic transcript/response preview flags. Played Windows-generated speech through the speakers into real WASAPI loopback.

| Feature | Result | Evidence / limitation |
| --- | --- | --- |
| System audio and transcription | Passed | Both design/process questions and the later duplicate-payment follow-up were transcribed accurately. |
| Cloud STT | Mixed | One request timed out and recovered through local Whisper. The later follow-up finalized without a fallback error. Provider latency needs monitoring before release. |
| AI response | Passed | Real authenticated provider response explained idempotency, retries, and process/thread tradeoffs; primary generation took 4,195 ms. |
| Spoken follow-up | Passed | A second provider answer retained the duplicate-event context and explained crash-before-acknowledgment redelivery; generation took 2,945 ms. |
| Report persistence | Passed | Real stopped meeting report: 2m47s, two questions, two AI responses, 93% transcription confidence. |
| Selected-window screen capture | Passed | The UI selected the disposable `Meeting Flow Capture Test` window. Real WGC capture, authenticated vision analysis, and generated Python transaction solution correctly read the sample code and atomicity question. No private application was captured. |
| Candidate microphone | Not verified | No default capture endpoint: Windows returned 0x80070490. |
| Silence-triggered suggestions | Not verified end to end | Requires candidate participation and the macOS 30-second silence gate. Automated predictor/gate tests pass; no working microphone was available. |

## Defects fixed during the final test

- A new billing period with no `usage_summaries` row incorrectly blocked all billable work. Admission now accepts the authenticated credit-status RPC's authoritative balance. Unknown balances and actual exhaustion still fail closed; free-admission refusals still apply.
- The DPAPI subscription cache now preserves authoritative credit status, with a 24-hour limit for billable admission matching macOS. Missing/expired data reports unavailable balance instead of incorrectly claiming usage is exhausted.
- Cloud transcription now renews an expiring session before constructing its authorization header.
- PNG-to-OLE tray conversion threw an asynchronous startup exception. The tray now loads the native multi-resolution ICO directly and disposes its owner on shutdown.
- Rechecked `OverlayView.swift`, `TranscriptPanelView.swift`, `ControlBarView.swift`, `CodePanelView.swift`, and `CaptureTargetPickerView.swift` before restructuring Windows. Transcript turns now display newest first during meetings, while search/pinned views remain chronological. Refinement controls wrap inside the answer pane; live guidance and up to two earlier answers live below the active answer. Earlier answers do not drive automatic window growth.
- Matched the macOS pane gutters and opposing speaker identity alignment. When Screen insight is visible, the upper conversation region is capped at 240 points.
- Screen insight and the conversation dock together without a gap; overflow cannot inflate the capture window. Closing resets automatic height and restores the compact conversation size. Live facts retain their macOS position below capture and above the silence coach/footer.
- The capture flyout's refresh callback existed but was never attached. Opening now refreshes targets, preserves selection by identity, uses a window list instead of nested dropdowns, and dismisses before capture. Capture/analysis/solution progress is visible.
- Screen insight now uses capsule tabs bound to the actual displayed content, fixing the Screen-highlight/Solution-content mismatch. Closing cancels work and clears the prompt's stale screen context.
- The self-contained distribution exposed an installed-runtime bootstrap conflict. Its entry point now skips the installed-runtime bootstrap and uses the generated registration-free initializer.
- Unpackaged publish also omitted the application PRI and compiled XBF resources. The publish target now copies the application resource index and compiled views/themes/controls, and the packaging script checks them before creating the archive.

## Automated and native verification

- Windows full suite: 265 passed, zero failures/skips, including the enabled real Windows.Graphics.Capture fixture and eight new admission cases.
- Portable policy/binding suite: 76 passed, zero failures/skips, including three added column/capture state contracts. The focused 133-case parity run is a subset, not an additional unique count.
- Rust shared core: 406 unit tests plus ten context probes passed; bindings regenerated using the pinned C# generator.
- `git diff --check` passed. Graph updated after the code changes.
- Native capture targets only the harness's own test window and releases/recreates capture resources.

## Distribution

The release route is the website's signed EXE/Velopack installer, hosted on
Cloudflare R2. See [the Windows website release procedure](release-windows.md).

For the auto-updating installer, pass `-Version x.y.z -SignThumbprint <thumbprint>`
to `publish-windows.ps1` and follow [automatic desktop updates](automatic-updates.md).
The ZIP-only candidate flow below remains available when `-Version` is omitted.

Run from Windows PowerShell 5.1 or PowerShell 7 with Visual Studio build/C++ tools and the Windows SDK installed:

```powershell
./windows/scripts/publish-windows.ps1
# Signed build: pass the thumbprint of a code-signing certificate (or set MEETINGFLOW_SIGN_THUMBPRINT).
./windows/scripts/publish-windows.ps1 -SignThumbprint <thumbprint>
```

With a thumbprint, the script signs the executable and first-party DLLs (SHA-256, RFC 3161 timestamp from `-TimestampUrl`, default DigiCert) before it hashes the payload, so the manifest records the signing status.

This runs verification, rebuilds the x64 shared core, publishes .NET and Windows App SDK runtimes, includes the app-local Visual C++ CRT, checks required speech/rendering/brand assets, and emits an archive, file SHA-256 manifest, and archive checksum in a unique `artifacts/windows/` directory. `-SkipVerification` is intended only after a successful verification of the same source. Native DLLs stay separate as required by the [Windows App SDK deployment guide](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/self-contained-deploy/deploy-self-contained-apps).

No credentials, subscription cache, transcripts, models, or private app logs are packaged. The speech model downloads on first local use. Extract the whole folder before launching; it is a portable distribution, not an MSIX installer.

Latest candidate: `artifacts/windows/20261014-020702/MeetingFlow-win-x64.zip`. The packaged executable successfully opened the real overlay. A visual-only fixture confirmed both lane alignments and wrapped controls; its measured frame was 920×526 at x=500, centered at x=960. All 666 manifest file hashes matched, including 18 compiled XAML resources. Real packaged capture/analysis, Screen/Solution switching, and Close were also exercised. The final archive generated an authenticated response to speaker playback and successfully captured/analyzed the disposable code window. Completed capture preserved both conversation panes at 920×860, horizontally centered at x=960. Close restored 920×605 with the same center. All 666 latest manifest hashes and the archive checksum matched. Final AI generation took 24.5 seconds, reinforcing the provider-latency gate. Stopping produced a 2m04s report with one question, 94% transcription confidence, and the captured screen analysis/solution. The app was restarted in normal mode after QA; disposable capture helpers were stopped. Earlier archives predate the final layout/packaging fixes and must not be distributed.

## Open public-release gates

1. Connect a real microphone; verify both lanes and silence-triggered suggestions against the real service.
2. ~~Credit-pack catalogue RLS failure~~ - resolved. Migration `20261014120000_credit_packs_public_read_without_is_admin` is live; the anonymous catalogue read returns the three active packs and a fresh app run logs no catalogue warning (checked 15 October 2026).
3. Sign with a trusted publisher identity. The 15 October 2026 candidate (`artifacts/windows/20261015-171145`) is signed with a self-signed development certificate (CN=Meeting Flow (self-signed development certificate), non-exportable key, in the building user's certificate store). The signatures are intact and timestamped, but Windows reports `UnknownError` (untrusted root) and SmartScreen will warn. For public distribution, re-run the script with an OV/EV code-signing certificate or an Azure Trusted Signing identity.
4. Test the archive on a clean supported Windows machine, including first-launch onboarding, model download, browser sign-in/deep link, hotkeys, microphone/loopback, capture, report reload, and mixed-DPI/multi-monitor behavior. This developer machine has installed runtimes and cannot prove clean-machine compatibility.
5. Observe cloud transcription latency over a representative meeting. Recovery succeeded, but a single successful fallback does not certify provider reliability.
6. CodeScene's maintainability review is unavailable: `code_health_review` returned an invalid/expired token, and installation verification confirmed token failure plus API 401. No Code Health approval is claimed. The [safeguarding skill](<C:/Users/rayan/Desktop/Project/Meeting Flow/.agents/skills/safeguarding-ai-generated-code/SKILL.md>) requires: “Use Code Health safeguards before declaring AI-touched code ready.” Reauthorization and a successful review remain necessary for that gate.

No public upload, installer registration, payment transaction, or production backend change was performed.

## Final test pass - 15 October 2026

- Verification script, Release and Debug: 434 Windows tests, 81 portable policy tests, 205 parity-subset tests, shared Rust core 416 tests - all passing, no skips with native capture enabled.
- Live run on this machine (system audio only; microphone not exercised): meeting start via preflight, filler turns ignored locally, questions routed to answer and streamed in 4.0-4.3 s, System Audio switched off and on mid-meeting with the speaker lane reconnecting, report with AI insights after Stop, deep links to every Settings tab.
- Release candidate built from this tree: 668 payload files, every hash matches the manifest, archive checksum matches, packaged app starts cleanly (no warnings in the log). Authenticode: not signed.
- Deliberately not covered: microphone lane and silence-triggered suggestions, speaker-capture recovery on a headphone switch, clean-machine install, signing.
