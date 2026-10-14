# Transcript toggle stability — 2026-10-15

Windows previously changed from the 920-DIP collapsed bar to the saved 860-DIP overlay on Show Transcript. This moved each edge by 30 pixels and crossed the macOS 900-point profile-label threshold. Hide Transcript reset width to 920, repeating the shift.

Transcript visibility now preserves width; only content height animates. Window position and size are committed together with AppWindow.MoveAndResize. Show/Hide labels have equal reserved width. A narrowed overlay can collapse without the collapsed size guard forcing it back to 920. Expanding from the minimized pill still restores a usable overlay width.

macOS ControlBarDensity uses full >=900, balanced >=840, compact >=680. These thresholds remain unchanged in Windows: the profile label disappears only when the user chooses a narrow width, not because transcript visibility changes.

## Verification

- Release build and 346 Windows tests +81 portable policy tests passed without skips. The 143-test parity subset also passed (overlapping).
- Self-contained x64 package: artifacts/windows/20261015-024107/MeetingFlow-win-x64.
- Native UI: custom width860 retained X530/Y20 through show/hide; height360 to44 and back.
- Native UI: full width920 retained X500/Y20 through show/hide; Default Profile label remained visible; button capsule and right-side controls retained alignment.
- Minimize/restore retained horizontal center960; restored full bar920.
- UI-only validation; no meeting, credit-consuming AI calls, privacy changes or checkout actions performed.
- Local CodeScene token expired; hosted PR quality gates required before merge.

## Motion refinement

Matched macOS UnifiedView offset(y: -12) plus opacity, and OverlayMotion.surface timing curve (.22,1,.36,1) over280ms. Snapshot current animated values before reversing; honor Windows reduced motion.
