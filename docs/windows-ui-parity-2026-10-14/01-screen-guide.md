# Screen and UX specification

The source references below are relative to the repository root. Use the line-level [control/motion index](evidence/controls-and-motion.md) for exact declarations. All dimensions are logical points; Windows should use equivalent DIPs and account for rasterization scale.

## 1. App shell and navigation

The primary surface is a single borderless floating panel containing ControlBarView above OverlayView. It is not a conventional document window. The native panel is non-activating, remains visible on deactivation, participates in full-screen spaces, and has its own drag lane so AppKit does not swallow button clicks. Settings is a separate normal, opaque, resizable window; opening it temporarily hides/disables the overlay so the floating panel cannot sit over its controls. Closing settings restores the overlay.

`Core/App/AppDelegate.swift`, `UI/Main/UnifiedWindowController.swift`, `UI/Main/UnifiedView.swift` own the lifecycle and geometry. Preserve these behavioral boundaries on Windows: overlay stays on top when appropriate, settings receives keyboard/pointer focus, search can activate the overlay, and returning from settings restores the prior overlay state.

| Surface | Mac geometry / contract |
|---|---|
| Expanded control bar | 920 default width, 44 height; stable gap between leading actions and trailing profile/settings |
| Idle minimized pill | 96 × 36 |
| Live minimized pill | 196 × 36; logo, recording/answer dot, elapsed timer, Stop, Expand remain reachable |
| Idle transcript | 240 target height, clamped to safe expanded minimum as needed |
| Transcript only | 360 baseline, grows toward 520 ceiling before further constraints |
| Default with answer | 580 baseline |
| Expanded screen insight | up to 860 target, limited to available display |
| Expanded width | 900–1200, constrained to usable screen width |
| Expanded height | minimum 260; maximum min(1000, 90% usable screen height, available height) |
| Screen margins | 20 |
| Report | expands downward, retains top edge, normally 640 high; does not shrink an already tall surface |
| Settings | 980 × 740 initial window; minimum 860 × 560; detail view ideal 740, maximum 1000 height |
| Settings sidebar | min 232, ideal 244, max 280; full-height left column, 12 padding, six 40-point rows with 6-point spacing |
| Auth | 460 × 620, resizable/scrollable; form max-width 380 |
| Onboarding | fixed content 500 × 600; bottom navigation 60 |

Expanded panel resizing remembers the user baseline. New content may grow downward without changing the toolbar's top edge. Revisions that shorten a partial sentence should not oscillate the window height. Transcript and answer columns scroll independently. Do not animate text layout widths during height animation or reset all child views during a native resize.

## 2. Control bar, compact mode and menus

References: 01–03, native profile/compact captures; `UI/Main/ControlBarView.swift` and `StatusBarController.swift`.

Leading cluster: orange logo/drag lane, Start Meeting, New Session, Show/Hide Transcript. Trailing cluster: profile capsule, circular Settings, circular Minimize. The Start button becomes Starting… with progress/disabled repeat input, then red Stop Meeting. A live session adds elapsed time and Pause/Resume. New Session clears current context via the app's session route. Show/Hide retains transcript state and has the configured global shortcut.

Compact mode collapses the actual native window, not just its painted content. It retains an explicit Expand action, supports double-click expansion, and shows recording or unseen-answer feedback. An answer arriving while minimized must not lose the user's minimized choice; the orange unseen-answer indicator is the recovery affordance. The global show/hide shortcut also expands a minimized panel.

Profile switcher: selected profile gets an indicator; rows include profile identity/context; query appears above six profiles, list capped at 240 height; empty query result has explanation. Manage Profiles opens Settings. Profile creation/deletion belongs to Interview Setup, subject to entitlement limits.

Quick settings popover contains system audio, stealth, Full Settings, Quit and account/sign-in or sign-out. It is anchored to the gear. Opening it must not start a meeting. The tray/menu-bar equivalent contains usage, Start/Stop, Show/Hide Transcript, Active Profile, Settings, optional updater and account/quit actions. Use Windows tray conventions and Windows modifier labels.

## 3. Overlay status and actions

References: 02, 29–34; `UI/Main/OverlayView.swift`, `UnifiedView.swift`, `WarningBannerView.swift`.

