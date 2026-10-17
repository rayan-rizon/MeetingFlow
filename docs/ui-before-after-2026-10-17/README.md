# UI before / after — 17 October 2026

Side-by-side captures of the macOS app before (`main` at `01976fdb`) and after the UI/UX pass. Both sides render the real SwiftUI views with the same in-memory sample data. A temporary DEBUG exporter, which was removed afterwards, captured each window with `screencapture -l`, so glass and materials show as they do on screen. Image 18's "before" comes from the 14 October parity pack (`docs/windows-ui-parity-2026-10-14/screenshots/37`), because the code block sits below the fold in the panel.

| # | Screen | What changed |
|---|---|---|
| 01–03 | Overlay: thinking / streaming / answer | "AI ANSWER" header with the category chip on the right; the question shown as a "Q …" line; bold lead line (bold had not rendered at all before); Aa icon for large text; Clear set apart at the far end; coverage chips with ✓ and dashed glyphs plus "Still to cover"; transcript time beside the name; footer removed when empty |
| 04 | Transcript search | Match count ("1 line"); neutral Done |
| 05–06 | Screen insight | Watch in warning amber instead of brand orange |
| 07 | Quick settings | Stealth off shown in amber: "Visible in screen shares" |
| 08 | Preflight | Amber for limited; consequence line; inline Sign In / Add Credits / Allow / Open Settings; "Start Meeting" |
| 09 | Settings shell | Meetings first, SETTINGS header, Phone Companion, Plan & Billing, account footer |
| 10 | Audio & Models | Mic device name with Test meter; green Ready; three mode comparison cards; plain lane labels |
| 11 | Overlay & Assistance | Screen Sharing first with an amber off-warning; shortcut labels; regrouped meeting toggles; live appearance preview |
| 12 | Phone Companion | One name; trailing switch; QR placeholder; plain-language security copy |
| 13 | Plan & Billing (signed out) | Credits shown with hours; "1 saved profile"; no identical "2 models" row; new Premium tagline |
| 14 | Auth | "Stealth mode" chip; Terms and Privacy as links |
| 15–17 | Onboarding | Scroll hint and "Pick a role to continue"; honest stealth line; preview cross-fade overlap fixed; "AI ANSWER" |
| 18 | Code block | Syntax colours now render, plus line numbers and a language label |

Not captured: screens that read profiles from the Keychain-protected store (Interview Setup, the profile popover) and the signed-in billing and history states. These were checked by build, unit tests and source review instead: `SessionTitleTests` and `AnswerLeadLineTests`.
