# macOS → Windows parity audit, 13 October 2026

The current macOS source under `Sources/MeetingFlow` is the authority. The target is the shipped WinUI project, `windows/MeetingFlow.WinUI`, rather than the historical WPF code referenced in older documentation.

This pass corrects substantial presentation and behavior drift and verifies the Windows build, shared core, policy contracts, and a native window-capture probe. It **does not certify pixel-level or end-to-end parity**: macOS execution, an authenticated live meeting on both platforms, and a visual comparison across displays were not available in this session.

## Findings and corrections

| Area | macOS contract | Windows correction |
|---|---|---|
| Toolbar and panel geometry | 920 default width, 900 minimum, 44 toolbar height; 36 minimized height; idle/live pill widths 96/196; 28 expanded corners | Centralized in `OverlayLayoutPolicy`, replacing 940/860 widths, 32 minimized height, 88/200 pill widths, and 12 expanded corners. Invalid saved widths fall back to the current source values. |
| Content-driven sizing | Empty panel starts compact; transcript/answer starts at 360; capture loading uses 320 or 540; results with transcript use 860 | Added state-based floors and bounded growth from actual scroll overflow. Automatic resizing no longer overwrites the user's saved dimensions. Native sizes and work-area bounds use logical units before DPI conversion. |
| Window placement | Resize around the existing surface; stay inside the display's usable bounds | Automatic width changes preserve the center; manual dragging preserves the resize anchor; screen margins bound the final frame. |
| Listening empty state | Starting capture alone must not replace the listening explanation with an empty transcript column | Removed `IsListening` from the content-presence predicate. Retain the transcript pane once real speech appears, avoiding flicker between a partial and its committed turn. Clear resets that presence. |
| Feedback | Errors and warnings remain beneath the toolbar when transcript content is hidden | Moved banners outside the collapsible content, reserved their 64-point height, prioritized errors over warnings, and announced updates politely to accessibility. Reports use a separate content row. |
| Glance Mode | Key points replace the full answer; a muted microphone restores the full answer | Moved bullets into the response scroll surface, hid the full text while bullets are shown, and wired mute, preference, answer-navigation, and generation changes into presentation notifications. Streaming uses the full response surface. |
| Screen insight | Bounded, scrollable content with a top resize handle; saved height; 200–700 range and 340 default | Added a pointer and keyboard resize grip, bounded the content scroll surface, persisted its size, and replaced fixed white foregrounds with theme tokens. Loading uses a compact content height. |
| Settings structure | Audio Sources → Speech Recognition → AI Intelligence; Shortcuts → During a Meeting → Transcript Panel → Interaction & Discretion | Reordered the Windows sections, restored section icons, page subtitles, 32-point page padding and section spacing, and 16-point card padding. Windows-specific settings remain in a clearly separate final section. |
| Settings controls | Capsule selectors; horizontal label/value rows; compact profile editors | Updated selectors and persona rows, reduced editors to the source's footprint, and matched section header/card spacing. Tab replacement is atomic and resets scroll position. |
| Settings initial size | 980 × 740 logical points | Replaced the older 900 × 700 physical-pixel initialization with DPI-scaled source dimensions. |
| Client-call persona | Plain spoken prose is automatic; manual bullet/language-style controls are hidden | Added reactive meeting-type visibility and the source explanation, including updates after profile switches and autofill. |
| Overlay shortcut | User can choose a different shortcut when another application conflicts | Added five Windows chords, persistent selection, live registration, failure feedback, and restoration of the previous binding. Windows modifier names are retained. Connected the previously unhandled stop hotkey to meeting stop. |
| Reduced motion | Respect the operating system preference | Overlay height/content transitions snap to their final state when Windows animations are disabled. |
| Speech-language policy | Budget resolution receives the configured speech language separately from output language | Pass `WhisperService.GetCurrentLanguageCode()` to the shared policy resolver, matching the macOS call site. |
| Exact profile facts | Resume and extra context ground percentages, multipliers, and duration metrics; job descriptions do not establish personal achievements | Ported the existing Swift rule to the shared Rust core. Windows requests bounded recovery for a conflicting live answer and withholds conflicting live, speculative, or cached output. The existing macOS implementation is unchanged. |
| Window capture | Explicit selected-window capture through a compositor-aware native API | Replaced the `PrintWindow` path with `Windows.Graphics.Capture`, a free-threaded frame pool, scoped HWND interop, bounded GPU readback, timeout, resource disposal, and hardware/WARP device creation. No desktop-pixel fallback. Existing process/window identity checks, JPEG bounds, duplicate suppression, entitlement and session gates remain. |
| Native core artifact | Bindings and native library must describe the same ABI | Rebuilt the stale DLL and regenerated all three C# binding copies. The baseline had 36 checksum-related failures. The copies now have identical hashes. |