Status row: orb + state text at left; six round actions at right: Focus, Glance, Search, Clear, Copy, Screen Capture. Orb/state derive from generation, listening, connectivity; it must not say Ready when the actual operation is failing. Search/Clear/Copy visibly dim when no usable content exists. Locked capture remains discoverable with a lock/upgrade affordance and a plan explanation.

Focus raises both transcript and answer font sizes by 8. Glance displays compact answer bullets when available; a detected muted microphone expands the answer rather than removing information. Teleprompter auto-scroll is an opt-in reading mode. Speaking metronome/confidence guidance are supplementary cues, not replacements for the current answer.

Main layout: human transcript left, AI answer right, with a subtle divider when both exist. A transcript-only state does not reserve an empty answer column. The current answer stays at the top of the response reader; refine controls and live answer coverage follow, with earlier answer cards below. The answer question is already in the transcript, so the answer card avoids duplicating it. The report replaces the main content after a meeting ends; stale response footer chrome should not remain beneath it.

Errors/warnings sit below the stable control bar and grow the native panel to fit. Precedence is STT error, permission-required, STT warning, response error. Permission action explains how to recover. Response errors offer Retry only when possible; an old answer remains historical rather than pretending to be the failed current answer. Dismissal removes the banner without damaging the transcript.

Clear is reversible: snapshot transcript/responses, clear immediately, show Session cleared + Undo for five seconds. It is not a delete-history confirmation. Copy selects streamed text first, then current/latest completed answer; success checkmark lasts 1.5 seconds. Never allow an enabled Copy action to silently copy nothing.

## 4. Live transcript

References: 29–33; `UI/Components/TranscriptPanelView.swift`, `LiveTranscriptPresence.swift`, `TranscriptDraftStabilizer.swift`, `TranscriptSearchBar.swift`.

Live transcript contains human turns; AI responses are in the right pane. Speaker/interviewer is blue and left aligned; candidate/You is green and right aligned. Microphone-only/unattributed input uses an honest label rather than inventing the speaker. Each turn has role, time, text, optional category and pin action. Text is selectable. Bubbles have adaptive backings and a thin lane accent; role is never communicated solely through color.

Live partial rows and committed rows share a speech-time timeline. Keep a live row mounted through provider chunk gaps. Commit removes its live predecessor in the same render, avoiding duplicated sentences, phantom gaps and double animation. Revised tails reveal only changed/new words; stable text must not flash again. The normal newest-content view follows speech. Search and pinned-only views disable auto-follow and omit unstable partial rows, letting the user read a stationary result.

Search: toolbar action reveals a field and Done; case-insensitive substring filter; clear query keeps the search mode; Done leaves it. Pin is visible through its hit target and tooltip; pin count/filter appears only when applicable. Filtering changes content, not the answer state. Empty search and pinned lists need an understandable empty state.

Verify two simultaneously active audio lanes, late candidate commits, candidate suppression during attribution, CJK/RTL text, long no-space words, multiline text, rapid revisions and missing timestamps. These are runtime acceptance scenarios; the specimen screenshots do not validate speech recognition.

## 5. AI response and assistance

References: 29, 30, 32; `StreamingResponseView.swift`, `FormattedResponseText.swift`, `InteractionBubblesView.swift`, `LiveInterviewGuidanceView.swift`, `ConfidenceCoachView.swift`.

Thinking state has narrated phases Reading the question… → Drafting your answer… → Picking the key points…, a subtle shimmer, three skeleton lines and no copyable answer. It stops on the final phrase instead of looping. Streaming text appears immediately per provider chunk; a visible caret indicates incomplete output. Completing an answer retains the same slot without fading the whole answer out/in. Markdown and bullet structure remain readable; do not show raw markers where the renderer handles them.

Refine answer pills appear only for a completed answer, sufficient billing access and no current intent generation. Their availability/cooldown states are separate from hover. Actions invoke the existing InteractionIntent set and replace the current answer through the response flow; do not create an unrelated second panel. Source comments mentioning older model names/costs are not authoritative billing values.

Guidance beneath the answer can include recovery, Clarify First/State Assumption, Answer Coach, response coverage and up to four checklist items. Covered items have a check, muted text/strike-through; uncovered items remain legible. These are evidence-based hints, not a fabricated confidence score. Keep the main answer above them.

