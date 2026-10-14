# Evidence, reproduction and limits

## Scope and capture method

The repository is `/Users/rayanrizon/Desktop/New Project/Meeting Flow`. The app is `.build/MeetingFlow.app`, built by `./script/build_and_run.sh --verify`. Production native captures were obtained through the authorized computer-use app API. PNGs are original tool outputs, saved locally without cropping, recoloring or recreating the UI. Screenshot dimensions and SHA-256 hashes are in `evidence/screenshots.json`.

Native screenshots 01–15 show the existing signed-in app/account/history. References 03–11 and 13–15 were recaptured on 15 October to show the current Settings navigation; the final 14 remains the subscription credit-boost/account surface. Sample captures render the actual component types in a standard review NSWindow. That window chrome/title is not the original non-activating panel or hidden-title auth/onboarding chrome.

## Temporary review launcher

A DEBUG-only early launch branch selected `--ui-parity-audit` before normal app startup. It returned before Sentry/service startup, audio capture and account restore. In-memory seed methods supplied transcript/answer/report/capture data without starting recognition, provider requests or purchases. The launcher used the real AuthGateView, OnboardingView, InterviewPreflightView, MeetingReportView, OverlayView, CodePanelView, CaptureTargetPickerView and WarningBannerView. It did not reimplement their visual layouts.

The source and original hook diff are archived in `review-tools/UIParityAudit.swift.txt` and `temporary-review-hooks.patch` for reproduction by a developer. They are review tools, not shipped functionality. To reproduce on a disposable development checkout: apply the patch, copy the `.txt` launcher into `Sources/MeetingFlow/UI/UIParityAudit.swift`, build the signed bundle, launch with `--ui-parity-audit`, select specimen, then restore/rebuild the normal sources. Do not publish a build with review hooks. The paid-feedback fixture sets an in-memory Pro subscription solely to render the actual paid section; it does not change the account server plan.

The sample launch initially revealed a reset race in the capture fixture: the new capture view model's initial listening-state publisher cleared seeded data. Preinitializing the service before specimen selection corrected it. Only visibly verified result screenshots were retained. This was a harness setup issue, not evidence of a live app bug.

## Capture bounds and clipped references

The app screenshot API captures the selected native window bounds, so popovers that extend outside that rectangle are not fully included. References 03 (quick settings), 45 (capture upgrade), and 46 (native preflight) are **partial popover captures**. Use the source contract/accessibility evidence and full sample preflight 25 for complete content; do not reproduce the screenshot clipping in Windows. Profile reference 43 was recaptured with the transcript expanded and now includes the complete profile popover. Sample 39 is a compact error-state host with a bottom-edge-clipped Retry action; use its error treatment and the source definition, not that host clipping, as the layout contract.

## What screenshots establish

They establish actual rendered appearance, visible controls, conditional layout for the captured input and states, and the manually exercised navigation/search/pin/clear/auth-tab interactions. Source readings establish declared timing, geometry, guards and actions. Focused unit tests establish their covered geometry/model policies. None of those alone establishes end-to-end correctness of audio, backend/network, payments, OS permissions or sharing exclusion.

## Remaining coverage limitations

- Real continuous recording, live provider streaming timing, reconnect/fallback and Windows device behavior were not tested.
- Windows XAML/C# for Settings navigation and the control-bar Settings action rows was updated and source-reviewed; Windows runtime was not launched and no Windows screenshots were taken for this refresh.
- Mobile companion enabled/QR/connected/error and every paid subscription lifecycle state were not captured; source state contracts and acceptance tests are supplied.
- No checkout, purchase, billing cancellation, account creation, reset email, sign-out, OS permission grant, cache wipe or permanent session deletion was performed.
- No video/trace measured frame rate, hover latency or duration. Exact timing values come from source. Screenshots cannot prove motion performance.
- Full display-wide light-theme, high-contrast, reduced-motion and older-macOS material variants were not all captured. Light auth/report specimens are included; Windows must run the complete accessibility matrix.
- OS file/permission/update panels and browser handoff screens remain platform-native dependencies, specified as handoff tests rather than cloned screens.
- The review overlay specimens seed completed turns/answer phase, not a true live active audio pipeline. Normal control bar/status for a live meeting is source specified.
- Some retained sample/native captures are from 14 October; the refreshed settings references are from 15 October 2026 in Asia/Dhaka. Snapshot timestamps show the host's formatted times; time-zone display parity should be validated as an independent setting/environment concern.

## Source discrepancies to avoid copying blindly

The onboarding Hotkey step says Not visible in any screen recording. Current Settings qualifies protection to supported macOS window-sharing captures. Use the qualified Windows capability claim and real capture-app evidence. Several old code comments mention retired model/cost definitions or older UI structure. Prefer current executable declarations, dynamic service data and screenshots. The top-of-file schematic in OverlayView is not the current two-column layout. Windows comments saying parity are also not proof of current parity.

Some report category ties are emitted in differing order across specimen builds. That affects visual row order, not category totals. Define tie ordering explicitly if a deterministic Windows screenshot baseline is needed. Saved sample history includes two similar AI turns in one session; the capture records existing data rather than certifying transcript deduplication.

## Preservation

The parity source refresh and evidence are committed with this folder, and the sibling ZIP is the portable handoff copy; its entry count and CRC validation are recorded in `evidence/verification-results.json`. The Windows runtime still needs a Windows host for visual/device confirmation. Temporary review launcher hooks remain archived as text/patch only. Graph updates are expected generated artifacts if graphify reports changes.

## Final checks

The current native build-and-verify command succeeded, and all 75 selected tests passed with zero failures on the refresh date. All 46 PNG files decoded successfully; regenerated contact sheets were reviewed for each named state, with the capture-bound exceptions above. The 55 production UI source files and 498 control/motion declarations have a refreshed reference inventory. Graphify completed an AST-only update; it reported parser warnings for some Swift/FFI files, while the native Swift compiler succeeded. Windows XAML parsed as XML, but .NET/WinUI compilation and Windows runtime rendering could not be run on this Mac host because the .NET SDK is unavailable.