## Functionality reviewed and verification scope

The application has four principal surfaces: authentication/onboarding, the floating meeting toolbar and assistance panel, six settings destinations, and meeting reports/history. The Windows implementation retains those destinations and their existing service flows.

| Feature group | Current evidence | Further acceptance needed |
|---|---|---|
| Authentication, OAuth, account isolation | Existing auth and OAuth regression tests; shared account-scoped persistence contracts | Real sign-in, browser callback, expiry, and sign-out on both platforms |
| Profiles, resume import, meeting context | Profile bindings, import operation identity guards, persona visibility, profile-fact fixtures | PDF import and profile switches while an import is active |
| Microphone/system audio, VAD, STT routing | Speech/Flux/language/idle-suspension tests; native WASAPI implementation remains platform-specific | Real devices, reconnects, audio quality, latency, and permission failures |
| AI response generation, retry, cache, alternatives | Shared-core tests and Windows response/policy tests; new exact-metric guard tests | Authenticated provider streaming and recovery during a live meeting |
| Transcript, pin/search, clear/undo, history navigation | Existing lane/binding tests; corrected presence and glance predicates | Pointer/keyboard/screen-reader interaction in the running app |
| Follow-ups, coaching, coverage, live facts | Existing deterministic coaching and silence-policy tests | Layout under long multilingual content and concurrent streaming |
| Capture, screen analysis, code solution | Native capture probe passes for an explicitly created test window; existing analysis/report tests | GPU-heavy applications, HDR, resize/close during capture, and provider analysis |
| Companion/mobile sync | Existing local-server and pairing implementation retained | A real phone, local-network firewall, reconnect and token expiry |
| Subscription, credit usage, plan gating, checkout | Existing catalogue/credit/auth tests and server-authority integration retained | Browser checkout/portal return, expired entitlements, and live credit consumption |
| Reports, history, export and local data controls | Existing report/session/capture-store tests; independent report content row | Exported-document appearance and destructive-action confirmations in the running app |
| Stealth/click-through and tray integration | Existing capture-affinity tests; native Windows implementations retained | Real meeting-share modes, tray actions, and multi-monitor interaction |

## Verification

- `windows/scripts/verify-winui-parity.ps1` uses the native Visual Studio MSBuild host for the WinUI XAML compiler and runs application, portable policy, and focused parity suites.
- Application tests: 248 pass without the native probe; the native capture probe is opt-in in ordinary CI.
- Portable policy tests: 64 pass, including comparisons against copied current Swift source, not aliases of the same Windows implementation.
- Focused parity subset: 133 pass; these are included in the application suite, not additional unique tests.
- Rust core: 406 pass, including exact profile-fact normalization and rejection fixtures.
- Native capture probe: one pass when explicitly enabled, capturing the test's own visible, non-activating white window twice and checking size and pixels. DWM culls fully off-screen windows; the probe therefore uses visible bounds and does not capture a user application.
- Final Release verification with the probe enabled: **249 application tests, 64 policy tests, zero failures and zero skips**. This includes transparent-frame rejection checks and the native capture probe. The 133-test focused subset also passes. Debug verification passed before the final Release run.
- C# binding copies are hash-identical; the rebuilt native DLL passes the runtime checksum checks.
- Code Health review was attempted. Installation verification found an invalid/expired access token and a 401 response, so no Code Health approval is claimed.

