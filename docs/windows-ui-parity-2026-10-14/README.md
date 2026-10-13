# Meeting Flow Mac → Windows UI parity pack

Prepared 14 October 2026 (Asia/Dhaka). Scope: the full native Mac UI, with priority on the overlay, live/saved transcript, reports, six settings destinations, subscription, authentication, onboarding, and supporting popovers. This is a reference and implementation guide; it does not change the Windows app.

Start with [the screenshot gallery](index.html), then [the screen guide](01-screen-guide.md), [controls and motion](02-controls-and-motion.md), [Windows gaps](03-windows-gaps.md), and [verification checklist](04-verification.md). [Evidence and limitations](05-evidence-and-limitations.md) explains how each state was captured.

Windows implementation follow-up: [marked runtime checks and remaining gates](06-windows-verification.md). These results are separate from the original Mac capture evidence.

## Evidence levels

- **Native running app:** screenshots 01–15 and later native shell captures. These use the current signed development bundle and existing account/history. The app builds successfully from the current source.
- **Actual view with sample state:** filenames containing `sample`. A temporary DEBUG review launcher hosts the actual production SwiftUI views with in-memory synthetic data. Its visible SAMPLE title bar belongs to the review host and must not be copied into Windows. This proves rendering and the interactions exercised here; it does not prove the live provider/audio/billing pipeline.
- **Source confirmed:** behavior and exact motion constants inspected in owning Swift files. Screenshot coverage is incomplete for network errors, every entitlement combination, and every loop animation phase.
- **Windows source comparison:** current XAML/C# inspected. No Windows runtime or screenshot comparison was performed in this pack.

## Folder map

| Location | Contents |
|---|---|
| `screenshots/` | Original app/window PNG captures, unedited |
| `index.html` | Searchable screenshot gallery with evidence labels |
| `01-screen-guide.md` | Layout, state and UX contracts for each screen family |
| `02-controls-and-motion.md` | Buttons, hover, press, transitions, timing, accessibility |
| `03-windows-gaps.md` | Concrete source differences and implementation priorities |
| `04-verification.md` | Acceptance checks and checks performed |
| `05-evidence-and-limitations.md` | Reproduction, scope and unverified cases |
| `evidence/` | Source hashes, control/motion index, screenshot manifest, test results |
| `review-tools/` | Archived temporary specimen launcher and patch; excluded from app source |

Use logical Mac points as the Windows DIP starting point. Most PNGs are 2× captures: a 980-point settings window appears approximately 1960 pixels wide. Do not double the Windows layout to match physical pixels. Native platform controls, typography and material rendering require visual judgment after scaling is normalized.

Account email and saved session content appear in some native references. The pack is local; review before sharing externally. Prices/model names are a snapshot of the app on the capture date, not permanent product constants.
