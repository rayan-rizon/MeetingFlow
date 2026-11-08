# Meeting Flow onboarding: complete visual sequence

November 8, 2026. Design concepts generated with the built-in Image Gen tool. No application implementation changes.

## Direction

A consistent modern native desktop shell without a sidebar with compact progress at the top, matte charcoal surfaces, clear off-white typography, and Meeting Flow orange. The supplied Cluely screenshots inform contextual permission instructions, visible state confirmation, and hands-on practice. The layout, copy, visual system, account flow, and recovery states are original to this Meeting Flow proposal.

## Journey

1. Account: sign in with email, Google, or Apple; a sample-first route remains available.
2. Audio: microphone permission, then screen/system audio, followed by an explicitly initiated optional audio test.
3. Personalize: intent and language choices; optional role and experience.
4. Practice: a clearly simulated answer and a show/hide shortcut exercise with a clickable alternative.
5. Ready: summarize what is enabled versus untested, then open the existing call preflight.

## Screens

| File | Screen | Route |
| --- | --- | --- |
| 01-account-sign-in.png | Welcome and sign in | Main journey |
| 02-account-create.png | Create account | Conditional branch |
| 03-account-verify-email.png | Verify email | Conditional branch |
| 04-account-browser-return.png | Browser sign-in handoff | Conditional branch |
| 05-audio-microphone.png | Allow microphone | Main journey |
| 06-audio-microphone-denied.png | Microphone recovery | Conditional branch |
| 07-audio-system.png | System audio setup | Main journey |
| 08-audio-restart.png | Restart and resume | Conditional branch |
| 09-audio-check.png | Explicit audio check | Main journey |
| 10-personalize.png | Optional personalization | Main journey |
| 11-practice.png | Hands-on sample and shortcut | Main journey |
| 12-ready.png | Honest completion and handoff | Main journey |

The set contains twelve screens, including conditional states. Users do not pass through all twelve on every launch. Existing authentication skips completed account work; returning from Settings refreshes OS permission facts. A browser callback, verification, or restart must resume the correct pending task.

## Behavior boundaries

- Account signup and email verification are separate from successful sign-in. Browser handoff waits for the real callback, and provides an email alternative.
- The app requests only microphone and screen/system audio in this proposal. Cluely's accessibility permission is not copied into Meeting Flow's requirements.
- An in-app toggle cannot grant OS permission. Permission instructions show illustrative Settings previews, not live or verified OS UI.
- Denied microphone access opens Settings instead of repeatedly presenting a prompt. Restricted/managed devices need a distinct explanation.
- Screen access enables system audio and screen-context features; no blanket audio-only or undetectability claims are made.
- Restart is user initiated, conditional, and returns to saved progress.
- Audio checks start only after an explicit action. Permission granted and signal tested remain separate facts.
- Role and experience are optional and normalized before persistence. Profile commits, completion, and asynchronous sync should follow the correctness changes in the earlier review.
- Samples are labeled not live and use neutral guidance rather than fabricated personal experience.
- Completion opens the existing preflight instead of recording immediately. Network, model readiness, AI access/credits, and actual audio readiness come from their owning services. Limited caption starts remain distinct from AI availability.

## Visual-reference limits

These are static design proposals, not tested UI. OS dialog and Settings illustrations are teaching placeholders; implementation should use verified captures appropriate to supported macOS versions. Logo rendering, text, icons, and controls in generated images need final implementation using real assets and native components. The large desktop composition is a review canvas; responsive/native sizing must be designed for the actual app window.

The complete prompt set is saved in `prompts.md`. Individual full-resolution generated images are saved alongside this file.