To repeat the capture probe after building:

```powershell
$env:MEETINGFLOW_CAPTURE_TESTS = '1'
dotnet test windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj --configuration Debug --no-build --filter FullyQualifiedName~GraphicsWindowCaptureTests
```

## Remaining acceptance boundaries

Windows uses native Windows typography and acrylic/composition APIs; macOS uses SF typography, SwiftUI and Apple material/Liquid Glass. Matching information hierarchy, dimensions, controls and behavior is implemented in source; the operating systems' material rendering is not interchangeable.

Side-by-side screenshots and interaction checks at 100%, 125%, 150%, and 200% DPI, light/dark appearance, small laptop work areas, and multiple monitors are still required before claiming visual equivalence. A live audio/provider meeting on both platforms, companion-device testing, ARM64 packaging, signing and updater checks also remain outside the completed evidence. Capture of HDR content currently uses SDR BGRA8; HDR tone mapping is not certified.

The graph was refreshed with AST-only extraction. Graphify reported partial parsing of some Swift files; this is a graph-parser limitation and should not be treated as compiler evidence.

## Rendered Windows correction pass — October 13

The earlier checks verified policy and source contracts, but did not establish visual parity. A subsequent review on the user's Windows desktop found a stale June executable in `bin/Debug/.../win-x64`, a missing `TextMuted` resource that prevented the current overlay opening, and an onboarding flow that differed from current macOS.

This pass corrects those observed defects:

- Onboarding now follows `permissions → account → personalize → hotkey → preview → done`, matching `Sources/MeetingFlow/UI/Onboarding.swift`. It uses the source 500×600 logical content size, five progress capsules, warm background sources, a fixed 60-point footer, scrollable content, real role and experience validation, and the configured shortcut. It no longer uses a FlipView or an enclosing decorative card.
- The account form is a reusable `AuthFormView` used by onboarding and the standalone authentication window. It retains the existing authentication view model, secure fields, Google mark, strength meter, and password reset dialog. Authentication was inspected visually; no credentials or authentication dialogs were automated.
- Onboarding writes its role, experience and output language to the active profile at completion. A restored authenticated session advances only the account step. Closing during setup does not mark onboarding complete. Dismissal and completion both keep the shell running and open account access when signed out, matching AppDelegate.swift; dismissal no longer quits the app. Timers and singleton subscriptions are removed when the window closes.
- The overlay uses WinUI's supported `DesktopAcrylicBackdrop`. The former cross-compositor brush cast failed with E_NOINTERFACE. Custom wrapping of the desktop brush also caused an asynchronous native compositor crash during the handoff; that code was removed. WinUI now owns the material lifecycle, and native window shaping confines it to the capsule bounds.
- Profile, settings and other overlay flyouts now use their own native DesktopAcrylicBackdrop and the source black 30% / white 40% tint rather than an opaque painted card.
- The control bar and expanded panel were observed running on the Windows desktop. Actual desktop blur now renders. Native rounded regions can still have different edge rasterization from Apple's continuous curves; Apple's Liquid Glass optical refraction is not supplied by Windows acrylic.
- Settings uses a full-height material sidebar, a compact horizontal answer-model picker, and the current source sections. Removed obsolete Gemini model guidance and the duplicate audio-page Auto-Suggest switch. Capture status comes from the actual microphone and system-audio capture services instead of a hardcoded “Active” label. Settings placement now uses its actual scaled size and the current monitor's work area.
- `windows/scripts/run-winui.ps1` builds and launches the exact current output, avoiding stale RID subdirectories. `-Onboarding -ReviewUI` supports a process-local visual review without saving a draft profile, changing saved discretion preferences, or marking onboarding complete. Use normal launch for meetings.

Validation after the correction pass: Release build and parity checks pass, including **249 Windows tests and 73 policy tests**, with native capture enabled and no skips. The eight additional policy cases cover permission navigation, account callback guards, required/custom role validation, backward navigation and the missing theme resource failure. The prior 406 Rust tests remain the validation for the unchanged Rust core.

