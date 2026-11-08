# Meeting Flow onboarding: experience and logic review

Reviewed November 8, 2026. Scope: native macOS onboarding, first-meeting handoff, and Windows source comparison. This is a design proposal; no application code was changed.

## Verdict

The onboarding explains configuration before demonstrating value, then treats finishing the wizard as being ready for a call. Its visual language is coherent, but its completion model is too coarse. The biggest improvement is to make the journey lead to a successful practice interaction, with truthful readiness and resumable setup.

This is a qualitative review, not measured evidence of conversion loss. No analytics baseline or user study was supplied.

## Evidence and limits

- Captured the real compiled Mac UI in a separate review app bundle with a separate preferences domain. Used the existing November 7 debug executable with the app's resources. The source onboarding file had no working-tree edits. The review copy had screen-capture protection disabled solely in its own preferences so screenshots could be taken.
- Advanced through permissions, personalization, shortcuts, simulated preview, and completion. Selected Product Manager and 3–5 years in the review copy. Did not press Start Using, which would write the active profile. Quit the review copy afterward.
- The account step automatically skipped because an existing session restored through the app's shared authentication infrastructure. The signed-out account UI, OAuth, signup, verification-email return, and account errors are source-reviewed, not visually exercised here. No account was created or signed out.
- Did not grant microphone or screen-recording permissions, capture call audio, run a live AI request, or test native Windows. Windows findings below come from current source.
- The purple sharing control in captures belongs to macOS screenshot capture, not the app design.
- Existing test files were inspected, not executed. Recommendations include proposed regression cases; they are not passing-test claims.
- Navigation used graphify's scoped query over 39,765 nodes; its response was truncated at approximately 2,000 output tokens, so owning source files were read directly. No new graph extraction or semantic API usage was needed.

## Current journey and screen health

| Step | What happens | Health |
| --- | --- | --- |
| 1. Permissions | Two permission requests; Continue anyway remains available while idle. | Mixed: good explanations and recovery, premature permission request and contradictory “required” wording. |
| 2. Account | Email/social auth; generic Continue can skip; valid restored session advances automatically. | Mixed, source-only: reasonable skip behavior, unclear relationship between account and live use. |
| 3. Personalize | Reply/audio language, 15 role choices, six experience choices; role and experience required. | Weak: highest visible interaction burden; experience is initially below the fold. |
| 4. Shortcuts | Describes toggle, Settings, start/stop, and cheat-sheet shortcuts. | Mixed: readable teaching, no practice or success feedback. |
| 5. Preview | Timed, hard-coded Swift interview transcript and answer animation. | Mixed: communicates the concept, but cannot validate the user's setup. |
| 6. Done | Always says “You're all set!”; Start Using finally applies profile and marks completion. | Weak: readiness is unverified and the commit point comes after “Finish Setup.” |

### 1. Permissions

![Permissions](01-permissions.png)

Strengths: explains that macOS names the permission screen recording, separates the two audio sources, and says setup captures no call audio. The permission model refreshes on app activation, routes denied access to Settings, and offers restart guidance instead of claiming access was granted. Preserve those behaviors.

Problems: “Permissions required” and Continue anyway give conflicting signals. Users are asked to trust audio access before seeing a useful result. Skipping is valid for exploration, but the missing requirement disappears from the journey. Improve the heading to “Connect your call audio” and use an explicit secondary “Explore without audio.” Show the exact feature each permission unlocks; do not promise that screen access is audio-only across the entire product.

### 2. Account

No signed-out screenshot: a restored session skipped this step, which is the intended existing behavior. Source: `Sources/MeetingFlow/UI/Onboarding.swift:564`, `Sources/MeetingFlow/UI/Auth/AuthFormCard.swift:53`.

The screen says sign-in is for syncing preferences, but the control bar requires authentication to start a meeting (`UI/Main/ControlBarView.swift:663`). That is a stronger requirement. Also, profile/settings cloud sync has its own entitlement rules; account copy should not imply every signed-in user receives every sync feature. Use “Sign in to use live assistance,” with a separate, clearly labeled sample route. Keep existing provider choices and recovery flows. Do not force an account just to watch a local sample.

