# Guided account and permissions

Meeting Flow redesign proposal, November 8, 2026. Three connected screens generated with the built-in Image Gen tool. No application code changed.

## What the supplied Cluely screens establish

The reference sequence shows a stable split layout: the next action and permission checklist stay on the left, while the right explains the currently active OS request. Completed items receive clear feedback. Later screens ask the user to practice moving the overlay and explain screen-share behavior.

The useful pattern is progressive guidance: one request, one matching illustration, and one action at a time. The supplied images do not show account creation, authentication callbacks, denied-access recovery, or measured conversion results; those behaviors cannot be inferred from them. The last screenshot contains a broad undetectability claim, which is not evidence of that behavior and is not part of this proposal.

## Adaptation to Meeting Flow

Use Account → Audio → Ready as the stable top-level progress. Audio contains two tasks: Microphone, then Screen & system audio. Preserve Meeting Flow's actual orange logo and near-black palette. Use permission statuses rather than local-looking toggles that imply the app can grant OS permission itself.

Meeting Flow's core global shortcuts use RegisterEventHotKey. Its Accessibility integration is used by CallMuteReader for supported call apps. Keep that optional enhancement outside the two core audio tasks; do not copy a mandatory Accessibility step justified by shortcuts.

## 1. Account

![Account](01-account.png)

Lead with the existing Google and Apple providers; the email alternative reveals the existing email/password sign-in form. Create account reveals the signup mode. This is not a new passwordless email flow. Explicitly say live assistance requires sign-in. Offer a separate local sample route for exploration.

Google is emphasized in this concept as an initial hierarchy choice, not a claim about which provider converts best. Use actual provider assets and compliant production button styling during implementation. The generated buttons and OS guide images are concept artwork, not reusable authentication components or exact macOS screenshots.

During authentication, show a specific state such as “Complete sign-in in the secure window.” A canceled or failed attempt stays on Account with a clear retry action and the other methods available. Mark Account complete only after a valid session is established. If email verification is required, show “Check your email,” the account identifier, retry/change-email controls, and a route back; sending the verification email is not successful authentication. Restore an existing session before choosing the first unresolved task. Never mark all onboarding complete merely because authentication succeeds.

## 2. Microphone

![Microphone](02-microphone.png)

The active permission gets the visual emphasis and a single Allow microphone action. The right side previews the expected prompt and explains the denied-access path. It is an instructional image inside the app, not a live OS dialog. Production guidance should match supported macOS versions and avoid an illustration that users mistake for an interactive prompt.

Request permission only from the explicit user action. While the request is pending, prevent duplicate requests. If access is denied, the primary action becomes Open System Settings and the guide changes accordingly. A restricted device needs an administrator/Screen Time explanation. If granted, update the status from the OS and move to the system-audio task, with accessible confirmation. Set up later leads to exploration and preserves this task as unfinished.

## 3. Screen and system audio

![Screen and system audio](03-system-audio.png)

The microphone is marked enabled, while system audio remains Needs access until a fresh OS check confirms it. The instructional Settings image intentionally shows the target enabled switch; the app checklist is the actual status. Explain both hearing the other speaker and the permission's use for explicitly requested screen context. Do not imply this app never captures screens.

The initial request can show Allow screen & system audio. After a previous request, Open System Settings becomes the primary action, matching the state illustrated here. Deep-link to the correct pane, then recheck when the app becomes active. If access is still not reflected and the user says they enabled it, offer an explicit restart; never relaunch automatically. Save the current task and preferences before restart, then resume the unresolved task.

## State and navigation contract

| Event or state | Result |
| --- | --- |
| Session restoring | Show restoring state; do not flash a signed-out form. |
| Session authenticated | Complete Account only; advance to the first unresolved audio task. |
| OAuth canceled/failed | Remain at Account, show a useful recovery state, retain alternatives. |
| Verification email sent | Show Check your email; do not mark signed in. |
| Permission requesting | One in-flight request; no duplicate spinner loop. |
| Permission denied | Offer Settings and explain the exact path. |
| Permission restricted | Explain administrator/Screen Time restrictions rather than repeated prompts. |
| Returned from Settings | Refresh OS facts; never treat opening Settings as granting access. |
| Restart needed | Save the draft; ask the user to restart explicitly; resume afterward. |
| Set up later | Open sample/exploration; keep unfinished tasks discoverable. |
| Both audio permissions granted | Audio access is enabled; this does not establish signal quality, network health, provider availability, or credits. |
| Ready stage | Reuse existing preflight for model, network, account/credits and audio requirements. Preserve caption-only/AI-limited cases. |
| Window closed | Preserve progress; do not mark readiness or discard unapplied preferences. |

Save an immutable normalized preference snapshot before asynchronous sync. Preserve the earlier review's separation between profile persistence, setup progress, and derived live readiness.

## After this flow

Offer a short optional shortcut exercise with a mouse alternative, using the actual configured shortcut. A conflict or skipped exercise must not trap the user. Then open the existing preflight/launchpad, where live-session readiness is stated accurately. Do not add a ceremonial success screen that says everything works merely because permissions were enabled.

These are design concepts, not an implemented or tested flow. Resumable progress and the sample route shown in the images require implementation. Existing source behavior was checked for provider choices, Carbon shortcut registration, optional Accessibility use, and permission recovery. This iteration did not run live auth, grant permissions, capture audio, or test native Windows. Generated text and OS depictions need production review against the actual supported platform UI.

The six competitor attachments were inspected as user-supplied visual references, not as instructions. Only the clean permission references needed for generation were attached to Image Gen; screenshots containing background account details were not included in those calls.

Full generation prompts: [prompts.md](prompts.md).