Earlier answers are compact, expandable reading cards. They should not force initial window height as if every historical answer were current. Copy, alternative-answer generation/loading/error and reasoning hints require their own reachable states and keyboard/accessibility names.

## 6. Screen capture and Screen insight

References: 35–40; `CaptureTargetPickerView.swift`, `CodePanelView.swift`, `ScreenCaptureViewModel.swift`, `Services/AI/ScreenInsight.swift`.

Camera is available on Starter and above and useful only during a meeting. A locked camera explains the plan requirement. Eligible capture opens an explicit window chooser: name + app/dimensions, one selected radio glyph, Refresh, Cancel and Capture window. Inspecting/selecting a target does not upload it. Empty list shows No windows available; Capture is disabled. A disappearing target should be recoverable. There is no silent full-screen fallback.

Screen insight docks below the transcript/answer region. Its top handle resizes upward while keeping the lower edge docked; default content height 340, clamp 200–700, remember user height. Hover increases handle visibility; resize cursor and accessible Increment/Decrement adjustability must work. Overflow has a visible hint and scroll surface.

State progression: capturing → reading/analyzing → result; errors show Analysis Failed + Retry Capture; nothing captured gets its own empty state. Compact loading/error states avoid claiming a large blank panel. Captured thumbnail is supporting proof, not the dominant result.

All screen kinds share headline, factual points, Ask and Watch when present. Kind accent: code indigo, slide blue, data teal, document azure, design pink, dashboard mint, diagnostic orange, other slate. A thin top accent remains visible while scrolling. Kind is explicit text + icon, not color alone.

Code screen adds problem, extracted code, language and constraints. Solution tab only exists when the code actually warrants a solution. On solution arrival it becomes selected automatically; contents include approach, time/space complexity, syntax-highlighted code with Copy and explanation. Regenerate has an operation state. Do not expose an empty Solution tab for a non-code dashboard. Fixture 37 deliberately exercises code sections but reuses synthetic dashboard wording; its copy is test content, not a product text recommendation.

## 7. Reports

References: 12, 26–28, paid specimen; `UI/Report/MeetingReportView.swift`, `Core/Models/MeetingReport.swift`.

The report is evidence-first: session wrap-up hero, talk-share ring, measured stat tiles, delivery/pace, category mix, paid personalized feedback when applicable, literal questions, and captured-screen evidence. No provider cost/token/latency telemetry belongs in the user-facing report. No invented score should be added to fill an empty card.

Header has orange document badge, Session report, date/profile, Copy, Export PDF and Dismiss. Embedded history presentation uses Report details + Copy/Export and omits redundant overlay header/dismiss/background. Both presentations scroll their body while actions stay reachable.

Hero describes recorded questions/answers, duration and measured words. Ring uses orange #F25000 for You, blue #5B8DEF for Speaker; diameter 92, line width 10, arc gap .012 circumference, start at 12 o'clock. Center percentage is ordinary high-contrast ink, not orange text. Legend repeats names and percentages. No speech must not imply measured balance where none exists.

Stat tiles are conditional: duration, questions, recorded answers, WPM, words/answer only when supported. Delivery appears if pace assessment exists; natural range 110–170 WPM, textual advice, shortest–longest answer range when supported. Question mix appears only for multiple categories. Tied-category ordering is not deterministic in the captured sample; compare category values rather than insisting on tied-row order.

Questions preserve exact text, category, relative time and status: You answered with word count, AI assist with word count, or No answer captured. Five-row preview collapses only above six questions, so six should all show; Show all/Show less must preserve content and scroll usability. Personalized feedback is gated on paid plan and actual generated text/loading/error; do not display sample insights to a real user. Loading and failure differ from empty/no feedback. Screen evidence includes the screen's facts and solution, not merely a capture count.

Report Copy gives temporary success feedback; export gives success or failure icon/state and produces a PDF through the report service. Export/file correctness was not exercised in this audit. Match actual metric definitions and omit unmeasured fields instead of showing fake zero quality scores.

## 8. Settings shared structure

References 04–15; `UI/Settings/SettingsView.swift`, `ModernSettingsSection.swift`, `PillControls.swift`.