### 3. Personalization

![Personalization, top](03-personalize-top.png)

![Personalization, lower area](03-personalize-bottom.png)

The sticky footer explains why Continue is disabled, which is useful. However, the required experience field is below 15 role choices. A role selection did not immediately reveal experience in the captured interaction; manual scrolling did. There are nested scroll containers in source, increasing navigation complexity. The setup also assumes a role/experience frame before asking whether this is an interview or an everyday meeting.

Use one compact form: intended use, meeting language, reply language. Make role an optional searchable field and experience an optional menu, conditionally emphasized for interviews. Move CV, detailed context, answer style, and other profile tuning after the sample or into the existing preflight. Reuse the existing settings language catalog and capability rules: onboarding exposes only eight reply languages and seven audio choices, while Settings uses `SupportedLanguage` and engine-aware support notes. Bengali, for example, exists in the broader language model but is absent here. Avoid adding languages through another hard-coded mapping.

### 4. Shortcuts

![Shortcut teaching](04-shortcuts.png)

The primary shortcut is visually clear and the screen provides several useful tips. But reading four shortcuts is not learning one. Fold toggle teaching into the sample: “Press Option Space to hide and show your assistant,” then acknowledge the action. Include a visible click alternative and let users skip practice. Read the actual configured shortcut from the catalog; the Mac hero currently hard-codes Option Space while another preview line uses the catalog. Treat screen-share exclusion as a feature whose platform behavior needs verification, not as something this review verified.

### 5. Preview

![Simulated preview](05-preview.png)

The preview is a deterministic animation, despite the source section calling it interactive. It does not call the AI, check devices, detect speech, or prove that capture works. A Product Manager sees the same Swift/iOS answer as a Software Engineer, and the answer includes ungrounded personal experience. It is also very small: preview labels are roughly 9–10 logical points.

Move a useful, clearly labeled sample earlier. Offer an interview and meeting example. Use neutral answer guidance instead of invented personal achievements. Keep the answer as the main visual object, with one small question above it. Later offer a separate audio check, clearly identifying live input, transcript, and failures. A recorded/local sample must never display a state that suggests the app is actually listening.

### 6. Completion

![Completion despite missing audio permissions](06-done.png)

Observed: “You're all set!” appears after both permissions were skipped. Source confirms it does not depend on auth or device readiness. The earlier Finish Setup button only advances to this screen; the real persistence occurs when Start Using is pressed.

Replace this with a launchpad that says either “Ready for a call” or “A few things left.” Separate the wizard's completion from live readiness. Keep unfinished items visible and actionable. Start a real meeting only after the existing preflight and permission checks succeed. Exploration should remain available without making a readiness claim.

## Logic findings to fix before polishing

### High: dismissal can mark incomplete work as complete

Mac `Core/App/AppDelegate.swift:737` marks onboarding complete whenever its window closes while authenticated. Personalization is applied only in the Done action (`UI/Onboarding.swift:323`). A signed-in user can select preferences, close the window, and suppress onboarding on future launches without applying those preferences to the active profile. The Windows close handler has a similar authenticated-dismissal path (`windows/MeetingFlow.WinUI/App.cs:485`).

Recommendation: save a draft per step, distinguish explicit exploration from completion, and commit profile changes at a named transition. Closing a window should preserve progress; it should not imply readiness.

### High: deferred metadata sync reads fields after they are cleared

Mac calls `syncOnboardingPreferences()`, then immediately clears role/custom role/experience. The Task builds its metadata dictionary later by reading those AppStorage properties (`UI/Onboarding.swift:333`, `:374`, `:395`). That creates a clear ordering hazard: the task can read cleared values. Independently, the metadata uses `targetRole` and never resolves the custom Other role.

Recommendation: construct an immutable, trimmed preference snapshot before starting asynchronous work. Use the same resolved role for the local profile and any intended remote representation. Preserve local success when the network fails and retain a pending sync status if retry is required. Do not describe metadata writes as proof of full profile sync. This finding is from source; no live backend write was performed to reproduce it.

