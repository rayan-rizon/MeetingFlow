# Current Windows source differences and implementation priorities

These findings compare the present Mac source/screenshots with the present Windows source. They are not a Windows runtime QA result. Comments saying “macOS parity” describe intent and can be stale; executable layout and state logic are the evidence.

## Priority 1 — report hierarchy and meaning

| Finding | Evidence | Required parity work |
|---|---|---|
| Windows report still centers older four-card stats, including confidence | `windows/MeetingFlow.WinUI/Controls/MeetingReportPanel.xaml:134`, `.xaml.cs:146`; current Mac conditional stats at `UI/Report/MeetingReportView.swift:330` | Implement evidence-first hero + conditional duration/questions/recorded answers/WPM/words-per-answer; remove the quality-like confidence card from learner presentation |
| Windows retains Performance with tokens/cost/latency | `MeetingReportPanel.xaml:507`, `.xaml.cs:389` and update calls at :80 | Remove provider/runtime telemetry from report UI/copy; retain diagnostics outside the user report if needed |
| Conversation balance differs from Mac talk-share | Windows `MeetingReportPanel.xaml.cs:177`; Mac `TalkShareRing` around :990 and measured word totals around :55 | Match measured captured-word share, 92-point ring, explicit percentage legend and no-speech conditional display |
| Category bar geometry differs | Windows `.xaml.cs:224` lays bar first then name/count; Mac `CategoryBar` :1222 lays name → bar → count | Match reading order, orange identity bars, conditional multi-category section and textual values |
| Report action targets/text are smaller | Windows `.xaml:59` title 12/actions 26; Mac header title 16/actions 30 (`MeetingReportView.swift:1273`) | Match hierarchy/target sizes and copy/export/dismiss feedback; use Windows-native export flow |
| Question evidence needs full parity review | Mac literal questions, answer/AI/missing states :507 onward | Ensure visible question text/status/time/category, correct collapse threshold, paid actual feedback and captured facts/solution sections |

## Priority 2 — Settings surface/layout

**Addressed in the 15 October refresh:** Windows Settings now uses a full-height divided sidebar, 232/244/280 minimum/preferred/maximum width, 12-point list inset, six 40-point navigation rows with 6-point spacing, capsule selection/hover/press/focus states and current Mac destination names. Pointer selection reveals visible page sections; keyboard selection remains immediate. Source: `windows/MeetingFlow.WinUI/Views/SettingsWindow.xaml` and `.xaml.cs`. Windows runtime appearance remains unverified.

Windows has animated LiquidBackground beneath translucent settings in `Views/SettingsWindow.xaml`. Current Mac settings window uses opaque system windowBackground with adaptive detail surfaces (`AppDelegate.swift:1227`) and no corresponding animated decorative background in SettingsView. Keep the Windows main settings surface quiet/opaque, reserving glass for the actual section surfaces.

Windows generic ComboBox in `Views/SettingsWindow.xaml` remains radius 8; Mac uses capsules through PillPicker and PillButtonStyle. Align dropdown/button chrome, chevrons, font 13, 28-point height, empty/disabled opacity and menu selection checkmark. Do not globally apply hover scales to plain settings pills when the Mac style has none.

Windows History metadata uses boxed mini metrics (`Views/SettingsWindow.xaml`); Mac has a flatter metric row plus underlined Transcript/Report tabs. Current screenshots are the reference for detail spacing/reading surface. Confirm 210-DIP archive rail and majority width for transcript/report.

Windows Subscription has an extra Billing History placeholder in `Views/SettingsWindow.xaml`, absent from the current Mac SubscriptionView. For strict parity, remove/move it or record the deliberate Windows product difference. Match current dynamic plan/pack layout and account actions, not older screenshot-era pricing.

## Priority 3 — motion and control details

| Windows source | Current behavior | Mac target |
|---|---|---|
| `OverlayWindow.xaml.cs` | Start hover 1.04, press .96 | hover 1.02, shared bar press .95 |
| `OverlayWindow.xaml.cs` / `AnimationHelper.cs` | decorative gear rotation + larger scale helper | gear 1.05, 120 ms ease-out, no gear rotation in current Mac |
| `AnimationHelper.cs` | generic hover 90 ms, press 70 ms | source-specific critical .25/.20 response springs; transcript paint-only hover 150/280 ms |
| `OverlayWindow.xaml.cs` | cubic polynomial height easing | match surface cubic-bezier(.22,1,.36,1), including restarts and shared native/content timing |
| `AnimationHelper.cs` | generic curves (.16,1,.3,1) / overshooting pop-in | use Mac surface/critical controls where required; avoid bounce on each ordinary click |

Motion policy is described as respecting reduced motion in the AnimationHelper summary, but basic FadeIn/FadeOut/SpringIn/ApplyHoverScale inspected here do not show a preference guard. Audit both callers and helper methods before calling this a runtime accessibility failure. Put the guarantee in a shared helper policy and verify OS/app settings affect it.

## Priority 4 — state and platform behavior

Keep one view model/state owner for overlay visibility, capture phases, current answer and pending operations. Width/height animation should not detach active readers, reset a user's search, or make the toolbar's clickable area diverge from its painted area. Check Windows AppWindow dimensions using DIP-to-physical conversion on every monitor move; existing OverlayWindow code already includes RasterizationScale, so preserve that approach.

Click-through must have a global recovery shortcut. Stealth must use Windows-supported capture exclusion and clearly qualified status. Test separately against Zoom/Meet/Teams app-window and full-display sharing; Mac settings wording cannot prove Windows protection. Native foreground/focus, tray recovery, taskbar presence and full-screen behavior require a Windows device.

Overlay toolbar preserves Focus/Glance/Search/Clear/Copy/Capture meanings, lock/disabled state, Undo and state feedback. Transcript chronology, stable partial-to-final handoff, no AI turns in live human transcript, and no auto-follow while reading search/pins are functional parity, not cosmetic adjustments.

## Suggested implementation order

1. Establish screenshot baselines at equal DIPs in Windows before edits; preserve current settings/data for repeatability.
2. Bring report structure and metric semantics into parity, including embedded presentation.
3. Align remaining settings cards, pills, history reader and subscription details; the navigation shell is now updated.
4. Build shared motion tokens and button state styles; remove inappropriate generic animations.
5. Verify live streaming, resize anchoring, independent scrolling, click-through recovery and capture state transitions.
6. Complete auth/onboarding/payment/companion handoffs and error states.
7. Run the acceptance matrix in both themes, Windows scaling levels and supported sharing apps; record intentional platform differences explicitly.

The 15 October refresh changes the Settings navigation/page entrance and the control-bar Settings flyout action-row hover. Other priorities above remain source-review findings; the Mac-to-Windows screenshots are not Windows runtime proof.
