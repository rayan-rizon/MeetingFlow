# Windows follow-up verification

14 October 2026 (Asia/Dhaka). **Windows candidate verified; platform/release gates remain open.**

## Reference integrity and baseline

- [x] Read all five specification/evidence documents and the screenshot/control inventories.
- [x] Reviewed all 46 macOS states on the four contact sheets; inspected original images for Settings, subscription, auth, onboarding, report, transcript and capture detail.
- [x] All 46 screenshot hashes match the reference manifest.
- [x] All 55 production Mac UI source hashes match after CRLF normalization. The Mac reference source has not changed.
- [x] Integrated the previously verified Windows fixes from main into release-audit-hardening, retaining that branch's consent/download hardening and reference pack.
- [x] Baseline checked in the real Windows executable. Compared logical Mac points against Windows DIPs; ignored the Mac specimen host's SAMPLE/title chrome.

## Fixes implemented

| Area | Change | Verification |
|---|---|---|
| Settings | Opaque quiet shell, full-height 220-DIP sidebar, neutral selection, 980×740 native frame, independent section surfaces | Running app observed; all labels fit |
| Interview Setup | Plain active-profile header, compact right-aligned resume actions, empty/busy Parse eligibility | Empty input disabled in running app |
| Models | Re-select canonical answer model after x:Bind replaces options; capsule picker corners; model-specific adaptive switch availability | Blank selection reproduced before fix; GPT-6 Luna visible after refresh |
| Subscription | Interval beside heading, independent plan cards, neutral strokes, current-plan action, preserved upgrade/downgrade commands and live annual pricing | Monthly/annual live prices observed; current plan disabled; three boosts in one row; rounded promo field observed |
| History | 210-DIP archive rail, profile identity first, flatter metrics, blue tab underline, shared embedded report reader | Final 210-DIP rail observed; final saved session transcript opened; report reader inspected |
| Reports | Evidence hero, 92-DIP measured word-share ring, conditional facts/pace, orange category bars, literal questions/status/time, >6-question collapse, actual paid feedback, capture evidence | Real view fixture at 920×640; Copy success; Show all seven / Show less; real saved report |
| Report exports | Clipboard and PDF share evidence semantics and omit provider telemetry | Native export passed for the fixture and final real meeting. Final one-page PDF rendered/inspected: questions, categories, captured code, readable spacing; no confidence/tokens/performance |
| Controls/motion | Gear 1.05/120ms without spin; bar press .95; neutral paint-only hover; shared surface curve; reduced-motion guards/cancel restoration | Source + automated curve test; rounded Pause hover and settings navigation observed; frame timing remains unmeasured |
| Answer | Current-answer card, Glance toolbar command, disabled empty actions, three narrated thinking phases and skeleton handoff | Live streaming/answer states observed; verbatim deltas render idempotent/idempotency correctly |
| Capture | Structured kind/headline/facts/Ask/Watch, fixed accent, explanation, compact error/retry, refresh targets; analysis remains visible if code solving fails | Native WGC test passed; final selected-window vision/solution passed after Pause/Resume; Refresh detected fixture |

## Automated results

Final package verification: 275 Windows tests + 78 portable policy/binding tests passed, zero failures/skips. Native WGC fixture enabled. The 143 focused cases are a subset. Evidence tests cover measured word share, question attribution, missing candidate speech, telemetry-free clipboard/PDF and the shared curve. Updated responsive metric cases include one/three/five-column widths.

Candidate: `artifacts/windows/20261014-051929/MeetingFlow-win-x64.zip`. All 666 manifest entries match their payload hashes. Archive SHA-256: `150FB4EFF6FD6B78B44CB7F05F8BFAB8CF9C2C04EBE821F27ED90F412E90CD3D`. Authenticode: **NotSigned**. No public release approval is implied.

## Remaining acceptance work

