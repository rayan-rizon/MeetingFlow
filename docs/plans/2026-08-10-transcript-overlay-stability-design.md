# Transcript and Overlay Stability Design

## Outcome

Meeting Flow must keep audio-source ownership stable from the first partial transcript through final history commit. Remote/system audio belongs to the speaker lane; microphone audio belongs to the candidate lane only when the microphone is clearly dominant or no system-audio evidence exists. A bounded reconciliation wait may end, but it must never silently default unresolved speaker bleed-through to the candidate.

## State and data flow

Each audio source owns its turn assembly, final-transcription tasks, partial text, and commit timer. While a microphone final overlaps active or pending system speech, candidate attribution is marked pending and its live bubble is suppressed. If the system result remains unresolved at the timeout, the microphone transcript becomes an interviewer fallback unless the local mic is clearly dominant. Later system finals are handled by the existing cross-source de-duplication and history repair.

The live-to-history UI handoff is explicit: committed live text remains available briefly, the history event is published, and the live presentation disappears only after history contains the matching text. Live STT text updates in place without word-reveal animation, so recognizer revisions do not remount a zero-word view.

## Overlay interaction model

The control bar groups the primary meeting action first, session and overlay actions second, and profile/settings utilities last. Visible labels are short and tooltips carry keyboard detail. Hover motion is restrained so controls stay spatially stable. The overlay preserves user-resized widths from 680–1200 points and defaults to 820 points, which gives transcript and response columns usable reading width.

## Verification

Regression coverage must prove attribution timeout behavior, clearly dominant microphone bypass, candidate and speaker live-to-history handoff, and duplicate suppression. Release verification includes focused STT tests, the complete deterministic Swift suite, Rust tests, a release build, live microphone/system-audio smoke tests, and visual inspection of the compact and expanded overlays.
