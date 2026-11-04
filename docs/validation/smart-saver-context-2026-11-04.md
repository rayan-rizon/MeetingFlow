# Smart Saver context gap — 2026-11-04

## Reproduction and fix

An actual `STTService.handleAudioChunk` regression test failed before the fix:
local microphone speech reached its local buffer, yet the Soniox speaker lane
was considered idle. The prior v6 policy consulted microphone speech only when
the microphone itself was a required streaming lane, and the batch microphone
path did not publish activity to the lane set.

The first app setup accidentally remained Cloud Quality after a debug preference
change raced relaunch. Its results are a setup control, not Smart Saver evidence.
The mode was then selected in Settings and the old bundle relaunched without
rebuilding. Proper Smart Saver baseline: local Whisper loaded, only system-audio
Soniox connected, system lane suspended 23.3s into the replay and reopened at
33.6s. The final question became `What would you love the director to fail over?`.
The replay settled; local candidate answer and both repeated replies survived.

The fix records admitted local mic VAD activity without creating a microphone
socket. Only Soniox's existing speaker-context policy consults that activity.
New lane sets clear old speech timestamps. Windows records the same local mic
activity in its tracker, using the same context and silence rules. Existing
microphone-off/mute admission remains before processing. The 15-second idle
threshold and lease-recycle deadlines are unchanged.

Two fresh fixed Smart Saver app replays settled. Both retained the same Soniox
system socket, the exact follow-up `What would you monitor after the failover?`,
the local candidate answer and both deliberately repeated replies. No microphone
Soniox connection was opened. Audio was synthetic, and native Windows device
acceptance was not performed.

## Benchmark gaps addressed

The existing runner could return text after a missing `finished` response and
computed a misleading WER for an empty reference. It now records completion,
phantom-word counts, source hashes, per-fixture summaries and a failing exact-model
gate. External manifests, paired model selection and independent speech windows
make recorded/quiet fixtures usable without changing the script. Dependencies
are pinned; seven offline tests cover actual PCM pacing and verdicts.

Live paired own-answer and echo-only fixtures: eight streams settled over two
repetitions. V5 inserted `Alright.` on both echo-only runs; v6 was empty on both.
Both recognized both candidate answers exactly. A separately attenuated (0.1x)
answer settled with zero word errors on each model: first caption v5 838ms / v6
1142ms; endpoint v5 758ms / v6 755ms. These use energy-estimated speech timing.
Two early quiet-run attempts hit a benchmark argument-passing bug; it was fixed,
covered through the actual pacing seam and rerun. Those attempts are not provider
quality verdicts. Real accents, languages and physical double-talk remain outside
this small corpus; the runner supports those recordings but does not invent them.

## Verification

- Before/after actual mic-chunk test: red, then green.
- Swift: 1728 XCTest executions, 56 skipped, zero failures; six Swift Testing cases.
- Rust: 716 unit tests, ten context probes and one benchmark passed.
- Windows portable policy: 520 passed; recovery: 12 passed.
- Additional checks cover paused/disabled mic, stale session activity, no new mic
  socket, unchanged other-engine idle behavior and suspension after real silence.
- Seven offline benchmark tests passed; live v6 exact-model gate passed.
- macOS bundle built; two native app replays passed. CodeScene safeguard passed;
  benchmark score improved from 7.97 to 8.08. Graph update completed with the
  existing extraction warnings.

Evidence is outside Git:
`/Users/rayanrizon/Documents/Codex/2026-11-04/smart-saver-context/`.