- [x] Final package: live transcription/answers/follow-up, Pause/Resume, selected-window capture, saved report, native PDF export, empty action eligibility and temporary audio restoration.
- [x] Settings: Interview Setup fields/actions, subscription monthly/annual prices, one-row boosts, saved history/transcript/report and compact navigation observed.
- [ ] Onboarding was exercised on an earlier package through the final step with ephemeral review state; final size is source/build checked. Clean-machine completion and normal authenticated onboarding remain open.
- [ ] Light theme, high contrast/reduced transparency, mixed DPI/monitor placement and clean-machine onboarding are separate platform acceptance checks.
- [ ] Microphone and silence-triggered follow-ups need a working default capture endpoint; none was available during the earlier live pass.
- [x] Live Pause retained the meeting/timer/answers. Speaker playback while paused produced no new transcript/answer. Resume reopened listening and a follow-up retained payment context. Final build also retains manual capture availability across both transitions.
- [ ] Word-by-word animation and the Mac's rich report counter/ring draw timing are not frame-timing certified by screenshots.
- [ ] OAuth/reset submission, payments, destructive history/reset and sharing exclusion remain unexecuted. No such operation is needed for a visual pass.
- [ ] Credit-pack catalogue still returns 401/42501 (`is_admin` permission); fallback cards are visible. No remote permission or billing changes performed.
- [ ] CodeScene review returned an expired token; no maintainability approval claimed. The safeguarding skill requires “Use Code Health safeguards before declaring AI-touched code ready.”

Pass marks distinguish actual runtime observations from fixtures and source-only evidence. This report does not mark the entire reference acceptance matrix complete.

## Additional screenshot corrections

- Footer metadata inset 14/18 DIPs horizontally and 10 DIPs above the rounded bottom corner, with a 24-DIP minimum row.
- Preflight uses 384-DIP width, 16-DIP padding, compact rounded status rows and Refresh; device checks remain truthful.
- Ready waveform/microphone icon uses a shared vector grid inside the matching circular backing.
- Credit boosts fit three columns at standard settings width; balance has its own column.
- Text fields use 8-DIP corners, neutral stroke/background and orange focus stroke.
- Settings transitions fade over 200ms and respect reduced motion.
- Stream fragments are appended verbatim, fixing split words such as idempotent and redeliver.

## Runtime receipts

- `044708`: actual system-audio question transcribed accurately; complete answer at 4374ms. Paused follow-up playback left one question/answer. Resumed playback produced the second answer at 4191ms, preserving the payment context.
- `050054`: Pause/Resume and capture eligibility observed. Refresh found the disposable `Meeting Flow Parity Capture Test` window (720×460). WGC/vision correctly interpreted its duplicate-event Python function and the atomicity prompt; generated code/explanation/complexity displayed. No unrelated window was captured.
- `050054`: actual speaker question transcribed accurately after Resume and capture; answer at 4130ms referred to the captured event handler and durable idempotency.
- Subscription runtime: Starter $8.33/mo ($99.99/yr), Pro $12.49/mo ($149.99/yr), Premium $16.66/mo ($199.99/yr). Existing monthly subscription remained $19.99/mo. No checkout/portal/promo submission occurred.
- Owned desktop helper and temporary scripts/audio/old packages removed. Speaker audio restored to Off. Final package and PDF proof retained locally; generic QA meeting remains available in history.

- `050054`: follow-up question transcribed accurately; contextual answer completed at 4108ms with intact words `redeliver` and `idempotent`. It retained both payment and captured-code context.

- `050054`: Stop saved a report with the real two questions, Situational/Technical labels, two AI assists, captured code and measured 0% candidate / 100% speaker word share. Native PDF export passed; rendered final PDF is readable, unclipped, and contains both questions/categories and screen evidence without provider telemetry.

- `050054`: profile popover is 300×193 at x1107/y75, below the 920×44 bar at x500/y20 (11px gap). Native report retained center incorrectly on minimize (x500 instead of x912); report-state centering exclusion removed and verified in the final rebuild.