Observed on the desktop: permissions, account layout, role selection, experience gating, hotkey guidance, streaming preview, completion handoff, control bar, expanded panel and settings. Light and dark settings were also checked on the desktop, and the original System appearance was restored; these observations do not certify pixel-identical parity with a running macOS app. CodeScene review was attempted again but its access token remains expired.

## Compact sizing and edge-quality pass

User-requested defaults are now 860x640 logical for settings and 480x560 for onboarding, fitted to the active work area. Rounded sidebar selections use a dedicated template. Shared buttons retain their semantic fills with separate hover/pressed surfaces and rounded vector borders. Speed/quality and plan badges use compact rounded rectangles.

RoundedComboBox sets the actual popup border radius to 12 and option highlight radius to 7, rather than relying on SDK resource precedence. The closed picker radius is 8. Subscription cards use AdaptiveCardPanel with a two-column layout at the default settings size, per-row measured heights, wrapping descriptions, and responsive one-column fallback. Plan and pack buttons dispatch through their actual data context; signed-out plan actions request sign-in, and credit boosts/account billing are authenticated sections. Placeholder billing history and duplicated server feature lists were removed.

The control bar now masks Windows desktop acrylic through a Win2D AlphaMaskEffect and a composition rounded-rectangle surface. This replaces the integer GDI window-region cutout; the mask resizes with the overlay and follows theme changes. This implementation was observed running with both collapsed and expanded surfaces without the earlier invalid CompositionMaskBrush compositor failure.

Visual checks on the user's desktop: compact settings, rounded sidebar selection, closed picker, open dropdown with all options visible, speed/quality badges, two-column plan cards, smaller onboarding with visible footer, collapsed control bar and expanded transcript surface. Release verification: 248 Windows tests passed and one capture test was initially skipped; the capture suite was then explicitly enabled and all four capture cases passed. All 73 policy tests and 133 parity-subset tests passed. No billing transaction or login was submitted. Paid account billing layout, ARM64 packaging, and multi-DPI parity with a running macOS app remain unverified. Win2D emits an AnyCPU warning from the test project; the x64 application output explicitly includes its native Canvas library. CodeScene remains unavailable because its token is expired.
## Annual billing, glass settings, and control refinement

The billing selector is visible before sign-in and remains compact below the page title. Annual mode shows both its monthly equivalent and the explicit yearly charge; selected intervals behave as mutually exclusive choices. The checkout command now forwards the selected monthly/annual interval instead of always defaulting to monthly. Observed annual catalogue totals: Starter $99.99, Pro $149.99, Premium $199.99. No checkout or subscription change was submitted.

Resume upload/parse actions use content-sized 30-point controls instead of equal full-width 42-point controls. The main settings pane now has a low-opacity tint over its Windows acrylic, rather than a nearly opaque layer hiding the material. Shared section and navigation icons, and common control-bar actions, use the AppIcon vector component; remaining specialized Fluent glyphs retain their native fallback. The shipped logo art uses explicit linear downsampling with a thinner rim. Sign In uses a rounded Border fill rather than Grid background rasterization, with explicit hover and pressed layers.

The toggle template retains the Windows SDK's native keyboard, drag, automation and disabled behavior, with a 44x24 track, 20-point white thumb, branded on-state and updated pointer/pressed animation sizes. Local theme resources prevent SDK accent resources from overriding the intended appearance. High-contrast states retain system colors.

