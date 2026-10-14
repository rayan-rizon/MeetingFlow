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

## Full Windows comparison and live feature pass — 14 October 2026

Compared the four reference contact sheets, individual capture/report/overlay
specimens and the current owning Swift implementations. All 46 reference PNGs
and the 55 normalized Mac source fingerprints matched the supplied inventory.
The current Mac executable routing is authoritative: Smart Saver uses local
Whisper for the microphone and Soniox for interviewer audio. The earlier Nova
description in the pack is superseded by that source behavior.

| Area | Result and evidence |
|---|---|
| Settings | All six destinations inspected natively. Reduced Interview Setup section spacing to 20, compact audio picker/details, optional Windows job URL collapsed, corrected Smart Saver explanation. Mac pause width is intentionally flexible and retained. |
| Onboarding | Actual permission, personalize, hotkey, demo and completion views inspected. Continue remained disabled until both role and experience were entered. Review mode did not save sample profile data. |
| Auth | Actual sign-in/sign-up layouts inspected in a review-only host. Fixed reset-sheet theme and disabled Send until a valid email; cancelled without submitting an account or email request. |
| Transcript/AI | Real system-loopback audio, real transcription and real AI service. Final 06:48 host-time session recognized one complete atomic-idempotency question, generated an answer in 3165ms, and stopped with one question/one AI assist. Speaker-only 0% candidate talk share is truthful for the unavailable microphone. |
| Follow-up/pause | Earlier 06:34 session paused while follow-up audio played without adding a turn; resume preserved context. Worker-crash/redelivery follow-up generated a grounded answer in 3588ms, including previously captured payment-code context. Initial TTS with a pause produced a provider turn split; this is not represented as one turn. |
| Alternatives/refine | Generate alternates showed loading, then distinct variants; cycling changed the displayed answer without adding questions. Shorter rewrote the selected variant and replaced the existing answer. Fixed pending refinement to retain the completed answer and show a small progress strip, following Mac's separate intent-generation state. |
| Footer | Exact Mac dark/light HSV category palette; compact fixed-height rounded badge. Mac footer alternatives generation/loading/cycling/error states implemented. Five Mac refinement intents stay in one horizontal scrolling row. |
| Capture | Selected only the disposable 720×460 `Meeting Flow Full Parity Test` window. Actual Windows.Graphics.Capture and real vision/solution calls recognized the non-atomic payment handler; captured context persisted in the report. Compact loading/header/error hierarchy and animated tab changes implemented. |
| Captured solution | Live provider output revealed a fenced `CODE:` label that prevented extraction and disabled Solution. Shared parser now accepts that format, CRLF and C++ fences without leaking code into explanation; two regression tests added. Solution layout now places separate time/space badges before framed code and labeled explanation, matching specimen 36. |
| History/report | One-question report persisted with captured-screen context and correct Technical category. Fixed duplicate General grouping. Fixed the actual programmatic history reader to expand older attached AI-response fields as display-only AI turns; persisted sessions are not migrated or rewritten. |
| Mobile | Actual QR/copy feedback and local browser companion checked; native status reached one connected device. Own browser tab closed and companion restored Off. |
| Subscription | Prior native annual/monthly price and one-row boost checks remain valid. Live catalogue request returns `permission denied for function is_admin`; fallback catalogue is not proof of successful backend catalogue or Checkout. No financial transaction submitted. |
| Cancellation | Suppressed streaming fallback warnings during normal Stop; final one-question stop displayed a report without the previous false cancellation banner. |

Automated verification: 288 Windows tests + 78 portable tests passed (366 unique);
the 143-test focused subset passed. All 408 shared-core tests passed after the
captured-solution parser change. Review-only UI flags do not replace provider tests.
Native evidence and provider/test logs remain local under `artifacts/full-parity-evidence`
and `artifacts/windows-full-parity-*`; account/QR captures are not committed.

Acceptance is **partial, not full parity or public-release certification**. Open:
working microphone/concurrent live lanes; multi-monitor/DPI/high contrast and OS
reduced-motion/transparency runtime; clean-machine install; payment/catalogue;
signed distribution; CodeScene authentication (existing API 401). Mac-only system
effects require Windows composition equivalents. Capture solution regeneration,
capture-preview thumbnail and exhaustive accessibility/clear-Undo state coverage
are not marked complete in this pass. No backend permission grants were applied.

Final Screen/Solution selector correction: replaced independent toggles with a
shared radio group, selected border/fill and brighter text, inactive dimmed text,
and no inherited 120-DIP minimum width. Native switching Screen → Screen → Solution
verified that one selection stays active and the correct content is displayed.
An existing policy assertion was updated from ToggleButton to the exclusive radio
group contract; the final full run passed 288 Windows / 78 portable / 143 focused
tests, with capture tests enabled. Final saved-history reader natively displayed
both the interviewer question and its refined AI response in separate bubbles.