- `051929`: actual production report view with sample state reproduced the placement regression. Full bar 920×44 at x500/y20, minimized 96×36 at x912/y20, restored 920×44 at x500/y20: all retain center x960. Minimized logo and chevron fit. This is layout evidence, not provider evidence.
- Full 353-test verification passed after the centering correction. The final packaging rebuild only removed the now-unused report flag/callback; build passed without that warning. Final manifest 666/666 and ZIP checksum verified.

- Final process restarted from `051929` with no review, report-preview or onboarding flags; temporary system audio remained Off. Normal startup observation recorded separately from the sample report layout pass.

Normal-mode limitation: the overlay deliberately becomes a non-activating tool window (`SetToolWindow`, skipped only for UI review), so the desktop QA launcher does not list it as targetable. The normal process remained running with no review flags and logged successful surface setup; normal-mode screen-sharing exclusion is still an open acceptance check. UI review exercised the production views and real providers, not a mocked audio/AI pipeline.


## Follow-up screenshot corrections — 14 October 2026

Compared CategoryBadge.swift, InteractionBubblesView.swift, OverlayView.footerBar,
SubscriptionView billing/price transitions, and MeetingReportView.questionRow with
original reference screenshots 25, 27, 32 and 38.

- Category badges now have a fixed 18-DIP height, 8-DIP corners, centered contents,
  and Mac category colors. Native preview verified clearance from the bottom edge.
- Removed the Windows-only latency/token/model and answered-count footer text.
  Mac's footer also has conditional alternative generation/cycling; that complete
  alternative workflow is not marked as parity-complete in this pass.
- Mac retains all five refinement intents. Windows now uses one compact horizontal
  scrolling row, with credit eligibility, rather than wrapping into two rows.
  Native scrolling verified the final Clarify action is reachable.
- Plan cards retain identity during billing switches and unchanged subscription
  refreshes. Prices crossfade/rise over 280ms, with a separate small /mo suffix;
  billing selection slides between segments. Reduced-motion uses immediate updates.
  Native rapid Monthly/Annual switching returned to correct final values without
  crashes. Annual values: $8.33/$99.99, $12.49/$149.99, $16.66/$199.99.
  This is a Windows composition translation, not SwiftUI's identical digit morph.
- Settings navigation animates after bindings update; dark scrollbar resources are
  overridden locally, including WinUI's actual PanningThumbBackground resource.
  Native settings and answer scrollbars verified dark; credit boosts remain one row.
- Preflight keeps neutral domain icons and colored state icons, compact status rows,
  and Refresh/Start actions. Escape/outside click cancel. Explicit bar exclusion keeps
  it below the bar, including when the overlay is expanded.
- Capture picker reduced to 360-DIP width, 14-DIP padding, compact rows, a bounded
  176-DIP list, explanatory subtitle and icon-only Refresh. In a real system-audio
  session it opened below the bar with three targets and disabled capture until
  selection. No unrelated window was captured in this follow-up check.
- Report questions now use connected status nodes, category chips, monospace time,
  and separate answer status. Native report fixture verified all seven rows after
  Show all, including the final blue AI-assist row, without clipping.

Verification: 276 Windows tests and 78 portable tests passed (354 unique); the
143-test focused subset also passed. The new billing test verifies annual/monthly
round trips, notifications, unchanged current-plan state and free-plan behavior.
Release x64 build passed. Final payload: `artifacts/windows/20261014-054452/MeetingFlow-win-x64.zip`;
666 manifest files matched, zero mismatches, ZIP checksum matched:
`D7DE08A325CEE937D626FFF55FA30D2006A1BD7F12B9A99D0A4DDC72D9F8D80E`.
Graph updated with AST extraction. Existing CodeScene token/API 401 and unsigned
package gates remain open; no maintainability gate success is claimed.

Live start with system audio Off reproduced the known unavailable default microphone
(0x80070490). With system audio enabled, session started and the capture picker was
verified, then the session was stopped and system audio restored Off. This pass did
not repeat speech/provider generation; earlier actual audio/AI/capture receipts above
remain distinct from these fixture/layout checks. Multi-display, reduced-motion OS
runtime, clean-machine install and microphone-lane acceptance remain open.