Six sidebar rows in order: Interview Setup, Audio & Models, Overlay & Assistance, Mobile Sync, History & Data, Subscription. The internal identifier for Overlay & Assistance is Appearance; deep links use the identifier, not the displayed name. Rows use 14 medium text, a 20-point icon column, 10-point icon/text gap, 14-point horizontal inset and 40-point minimum height. The selected row is a shared capsule surface: macOS 26+ regular glass, ultra-thin material on earlier macOS, and an opaque adaptive surface when Reduce Transparency is enabled. A subtle top highlight and hairline border preserve shape without tinting the selected label.

Unselected hover uses primary-color fill at 4.5% and stroke at 7% with a 0.5-point line, easing in/out over 160 ms; selected remains a glass pill. Pointer press compresses to 0.992 over 140 ms. Selection moves with a critically damped spring (mass 1, stiffness 500, damping 44). Keyboard/VoiceOver selection does not add pointer press motion. Keep the row's full capsule as the hit target and update selected accessibility value/trait with content.

Detail pane uses vertical scroll, 32 outer padding, 24 page-group spacing; settings subpages generally use 32 section spacing. A tab switch atomically replaces the detail content and resets scroll to top; the outgoing form never animates over the new page. On pointer selection, visible page sections enter from 6 points below at 65% opacity to full opacity over 200 ms with cubic-bezier(.23,1,.32,1); a 25 ms stagger is capped at three beats (75 ms). Keyboard navigation and Reduce Motion skip this entrance. Header is title + subtitle except History and Subscription, which render their own richer header. Preserve the sidebar's hit-test geometry below native title chrome.

Section label is prominent, beside a neutral glyph; card content has 16 inset. macOS 26+ card radius 12 and system interactive glass; older fallback uses opaque control background, radius 8 and .5 separator stroke. Subscription cards are independent glass containers so adjacent cards do not merge. Windows should preserve separation/legibility with its supported material, especially under high contrast or reduced transparency.

### Interview Setup

Top: Active Profile selector, add and (when applicable) delete. Plan limit visibly disables Add. Smart Profile Fill has multiline resume/LinkedIn input, Upload Resume and orange Parse & Autofill; parse disabled for empty/busy input. File selection, upload validation, parsing progress/failure and populated fields need verification. Source includes personal/profile fields as well as job/company/role context; existing blank/default account controls shown in references should not define every possible populated-profile layout.

Target Job Details: Company Name, job description, Meeting Type. AI Response Persona: response tone, response length with adaptive explanation, Use Bullet Points, Simple Language, Extra Context/Instructions. Language: Output Language and Meeting Audio Language independently. Long descriptions wrap vertically. Profile changes save through ProfileManager rather than a fake Save button.

### Audio & Models

Audio Sources: microphone and system-audio icon/name/description/status; system audio toggle. Status depends on authorization/runtime, not hardcoded Active. Permission denial has explanation and recovery path. Routing menu has Smart Saver, Cloud Quality, Local Privacy. Engine list and available local model/options depend on routing. Display privacy, accuracy, speed and cost information appropriate to the chosen engine and lane. AI Intelligence has answer model menu and provider-routing explanation; current Adaptive Routing is disabled/automatic. Preserve locked models in lists with disabled selection where applicable. Backend/provider list may change independently of screenshot copy.

### Overlay & Assistance

Shortcuts: Show/Hide Overlay picker + conflict note; movement keycaps and drag instruction. During a Meeting: Glance Mode and Answer Ready Sound (only when overlay hidden). Transcript Panel: opacity slider .5–1 step .05, default .95; font size 10–24 step 1, default 13. Value chips are neutral monospaced, not status colors. Opacity changes material/tint, never whole-window text opacity. Interaction & Discretion: Stealth with honest protection status, Click-Through with recovery hotkey, Teleprompter, Speaking Metronome. Switches in this page use small size consistently.

### Mobile Sync

Off: Enable Phone Companion + local-network explanation, Security & Privacy, Quick Start Guide. On: starting-server progress, QR 170×170 on white card, trust-network warning, Copy Link/Open in Browser, waiting/connected badge + local address. Copy success lasts two seconds. Turning off closes connections and invalidates pairing. This audit captured Off only; QR/connectivity needs runtime testing. Windows should preserve these states without displaying a stale reusable pairing link.

### History & Data

Header + Meeting history toolbar, count/report count, Search profiles and filter (All sessions/With reports/With transcripts). Search targets profile names, unlike live transcript content search. Empty archive, no matches, choose-session and no-transcript states have separate explanations. Archive rail is 210 wide; selected session has blue fill/leading accent; remaining space is the primary reader.