The control bar's full XAML tree is clipped with rounded composition geometry, including its animated background. Its acrylic controller now targets a separate source object so native controller updates cannot replace the window's alpha mask. Per-pixel alpha and the documented [host-backdrop flag](https://learn.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute) are enabled for the shaped desktop surface. The source callback updates the masked material on theme/fallback changes. Collapsed and expanded outlines were inspected on the desktop; the earlier rectangular corner wedges are absent.

Release verification passed: 249 Windows tests, 73 policy tests, and the 133-case parity subset, with the desktop capture test enabled and no skips. Rendered checks include compact buttons, vector sidebar/section icons, glass settings, the orange/white toggle, and Annual selection with yearly charges. Windows native material is still not a certification of Apple's Liquid Glass optics, and billing transactions were not exercised.
The final desktop check also exposed delayed acrylic-brush delivery. RoundedAcrylicBackdrop now initializes its mask from the source callback when that brush arrives, rather than returning permanently with an empty material. The expanded overlay was observed with actual desktop blur after this correction, with its corner mask intact. Final Release and all 322 tests pass.

## Control-bar motion and live-session review

Adaptive Routing remains in AudioModelSettingsView.swift, so the Windows option was retained. AppIcon now centers its content and uses a consistent stroke; microphone/speaker settings glyphs are 16 points. Start/Stop Meeting uses a 30-point capsule with a 12-point label. The profile chip has tighter padding, a 104-point maximum caption width, and a 280-point popup; Default Profile remains fully visible.

The effective corner radius is clamped identically for every XAML fill, rim, full-content clip, and acrylic mask. This removes the mismatched 28-point XAML curve versus 22-point mask on a 44-point bar that produced the right-side double corner.

Hover/press scaling now uses critically damped Composition springs with macOS OverlayMotion's 250ms hover / 200ms press timing. Gear motion uses the source surface easing. Motion respects Windows' animation preference. The live empty state uses a waveform/microphone icon, orange treatment while listening, and a 1.0-1.15 breathing scale over a four-second full cycle, following OverlayView.BreathingMicIcon; it stops when recording stops. Preflight now has native acrylic so desktop detail does not undermine its text.

Two short meetings were started through the actual preflight and stopped after desktop inspection. Observed: start transition, red Stop Meeting, elapsed clock, Listening to meeting, expanded transcript empty state, microphone breathing, and return to Ready. No spoken transcript or AI-answer flow was produced by this silent UI test. The preflight reports an AI-access/usage limitation, so response-provider behavior is not certified by this review. Final Release checks: 249 Windows tests and 73 policy tests pass with no skips, plus the 133-case parity subset. The graph was refreshed.

## Overlay, menus, report and capture correction

Committed transcript rows now follow TranscriptPanelView.swift: speaker blue on the left, candidate green on the right, 2.5-point ownership rules, opposite lane insets, 14-point tinted message bubbles and directional text alignment. The transcript has its own 42%-black / 62%-white reading surface; the response uses the source 28%-black / 70%-white tint with an information-blue outline. Focus Mode now binds both transcript and response font sizes, including live partials, rather than changing a setting while leaving fixed 13-point text.

New transcript rows use an 8-point arrival with an 80ms sequencing delay and 280ms duration. Response panels reveal over 400ms with the source surface easing. Live bubble entrances run only when visibility changes; subsequent partial tokens update in place. Motion respects the Windows animation preference. These timings and colors derive from TranscriptPanelView.swift and OverlayMotion.swift; Windows composition does not reproduce Apple's blur shader exactly.

The transcript and response scroll viewers now explicitly disable horizontal scrolling and stretch their content to their pane widths. Long sample questions and answers were observed wrapping without crossing the divider or the overlay boundary. Empty completed responses are excluded from history, and a failed stream clears its transient buffer instead of leaving a blank AI card.

Toolbar flyouts exclude the full control-bar rectangle plus a gap; the profile card was observed below the bar without covering it. The settings flyout is 232 points wide with tighter spacing and action padding. Rounded pickers and options use shorter minimum heights. Compact acrylic masking follows the actual client content dimensions, and the compact bar omits the additional outline layer. The right edge was observed as a single curve. The minimized row now accommodates the full 28-point logo without vertical clipping.

The report uses constrained horizontal layout, tighter section spacing and a clearer title. Its populated metrics, conversation balance, category bars, insights and performance section were inspected in the running app. Process-only `--ui-review --preview-layout` and `--ui-review --preview-report` flags provide explicitly labelled sample content for repeatable inspection; they do not persist a meeting or request a provider answer.

Capture target refresh now snapshots the selected window identifier before notifying the picker, preventing its two-way selection reset from losing the target immediately before capture. Capture controls expose active-meeting, busy, selected-window and account-access availability and status; account/subscription changes update these bindings. The camera picker was inspected during a real start/stop cycle. Authenticated HTTP calls proactively refresh near-expiry access tokens under a serialized refresh gate, with eight expiry/malformed-token cases added.

Final Release verification: **257 Windows tests and 73 policy tests pass, zero failures and zero skips**, including capture of the test's own explicit window twice. The 133-case parity subset also passes. Runtime session restoration succeeds without the previous expired-JWT errors; the credit-pack catalogue still reports a server `is_admin` permission error. Live provider analysis remains unverified because the account's current AI access/usage check blocks it. The local microphone endpoint also reports unavailable during this review; system-audio listening starts. No unrelated user window was uploaded, no billing operation was submitted, and no authentication dialog was automated. Apple material optics, multi-DPI parity and live macOS comparison remain acceptance boundaries.

## Brand rendering and real playback test

Windows now embeds a seven-size ICO (16, 24, 32, 48, 64, 128 and 256 pixels) derived from the existing macOS AppIcon.png, applies it to app windows, and uses the robot/camera mark in the tray instead of an amber M. The control-bar logo uses an optical SVG variant of the existing mark with stronger small-size face strokes, the same cream/orange colors and a DPI-aware SvgImageSource. `windows/scripts/build-brand-assets.cjs` regenerates the Windows assets. The macOS master remains unchanged.

A 19-second local SAPI speech recording was played through the actual speaker output during a real meeting, with no preview data injection. WASAPI loopback captured it and live partial text appeared. Both interview questions finalized accurately into the speaker bubble. The cloud STT endpoint reported exhausted monthly usage; local Whisper fallback produced the complete final transcript. Question detection and Live Assist coverage ran, then the AI endpoint rejected response generation with "Monthly AI usage exhausted for the current plan." No successful provider response is claimed. The stopped-session report showed the real transcript confidence and zero AI responses; its empty insights heading is now hidden. No microphone capture endpoint was available, so real candidate-lane capture remains unverified.

The updated executable and logo were inspected running on the desktop, and all 257 Windows tests plus 73 portable tests pass with native capture enabled. The focused 133-case subset is included in those counts.

## Control-bar redraw and compact popover pass

Show/hide allocates the native viewport once, animates the XAML and acrylic silhouettes, and settles native bounds at completion. It retains one rounded composition clip rather than replacing it per frame. The acrylic alpha surface stays anchored without stretching, with physical-pixel sizing for display scaling. Native shaping is cleared once during attachment; transitions no longer repeatedly call SetWindowRgn with redraw enabled. Unchanged native size/position calls are skipped, and interrupted content fades stop their previous storyboard and resume from the current opacity. The show/hide icon retains the same vector visual across its two labels.

Toolbar flyouts now anchor to the full control-bar grid, with their position below its bottom edge, instead of anchoring to a shorter chip inside it. The profile card was observed with a clear gap below the expanded bar. The settings menu has 10-point padding, 5-point stack spacing, 26-point actions, and local zero pre/post-content switch margins; its observed height is approximately 224 points instead of 300. Profile, transcript, eye, gear, sliders and power vector shapes were refined without changing their commands.

Final validation: Release build, 257 Windows tests, 73 policy tests and the included 133-case parity subset pass with native capture enabled and no skips. Repeated desktop show/hide checks kept the bar visible in the captured transition states; a root reveal clip prevents text escaping below the shrinking surface. Compact and expanded states settle correctly. Profile and settings popovers were inspected on screen. The graph was refreshed after the final code changes.

The profile popup now uses Bottom placement at the selector's horizontal midpoint; other toolbar menus retain right alignment. A persistent physical horizontal-center anchor prevents reentrant resize notifications from shifting the bar during minimize/restore. Dragging and manual resizing update the anchor. Desktop measurements confirmed center X=960 for the 920-point full bar at X=500, the 96-point minimized bar at X=912, and the restored bar at X=500, including minimizing from the expanded transcript view. The profile popup's center X=1256 matches the selector midpoint. All 330 tests pass.