### Medium: progress persistence is inconsistent

On Mac, the current step is only view state; some answers are AppStorage drafts; the active profile is saved only at the last action. A restart returns to permissions even if several screens were completed. Windows role/experience live only in the window's state and language boxes begin at English, so closing/restarting loses those drafts. Mac's restart message promises saved choices but does not restore the user's position.

Recommendation: a versioned draft with current step, intent, normalized answers, and completion state. Resume at the earliest relevant unfinished step. Always refresh permission and auth facts; never restore a stale “granted” value as truth.

### Medium: validation and platform behavior drift

Mac accepts whitespace in Other because it tests `isEmpty`, then trims before applying and silently leaves the old role. Windows correctly uses `IsNullOrWhiteSpace`. Mac onboarding also uses separate language lists/mappings from Settings. Windows marks system audio available without a loopback test, and its denied microphone path offers Try again rather than the explicit Settings recovery used on Mac. Mac sign-in has a 1.5-second confirmation; Windows advances immediately. These are source differences, not a native Windows test result.

Recommendation: define shared transition and normalization rules with platform adapters for actual permissions. Standardize outcomes rather than demanding identical OS-specific permission screens.

### Medium: readiness is only a wizard flag

`LaunchRouting.swift:45` immediately opens the main app once onboardingComplete is true. For unfinished setup it can also infer completion from authentication plus permissions, bypassing personalization and teaching. This may be appropriate for returning users, but it confirms the flag does not mean the user learned the product or completed a successful meeting.

Recommendation: distinguish `setupProgress`, `explorationSeen`, and derived `liveReadiness`. Re-evaluate readiness when permissions, auth, devices, or network state change. Never make a past completion flag stand in for present capability.

## Proposed journey

### Reuse the readiness logic that already exists

There is already a useful local preflight in `Services/Preflight/InterviewPreflight.swift`, displayed by `UI/Components/InterviewPreflightView.swift`. The control-bar start path is: authentication check → preflight popover → explicit Start Meeting → pipeline permission checks → capture/transcription. The preflight distinguishes Ready, Limited, and Needs attention for microphone, speaker audio, transcription/model, network, AI access, and optional screen context. It reads local/current service state; it does not test the provider or open audio streams.

The onboarding currently fails to carry that information into its final screen. Reuse that service for the new launchpad, rather than inventing a second independent checklist. Extend it only for deliberately initiated input-signal tests, and label permission checks versus tested audio separately. The current popover still allows Start Meeting with Needs attention; the pipeline then refuses missing screen/microphone access. Improve those concrete blocker actions while retaining intentional limited starts.

Credit availability is different from audio readiness: the existing pipeline supports captions with an AI limitation warning when credits are unavailable. Preserve that distinction. Do not introduce a blanket payment wall for starting captions, and do not show “AI ready” just because the user signed in. The visual checklist concept illustrates account/audio setup; implementation must also derive any network, model, and AI-access messages from the real preflight.

1. **See value.** Choose Interview practice or Everyday meetings and try one local sample. No permission or signup requirement for that sample. Clearly label it simulated.
2. **Make it relevant.** Pick supported audio/reply languages, optionally add role and experience, and see the sample change. Save the draft immediately. Avoid the role-chip wall.
3. **Get ready for a real call.** A compact checklist handles sign-in and OS-specific audio access, then optionally verifies microphone and speaker input. Offer guided recovery and resume after restart. Show any real download/setup progress if a required model is not ready.
4. **Enter the app through an honest launchpad.** Ready users can open the existing meeting preflight; unfinished users can continue exploring or resolve the remaining item. Teach one shortcut in the sample, with a mouse alternative.

The first three stages form the guided setup. The launchpad replaces the ceremonial Done screen. A signed-in returning user should skip already satisfied tasks without losing the ability to revisit the sample.

## Suggested state contract