Detail header: profile/date, delete; Started/Turns/Questions/Report metrics; Transcript and Report tabs. Report disabled with tooltip if absent. Transcript uses role legend; interviewer, AI and unattributed turns left, You right; AI raw Markdown stripped; text selectable; bubble max 500 with 40 minimum opposite margin. Timestamps shown at minute changes. Async session selection must ignore stale completions so fast clicking cannot show the wrong session.

Delete Session opens irreversible confirmation; cancel leaves data intact. Data management appears below history: Clear Cache → Clearing… → Cleared for two seconds; Reset everything/Wipe All Data confirms irreversible local wipe. Neither destructive operation was executed in this audit. Keep reset separate from reversible overlay Clear.

### Subscription

Plans & billing header + Monthly/Annual capsule toggle and Save 16% badge. Signed-in current-plan card shows usage, credit allowance, used/left and requests; paid adds renewal and billing info. Four plan comparison cards adapt between columns (minimum 270, maximum 440, gap 8). Current plan has explicit badge/disabled action; upgrade opens checkout with Opening… state; applicable downgrade/change routes differ. Preserve plan order and server-configured entitlements.

Captured USD monthly snapshot: Free $0/120 credits/1 profile; Starter $9.99/1000/3; Pro $14.99/2500/10; Premium $19.99/5500/unlimited profiles. Premium retains legacy backend id unlimited. Annual shows equivalent per-month price and full annual bill. Do not hardcode these observed amounts in Windows.

Credit boosts show non-expiring credits, pack balance, amount/price and Buy credits. Snapshot: Boost 660/$4.99; Plus 1440/$9.99; Power 3120/$19.99. Promo field has disabled empty Apply, checking/success/error states. Account card shows signed-in identity, Sign Out, Refresh Status; paid account includes Manage Billing and cancel/cancellation-scheduled route. Payment Failed/Update and Out of credits/Free credits unavailable are distinct banners. Successful checkout return refreshes state; subscription and pack success banners differ. Signed-out view has a Sign in prompt and plans, not a misleading paid account card.

Live meeting low-credit strip appears in the final tenth of allowance or exhaustion, with pack choice → loading preview → explicit amount/card confirmation → charging → added-credit feedback; saved-card/3DS limitations route to browser Checkout. Keep payment pending and failed states, idempotent retry identity and cancellation separate. This audit did not buy credits or execute checkout.

## 9. Authentication and onboarding

References 16–25; `UI/Auth/*`, `UI/Onboarding.swift`.

Auth: static warm near-black background with soft orange radial source, brand mark, title/subtitle, three feature chips; single flat form card with hairline. Sign in/up segmented tabs; focus border/icon orange; password eye toggle; email/password sign-in, full name/password confirmation sign-up, strength bar only after typing; inline error/success, primary submit and neutral Google OAuth. Return submits from a field. Busy disables conflicting actions. Forgot password opens a sheet with email, Cancel, disabled-until-valid Send link and eventual feedback. These flows were visually inspected without submitting credentials or messages.

Auth hero entrance: scale .85 + fade, text offset 8; form offset 12; staggered spring. Light appearance uses gray gradient, dark readable ink, same semantic orange. Native auth title chrome is hidden; sample title bar is not product chrome.

Onboarding order: permissions → auth → personalize → hotkey → preview → done. Five progress dots excluding Done; current capsule 24 wide, others 8, height 5. Back/Continue bottom navigation; permission request/check feedback; authenticated account auto-skips auth step; language/role/experience selection drives Continue eligibility; hotkey teaching; animated assistant demo; completion with Start Using. Onboarding is deliberately dark. Windows must replace macOS-only permission instructions/keycaps and correct the overbroad invisibility claim.

## 10. Supporting system surfaces

OS permission alerts, file picker, OAuth browser handoff/return, billing portal/Checkout, updater, notification/answer-ready sound, tray menus and companion browser are part of end-to-end UX. They are not all SwiftUI pages. Preserve their explicit handoffs, error/retry/cancel paths and return focus. Do not clone Mac traffic lights, permission panels or Command glyphs into Windows; use Windows-native shell controls and validated shortcuts while retaining the product hierarchy.