Final package: `artifacts/windows/20261014-152501/MeetingFlow-win-x64.zip`.
SHA-256: `1826FE4952BAC2DFF2A13992077BBB85093142DB3190CA94872F84E64E562955`.
All 666 payload manifest entries matched, zero mismatches, ZIP checksum matched.
AST graph update completed; the existing 21 Swift parser warnings remain separate
from successful Windows compilation and are not claimed as resolved.

## Subscription visual follow-up — 14 October 2026

Compared originals 13–15 and `SubscriptionView.swift`, including the actual
`creditPackMiniCard` measurements rather than the pack's section labels alone.
Left-aligned plan headers, pinned plan actions to matching grid rows, replaced text
symbols with vector tier/feature/status icons, differentiated current/popular/value
badges, moved savings outside the exclusive monthly/annual selector, and reduced
page section spacing from 32 to 12. Free pricing now displays $0.00 without /mo.

Boost cards follow the Mac mini-card contract: 12-DIP padding, 13-DIP corners,
0.6-DIP border, 4.5% theme-aware primary fill, 10-DIP section spacing, a 30-DIP
circle with a 13-DIP filled orange bolt, 12-DIP primary credit text, 10-DIP secondary
label and 17-DIP price. The header has a bolt/clock icon; the green active-credit
badge appears only for a positive balance. Three cards fit the standard window in
one row; an explicit single-row layout retains the user's requested three-card
row when the window is narrower than Mac's adaptive minimum. Buy credits remains
full width.

Promo and account cards now follow the Mac reading order. Promo gets a leading tag
icon and immediate text-change availability; empty/busy input cannot submit twice.
Account controls have consistent vector icons, padding, borders and accessible
names. Existing plan, pack, portal, cancellation and sign-out commands are retained.

Native inspection verified monthly/annual totals and aligned plan actions. The
initial boost/promo inspection revealed black inner cards and delayed Apply
availability; those were corrected in the final build. This UI pass does not
certify Checkout or resolve the previously recorded backend catalogue permission
error. CodeScene/signing release gates remain open as recorded above.

Native final inspection confirmed the neutral translucent boost surfaces, aligned
three-card row, all buy buttons and the cleared empty promo field. Entering a
generic test code immediately enabled Apply, and clearing it immediately disabled
Apply; no validation or financial request was submitted. Monthly/annual switching
returned correct prices and left the active subscription hero unchanged.

Final build: `artifacts/windows/20261014-160710/MeetingFlow-win-x64.zip`;
SHA-256 `5C8B97884B0A751DD8949C6DEEB751C375DA7AC6360D3A8EB7557B1EE4344DD1`.
All 666 manifest entries matched with zero mismatches. 288 Windows and 78 portable
tests passed; the 143-test focused subset passed. The last single-row-only change
was verified in the packaged native app and followed by another passing 78-test
portable run. AST graph updated successfully. Final screenshots and UIA receipts
are local under `artifacts/full-parity-evidence/subscription-*-polished*`.


## Integrated parity follow-up — 15 October 2026

Comparison baseline: current macOS source through `c29c73d1`, with the original
46-image parity pack retained as visual evidence. The earlier 55-file hash receipt
applies only to its original snapshot, not to the subsequently updated Mac source.

Closed additional Windows gaps:

- Capture shows a 104 × 78 thumbnail of the explicitly selected window during
  reading and in Screen insight. It stays in memory and clears on dismissal or
  session reset. Solution regeneration reuses the analyzed problem, checks credits
  and cooldown, cancels safely, and replaces the same report capture entry.
- Screen/Solution selection remains exclusive. Regenerate appears only for a
  completed solution. Long time/space complexity descriptions wrap in bounded
  chips, and pending capture/solution phases use the compact loading height.
- Toolbar clear now resets the actual conversation pipeline after confirmation.
  Undo restores human context, report answers and question counts, with pending
  generation cancelled. Account changes invalidate Undo rather than exposing an
  earlier account's history. A regression test exercises clear/restore grounding.
- The overlay accepts the Mac 640-DIP minimum. Toolbar density follows the Mac
  900/840/680 thresholds; Pause has its own column instead of stretching across
  the spacer. Duplicate icon mappings were removed and preflight uses vector art.
- Language support uses the same effective engine as the audio pipeline. Unknown
  languages no longer silently become English in support checks. This resolves
  the failing regression found while integrating the latest `main` changes.

Verification: 346 Windows tests, 81 portable policy tests, and the 143-test focused
subset pass. The shared Rust library passes 416 tests. Native device inspection
confirmed annual totals, compact three-card boosts, profile placement below the
selector, clean settled bar edges, and uncut minimized icons. Real loopback audio
produced the payment question and AI answer. Pause suppressed a second audio clip;
Resume preserved context. A real selected-window capture produced screen insight,
a thumbnail and transactional Python code. Regeneration replaced the solution, and
an audible follow-up used both prior conversation and screen context. Its report
contained two questions, two AI assists, and one capture with the regenerated code.
Soniox misrecognized “redelivery” in that clip; the AI correctly interpreted it.

The credit-pack migration is deployed, and the same public catalogue read used by
the app returns HTTP 200 with all three active packs. No checkout, subscription
change, auth submission, or backend permission modification was performed.