| Concern | Proposed rule |
| --- | --- |
| Draft | Versioned local intent/preferences/current step; trim and validate before saving. |
| Completion | Explicit completion or explicit exploration decision, recorded separately. |
| Auth | Signed out, restoring, signed in, failed; callbacks may advance only the visible account task. |
| Permission | Unknown, requesting, granted, denied, restricted, Settings needed, restart needed. Query the OS on return. |
| Audio verification | Untested, testing, passed, failed. Permission granted is not an input-signal test. |
| Sample | Local prerecorded content, visibly labeled; no implication of live capture or paid AI use. |
| Profile commit | Apply one immutable normalized snapshot at a named transition, independent of window dismissal. |
| Sync | Only attempt supported/entitled sync, and surface pending/failure without losing the local profile. |
| Live start | Derive eligibility from current requirements; keep the existing preflight and actual pipeline gates. |

## Accessibility and visual direction

Preserve the familiar near-black base, orange primary action, clear white headings, and reduced-motion handling already present in much of the flow. Improve body text to 14–16 logical points, reduce translucent gray for instructions, and show named progress such as “Make it yours · 2 of 3.” Use one scrolling region, keep required actions visible, and announce validation and permission status changes.

Mac role pills change color but do not expose an explicit selected accessibility trait in their source. Step dots likewise have no textual progress semantics. Add radio-group/selected semantics, an accessible step label, predictable keyboard focus, and a visible focus ring. The captured AX tree also groups several adjacent texts in ways that warrant a VoiceOver reading-order test. Contrast, complete keyboard operation, VoiceOver announcements, large-text/reflow, and reduced-motion behavior were not comprehensively tested; screenshots cannot establish compliance.

## Priority and validation plan

**First: correctness.** Fix close/commit semantics, async snapshotting, whitespace validation, and resumable drafts. Replace unconditional success wording. Add targeted cases for closing at every stage, restart after permission changes, Other with whitespace, failed sync, delayed auth callbacks, and authenticated Back navigation. The current Mac auth policy can immediately advance away from Account again when navigating back from Personalize; skip already-complete steps in the Back calculation deliberately.

**Second: activation.** Bring a labeled sample forward, make personalization optional, collapse teaching into practice, and add the readiness launchpad. Share language and shortcut catalogs with Settings.

**Third: measure.** Instrument step shown/completed/deferred, permission outcome, resume, sample completion, first live start outcome, and first useful answer. Collect timings and coarse categories, not transcript text, role text, or other unnecessary personal data. Evaluate first successful interaction and successful meeting starts, not merely wizard completion. Establish a baseline before setting numerical uplift targets.

Existing tests cover several valuable seams: `OnboardingPermissionTests.swift` checks denied/restricted access and restart recovery, `OnboardingFlowTests.swift` checks account-step advancement, and `LaunchRoutingTests.swift` checks session restore and gate ownership. Windows `OnboardingFlowTests.cs` checks navigation and whitespace validation. These do not establish close/commit correctness, metadata snapshot correctness, visual accessibility, or live capture readiness.

## Visual redesign brief

Three independent Image Gen concepts use the captured app screens as real visual references. They preserve Meeting Flow's dark/orange language while exploring different hierarchy: Practice First, Focused Personalization, and Readiness Launchpad. They are concept images, not implemented screens. New sample selection, checklist, verification, and persistence behaviors require implementation. Generation prompts are saved beside this report for reproducibility.

## Repository check scope

No application code was edited, and no commit or deployment was made. The repository-wide CodeScene safeguard was run and reported failures in existing modified Rust files (`context_manager/tests.rs`, `adaptive_response_policy.rs`, and `context_manager/context_system.rs`). Those modifications were present before this review and were left untouched. This is not a passing repository-wide code-health result; the deliverables here are documentation, captured evidence, and generated concepts.

## Generated concepts

Displayed in this order in the chat. Each is an independent concept, and the screens may also be combined into one proposed journey after review. Their large desktop presentation is an exploration canvas, not a requirement to ship a 1440-pixel-wide wizard. Brand marks in the generated concepts are illustrative; implementation should reuse the real app asset.

![Concept 1](concept-01.png)

![Concept 2](concept-02.png)

![Concept 3](concept-03.png)
