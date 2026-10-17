# Smart Saver cleanup and resume verification

Date: 2026-10-17. macOS device test; Windows source and portable tests.

## Scope and cleanup

Committed the previously verified desktop meeting setup, notes, explicit AI replies, speaker labels and transcription fixes in c2364af3 and pushed origin/main. Preserved five unrelated website component changes. Removed 24 superseded intermediate verification screenshots; kept local verification reports and three final screenshots. Ignored out/ so device captures and generated reports are not accidentally published. Build caches and required runtime/model resources were not deleted.

## Resume change

The suspended stream retained 1.5 seconds of audio and blindly replayed all of it. A real prior resume replayed 24,000 samples even though most preceded speech. Both clients now remove only leading digital silence below 0.00001 amplitude, keep 300 ms before the first non-silent sample and preserve every subsequent sample, including internal pauses and the final tail. The threshold is far below speech VAD; quiet speech is tested. The 15-second idle suspension, cloud lanes, authentication and server billing policy are unchanged. This improves the resume payload; it does not establish a general provider latency speedup.

A targeted regression test failed twice against the old whole-buffer behavior, then passed after the change. Tests cover a quiet onset, ordering, later silence, no leading silence, empty input and all-silent input.

## Device observations

Fixed 5.801-second question audio played through QuickTime into system capture; last speech ends at 5.579 seconds. Smart Saver uses local Whisper for microphone and Soniox only for system audio.

First idle-resume playback began 15:19:26.033 UTC. Resume replayed 7,769 samples (0.486 seconds vs old 1.5 seconds, ~68% fewer samples). First live words 15:19:29.065; provider final 15:19:33.039; committed 15:19:33.081 (~1.47 seconds after last speech). One full human entry, no clipped opening or duplicate, AI answer displayed. The answer was cached; this is not uncached AI latency proof. Soniox still recognized thread as threat on the fixture, so broad transcription accuracy is not claimed.

Second idle-resume playback began 15:20:10.255 UTC. Replay was 5,726 samples (0.358 seconds, ~76% fewer samples). First words 15:20:13.083; commit 15:20:17.460 (~1.63 seconds after last speech). Exactly two human entries and two AI assists after two intentional replays. Both questions retained the opening words. A voice label changed across stream reconnects; this is a stream-scoped estimate, not verified identity.

Live billing records showed exactly three system-audio Soniox leases in this test window: initial idle 15 s / 0.6 credits, first resumed lane 23 s / 0.9 credits, second resumed lane 24 s / 1.0 credits. All finalized. No microphone cloud lease. Idle still closed the lane automatically. Billed seconds are server-authoritative elapsed time and may include bounded transport/close timing, not the PCM payload duration.

Full Mac suite: 793 tests, 54 skipped, zero failures; six additional Swift Testing tests passed. Focused buffer/STT/provider suite: 121 passed. Windows portable tests: 122 passed, excluding the 12 native Rust FFI tests whose existing Mac dylib loader limitation was recorded in the prior verification. All 177 Windows app C# files parsed without syntax errors. Signed local app built and ran. git diff --check passed and graphify updated.

The two finalization samples are faster than the previous worst cold-resume sample, but this is not a controlled network benchmark. The demonstrated deterministic improvement is 68–76% less replay audio in these two real resumes, with opening speech preserved; latency remains roughly 2.8–3.0 seconds to first live words, not sub-second.

Paused playback at 15:20:58.412 UTC produced no additional transcript or answer. The session report still contained exactly two questions. Capture was stopped and the original Cloud Quality / Nova-3 preference restored.

## Validation limits

This is a signed local Mac build, not a new public native release. Windows device verification remains required. Provider/network timing varies and this change does not guarantee sub-second captions. Local captures and raw logs remain untracked.