Final integrated package: `artifacts/windows/20261015-002232/MeetingFlow-win-x64.zip`.
SHA-256: `4DABC200F45DD36FF5ACDC2F02A1CC29BD120A79EBE7A7E4598CE1BC8E445153`.
All 666 manifest payload hashes match, with zero mismatches; the ZIP checksum matches.
Local screenshots and UIA receipts remain under `artifacts/full-parity-evidence/`.

Release status remains qualified: this does not certify literal pixel identity
across OS renderers, unavailable live microphone capture, every DPI/sharing-app
combination, financial checkout, or signing. The candidate is unsigned. CodeScene's
pre-commit check could not run because its configured token is expired; installation
diagnostics confirmed API 401. No passing Code Health verdict is claimed.


Hosted PR review became available independently of the expired local CodeScene
credential. Its first run found a new Bumpy Road Ahead rule violation in
`OnScreenCapturePropertyChanged`. Capture phase painting and resizing were moved
into a short helper with guard clauses. The full 346/81/143 verification was
repeated successfully and the final package above was rebuilt after that refactor.
The hosted review is rerun on the corrected PR; its final result is recorded by
GitHub rather than inferred from the local token failure.

An additional integrated-package audio smoke test confirms that final provider
turns and AI answers still arrive after the latest main changes. An audio clip
started before the app reached its listening-ready state was incomplete. Replaying
it while listening produced two provider-final fragments around a spoken pause;
the AI used the prior fragment as context. As on Mac, the report counts interviewer
turns, so this fixture produces three entries including the early partial clip.
This is not a claim of perfect transcription or model-answer accuracy. Native
capture and regeneration were repeated; bounded complexity text wraps without
horizontal loss. Test audio was stopped and system capture restored to Off.


## Latest Settings navigation follow-up — 15 October 2026

Pulled and compared macOS baseline `fa7b0575` (the refreshed Settings source and
screenshots in this pack). The Windows follow-up corrects the following gaps:

- Sidebar icon/label centers, 20-point icon columns, 40-point rows, six-point
  separation, 244-point sidebar width, shared selection capsule and rounded
  keyboard focus. The icon meanings match Profile, Audio & Models and Mobile Sync.
- Native `WM_GETMINMAXINFO` tracking bounds enforce the Mac 760 × 500 minimum and
  1280 × 1000 maximum client area, accounting for window borders and current DPI.
  Preferred WinAppSDK bounds are also set; a XAML layout minimum alone is not used.
- The user explicitly requested an always-visible side menu instead of the compact
  picker. The user also requested faster motion: movement and entrances take
  160 ms, with at most 30 ms of section stagger; stale queued entrances are ignored.
  These two choices intentionally override the Mac compact-picker/spring treatment.
- Narrow-width helper text, History search/filter controls, session metrics and
  transcript legends wrap without losing labels. Credit boosts retain one row.
- Active Profile uses the Mac label sizes, spacing, pill actions and conditional
  delete visibility when more than one profile exists.
- Full Settings reuses a live window without another WinUI `Activate()` call,
  preserving its draft text, size and current destination. Explicit Manage Profiles
  navigation still selects Interview Setup. Closed windows are created afresh;
  obsolete close callbacks cannot restore the overlay over a newer Settings window.

Verification: 346 Windows tests (including the opt-in real window-capture test),
81 portable policy tests and the overlapping 143-test parity subset pass without
skips. Native inspection covered all six destinations, pointer and keyboard
selection, scrolling, minimum-width layouts, monthly/annual comparison and the
three credit boosts. Resizing below the minimum clamped the captured client plus
outline to 762 × 501 pixels at the current 100% display scale, with the side menu
still present. Quick Settings retained neutral rounded hover and red Sign Out;
no privacy switch, checkout, sign-out or destructive data action was activated.

Local screenshots and receipts are under `artifacts/settings-navigation-refresh/`.
Windows fonts/materials remain platform-specific. This scoped follow-up does not
re-certify every DPI, live microphone, sharing application or financial checkout.
Local CodeScene pre-commit review is unavailable because its token is expired;
installation diagnostics confirm API 401. Hosted PR review is required before merge.

Native lifecycle verification retained the same HWND through Full Settings and
Manage Profiles, preserved a harmless local resume draft and the custom 762-pixel
window width, and retained Audio & Models for generic Full Settings. Manage
Profiles selected Interview Setup. The test draft was restored to empty. Closing
Settings restored the control bar; reopening created a new usable window.

Final package: `artifacts/windows/20261015-022426/MeetingFlow-win-x64.zip`.
SHA-256: `F9C7C8992A7E7A1939E1A07CFD2EDFDA654DDDB422C5F0819DE871C06C956A0F`.
All 666 payload hashes and the archive checksum were verified; the package is unsigned.

The first hosted review found one argument-count violation in the mandatory native
callback. Its six-argument ABI is now isolated in a thin adapter; sizing logic
receives only the four message values it uses. The full 346/81/143 checks were
repeated successfully and the final package above rebuilt after that change.
The corrected hosted review is recorded on PR #2.
