# Settings navigation and hover refresh

Prepared 15 October 2026 (Asia/Dhaka). This update records the latest macOS Settings menu/sidebar and control-bar Settings flyout states, then translates their current source behavior into WinUI. The screenshots remain Mac evidence. The subsequent Windows device verification and user-requested variants are recorded in `06-windows-verification.md`.

## Current Mac contract

The Settings sidebar is full-height, with a 232-point minimum, 244-point ideal and 280-point maximum width. Its list has 12-point outer inset; six rows have a 40-point minimum height and 6-point separation. Labels use 14-point medium text, with a 20-point icon column and 10-point icon/text gap. The Overlay & Assistance title maps to the existing `Appearance` identifier.

Selection is a capsule surface with regular native glass on macOS 26+, ultra-thin material on earlier macOS, and an opaque surface under Reduce Transparency. It carries a restrained highlight, thin gradient stroke and soft shadow. Unselected hover uses a 4.5% primary-color fill and 7% stroke, animated over 160 ms. Pointer press scales to .992 over 140 ms; selected-pill movement uses a mass-1, stiffness-500, damping-44 critically damped spring. Keyboard selection has no pointer press animation.

Destination changes replace the detail content atomically and reset its scroll position to the top. For pointer navigation, visible sections enter from 6 points below and .65 opacity to their resting position/opacity over 200 ms with cubic-bezier(.23,1,.32,1). Sections stagger by 25 ms, capped at three beats (75 ms). Keyboard navigation and Reduce Motion skip the page entrance.

The control-bar Settings flyout rows keep their semantic text/icon color in every state. Each row uses 13-point medium text, a 16-point icon column, 10 × 5-point padding and a continuous 8-point radius. Hover is a primary-color fill at .08 in dark appearance/.045 in light appearance, plus a .06 stroke at .5-point width, over 100 ms ease-out. It does not invert the label or scale the row; Reduce Motion removes hover interpolation.

## WinUI implementation

- `windows/MeetingFlow.WinUI/Views/SettingsWindow.xaml` adopts a full-height divided sidebar with a 244-DIP default column and 232–280 constraints, 12-point list padding, 40-point rows with 6-point spacing, capsule selection/hover surfaces, keyboard focus indication and pointer press scale.
- `SettingsWindow.xaml.cs` adapts sidebar brushes/highlights for light and dark themes, uses a shared selection capsule, captures pointer-vs-keyboard intent before dispatch, discards stale queued entrances, and resets detail scrolling for each destination. Hover and capsule movement use 160 ms timing; keyboard selection is immediate.
- `Services/UI/AnimationHelper.cs` provides a shorter .85-opacity/3-DIP/160-ms section entrance with a maximum 30-ms stagger and reduced-motion bypass, following the Windows user’s request for faster transitions.
- `OverlayWindow.xaml` applies the neutral opacity-based 100-ms hover surface and a visible keyboard focus ring to Full Settings, Quit, Sign In and Sign Out rows. `OverlayWindow.xaml.cs` supplies adaptive light/dark fill, border and focus colors; it disables the hover interpolation when Windows animations are disabled.

The Windows surfaces use opaque/themed WinUI brushes and Composition; they do not attempt to imitate Apple's glass blur. Selection remains apparent through a surface, outline and focus ring. The original native control and text geometry is the parity target.

## Refreshed screenshots

All screenshots below are fresh native macOS app captures with the current six-row sidebar. `03` remains a window-bounds-limited partial quick-settings popover; its crop is not a Windows layout target.

| Reference | What changed |
|---|---|
| `03-quick-settings.png` | Current control-bar quick-settings entry, partial native popover |
| `04-interview-setup-top.png`, `05-interview-setup-bottom.png` | Interview Setup with updated navigation shell |
| `06-audio-models.png`, `07-routing-menu.png` | Audio & Models and routing menu open state |
| `08-overlay-assistance-top.png`, `09-overlay-assistance-bottom.png` | Overlay & Assistance scroll states |
| `10-mobile-sync-off.png`, `11-history-transcript.png` | Mobile Sync off and saved transcript |
| `13-subscription-monthly-top.png`, `14-subscription-boosts-account.png`, `15-subscription-annual.png` | Monthly/annual display and credit/account views |

The matching dimensions, refreshed-on marker, byte counts and SHA-256 hashes are in `evidence/screenshots.json`. The 55 Mac UI source files and the edited WinUI files have separate hash manifests; motion source references were re-numbered against the refreshed Swift files. Contact sheets and `index.html` were regenerated from the original PNGs. References 01, 02, 12 and 16–46 retain their earlier capture dates and are listed separately in the screenshot index.

## Verification boundary

- Mac: the normal app was built and launched from the refreshed SwiftUI source; the sidebar destinations and routing menu were visually checked. The billing selector was returned to Monthly after its annual reference capture. No recording, checkout, subscription change, sign-out or destructive history/data action was performed.
- Source: SwiftUI and WinUI dimensions, colors, menu labels, pointer/keyboard intent, section motion and reduced-motion behavior were checked against their owning source declarations.
- Windows: the later native-device follow-up is recorded in `06-windows-verification.md`; its local screenshots are excluded from Git. The sidebar now remains visible at minimum width by explicit user request, rather than switching to the Mac compact picker. Native resize bounds match Mac’s 760 × 500 minimum and 1280 × 1000 maximum content points. This does not certify pixel identity across OS fonts and material renderers.
