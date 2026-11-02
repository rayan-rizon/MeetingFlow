# STT review and release plan (2026-11-02)

The review below was written first, with no code changed. The section right
after this one records what was then implemented and how it was verified.

## Implemented and verified (2026-11-02, second pass)

Uncommitted, on top of earlier sessions' uncommitted STT work in the same tree.

| Change | Where | Verified |
|---|---|---|
| A turn left mid-sentence joins across a pause up to 3.0s (finished sentences keep 1.5s). "Unfinished" = no `.?!`, a trailing `,`/`—`/`…`, or a `.` after a dangling word ("…experience with.") | `turn_admission.rs` (`turn_text_is_unfinished`), Windows `TurnContinuationPolicy.cs` | Rust 37/37 turn tests; scoreboard 55/71 → 66/71, paused questions 8/16 → 16/16 |
| Flux turns carry speech timing from word `start`/`end` | `StreamingLaneEngine.swift`, Windows `DeepgramFluxProtocol.cs` | live: Flux pauses now measured (1.92s etc. instead of `-`) |
| The AI waits for 3.0s of speaker quiet before answering an unfinished question; while its rest arrives it waits up to 10s and answers the whole question once. Finished questions unchanged (0.6s grace) | `ContinuationHold.swift`, Windows `TurnContinuationPolicy.HoldDecision` | live with answers on, Soniox/Flux/Nova: fragment never answered alone, whole question first words ~2.0–2.15s after it commits; finished question 1.8–1.9s |
| Candidate row never shows a live mic line that is echo only (cloud lanes) or the echo-only segment in progress (Whisper path) | `STTService+PartialTranscript.swift`, `STTService+Finals.swift` | live: speaker-word flashes on the candidate row 36 → 4 across engines (replays); real laptop speakers: none on Soniox/Flux, 2 brief on Smart Saver (3 before) |
| Whisper path: a segment heard only over the speaker's sound (echo level known before it) is dropped; leading echo before the user's voice is cut from the audio; a leading run of ≥4 speaker words is cut from the text when the segment opened on echo | `STTService+AudioChunks.swift`, `STTService+Finals.swift`, `STTService+TranscriptMatching.swift` | live, laptop-speaker echo, final history: Smart Saver candidate WER 64% → 18%, Local Whisper 61% → 18% (equal to their headphone runs), order correct |
| Headphones vs laptop speakers is judged once per meeting from 3s of the speaker talking: if the mic's level follows the speaker's (correlation ≥ 0.3) the room echoes; if not (headphones) speech under the speaker is always the user's. A level threshold was tried first and failed on real laptop speakers (echo reached the mic at <5% of the tap level and was taken for headphones) | `AttributionArbiter.swift`, Windows `AttributionArbiter.cs` | live headphone replays keep every talk-over; real laptop-speaker test (Smart Saver, Soniox, Flux): no echo committed as "You" |
| AssemblyAI English asks for `format_turns`; only the formatted close ends a turn | relay `assemblyai.ts` | relay tests 69/69; **live only after relay deploy** |
| Soniox relay holds a fragment that ends "with." | relay `soniox.ts` | relay tests; **live only after relay deploy** |
| Batch STT falls back to Nova-3 on 402 | `ai-proxy/stt-routing.ts` | ai-proxy tests 88/88; **live only after ai-proxy deploy** |
| Apple Dictation removed from the picker; saved selections move to Whisper | `AudioModelSettingsView.swift`, `LanguageSupport.swift`, `SettingsResetUtility.swift` | Swift tests |

Test totals after the changes: Swift 1655/0 (55 live suites skipped), Rust
696/0, relay + ai-proxy 157/0, Windows PolicyTests 440/440, Windows
type-check unchanged (796 XAML-only errors, none in changed files).
Live: 7 replay rounds (14 setups each) plus real laptop-speaker runs; speaker
WER unchanged on every engine (Soniox 2%, Flux 4%, AssemblyAI 4%, Nova 6%,
Whisper 11%).

Still open (not fixed here):
- **OpenRouter balance** (batch fallback 402s, seen again during testing) and
  **AssemblyAI account session limit** (`PROVIDER_RATE_LIMITED`, 9–15s
  connects during testing): account actions. Until the AssemblyAI tier is
  raised, offering its two engines risks lost speech under load.
- Relay and ai-proxy changes need deploying (`flux-relay`, `ai-proxy`).
- Cloud lanes with laptop speakers: Soniox still files one garbled echo
  fragment ("One at a time.") as "You"; present before these changes too.
- Whisper path: an attribution hold can still merge two of the user's
  replies into one bubble (seen once in 7 rounds; three lines merged before).
- A thinking pause of 4s+ still splits a question (by design: joins stop at 3s).
- Windows: the Whisper-path segment echo rules are Mac-only; Windows was not
  run on real hardware.
- Whisper `base` on M1 (18% candidate WER on clean speech) — not changed.

## How it was tested

| Check | Result |
|---|---|
| `swift test` (whole suite) | 1629 tests, 0 failures, 55 live suites skipped |
| `cargo test -p meeting-flow-core` | 691 passed, 0 failed |
| Relay + STT routing Deno tests | 93 passed, 0 failed |
| Windows PolicyTests (on this Mac, against the real Rust core) | 421 / 421 |
| Rust turn-accuracy scoreboard (`MEETINGFLOW_ACCURACY=1`) | 55/71 (77%); "unfinished question + thinking pause" 8/16 |
| Live replay battery: 15 runs through the real relay and providers | see below |
| Real acoustic test: `say` through MacBook speakers, built-in mic, Smart Saver + Cloud Soniox | see below |
| Prod `provider_health_events`, last 7 days | see below |
| Provider docs (Soniox, AssemblyAI, Deepgram Flux/Nova, WhisperKit releases) | checked 2026-11-02 |

Replay script (same meeting for every engine): question, answer, a question
with a 2.2 s thinking pause in the middle, answer, a question the candidate
talks over, a short closing line. "Echo" runs copy the speaker audio onto the
mic at 0.25 gain, the way laptop speakers do; "no echo" equals headphones.
Scripts: `scratchpad/replay/run.py`, `score.py` (worth moving into `scripts/`).

## Results per engine (live, English, clean TTS)

Speaker WER is what the AI answers from. "Pause Q" is whether the AI's context
kept the paused question as one turn.

| Engine | Speaker WER | You WER (no echo / echo) | Pause Q | Order | Echo leaks into "You" |
|---|---|---|---|---|---|
| Soniox (Cloud) | **2%** | 4% / 18% | joined (relay hold) | correct | 1 phantom line ("One at a time.") |
| Smart Saver (Soniox + Whisper mic) | **2%** | 18% / **64%** | joined | **wrong with echo** | **echo spliced into the candidate's line, two replies merged** |
| Deepgram Flux | 4% | 0% / 21% | **split** (no pause timing) | correct | speaker's "Go ahead…" duplicated as You |
| Deepgram Nova-3 | 6% (dropped "replica") | 4% / 7% | **split** (2.1 s > 1.5 s rule) | correct | "Time." tail on a You line |
| AssemblyAI Universal-3.6 Pro | 4% | 4% / 4% | joined (context rule) | correct | **none** |
| AssemblyAI Universal-Streaming English | 2% | 7% / 32% | split | correct | echo spliced into a You line |
| Whisper (Local Privacy, model `base`) | 11% | 18% / 61% | joined (batch) | correct | echo spliced |
| Apple Dictation (Local Privacy) | **34%** | 50% / 132% | n/a | **wrong** | heavy; also invents "No" at segment ends |

Talk-over (candidate speaks during the speaker's question): every engine kept
both the speaker's full question and the candidate's line. The speaker lane is
a separate Core Audio tap, so it is not affected by the candidate talking.

Real laptop speakers + built-in mic (Smart Saver and Cloud Soniox, nobody
talking): **no echo was committed as "You"**. On Smart Saver the echo flashed
on the "You" live row for a moment before being hidden. The paused question
split into two turns on Soniox with real playback (the pause there was
slightly longer than the 2.5 s hold).

Prod health, last 7 days:
- Soniox lanes: 1147 ok, 17 closed before ready (1.5%); lane ready avg 2.8 s, p90 5.2 s.
- Nova-3: 153 ok, 5 errors. Flux: 152 ok. AssemblyAI Pro: 4 ok.
- **Batch fallback (MAI-Transcribe 2): 187 ok, 37 `PROVIDER_OUT_OF_CREDIT` (~16%)**,
  recurring in the same hours as successes; a 402 does not fall back to Nova
  (`shouldFallBackToSecondaryModel` only retries 429/5xx). Batch carries the
  meeting start and every lane loss, so these are lost words.

## Is each engine implemented properly?

- **Soniox stt-rt-v5**: current model; key in the subprotocol (required from
  2027-01-15), empty-frame end of stream, `language_hints_strict` exists
  (documented as best effort). Implemented correctly. Best speaker accuracy.
- **AssemblyAI**: `universal-3-6-pro` and `universal-streaming-english` are
  valid model names; temp token flow is correct. Two gaps:
  1. English model is sent without `format_turns=true` (docs default false),
     so its turns have no punctuation or casing — live output confirms. Question
     detection and the "unfinished sentence" logic rely on punctuation.
  2. Drafts use `transcript`, which per the docs holds finalized words only, so
     the live row lags by the words still being decided.
- **Deepgram Flux**: parameters match the docs. Gap: its EndOfTurn carries no
  speech start/end to the app (`audio_window_*` is ignored on purpose), so the
  continuation rule sees `pause=-` and never joins a split question.
  `eot_timeout_ms=1800` forces a turn end at any 1.8 s pause.
- **Deepgram Nova-3**: follows Deepgram's speech_final/UtteranceEnd recipe.
  Gaps: `endpointing=500` ends turns at short pauses; and since 2026-10-23
  `language=multi` is a 55-language model with an optional `language_hint`
  (changelog), while the app still assumes the 10-language set and sends no
  hint on the speaker lane. Not live-tested for non-English. The last turn of
  both Nova runs committed ~8 s late (cause not isolated; may be replay-only).
- **Whisper (WhisperKit 0.17.0)**: works; defaults to `base` on M1 (tier
  "medium"), measured 18% WER on the candidate lane. WhisperKit 1.x exists but
  is a breaking rename (Argmax OSS SDK); not needed for release.
- **Apple Dictation (SFSpeechRecognizer)**: no `addsPunctuation`, 34% speaker
  WER, invented words. Not release quality.
- **Batch STT (MAI-Transcribe 2 via OpenRouter, Nova-3 fallback)**: logic is
  sound, provider account is not (see prod health).
- **Windows**: same relay and engines; policy tests pass; nothing was run on a
  real Windows machine.

## Other findings

- Speaker-lane resampler filters each ~10 ms tap buffer on its own with zero
  padding: ~30 dB artifact SNR vs ~45 dB for a continuous resample, plus a
  ±0.2% speed error for buffer sizes not divisible by 3 (simulated, effect on
  WER not measured).
- The tap captures all system audio except Meeting Flow's own. Any other app's
  sound (video, notification) is transcribed as "Speaker".
- Lane recycle at 90–104 s closes sockets without asking the provider to flush;
  a turn that is still open at the 104 s deadline is not covered by any test.
- No acoustic echo cancellation; echo is handled by text and energy rules. It
  works for echo alone, and fails mostly when the candidate talks during or
  right after echo.

## Plan to release (simple, smallest changes first)

**Blockers**
1. **Batch fallback credit.** Top up / raise the OpenRouter limit, alert on the
   first `PROVIDER_OUT_OF_CREDIT`, and let a 402 fall back to Nova-3 like a 429.
   Done when: 0 out-of-credit events for 48 h.
2. **One rule for paused questions, all engines.** In Rust turn admission: if
   the previous speaker turn does not end a sentence and the next one starts
   within ~3 s, join them. Give Flux turns real timing from their `words`
   start/end so the rule can see the pause. Done when: replay "Pause Q" is
   joined on all 5 cloud engines and the Rust scoreboard split cases pass.
3. **Echo on the Whisper (Smart Saver) mic path.** Apply the cloud lanes' echo
   evidence and reclaim (own-voice check, short garbled-echo drop) to Whisper
   finals. Done when: Smart Saver echo replay has 0 echo words in "You" and
   correct order.
4. **AssemblyAI English: `format_turns=true`.** Done when: its turns end with
   punctuation in replay and latency stays within ~0.3 s of today.
5. **Hide Apple Dictation** from the picker for this release (or set
   `addsPunctuation` and re-measure; SpeechAnalyzer on macOS 26 later).

**Before or right after release**
6. Nova-3 speaker lane: send `language_hint=<picked language>` on `multi`, and
   update the 10-language tables to the docs. Test one accented-English and one
   Bengali clip.
7. Short echo fragments on cloud lanes (Soniox, Flux, Nova, AAI-English): drop
   a ≤3-word mic turn that overlaps speaker sound with no own voice. Consider
   AssemblyAI `voice_focus=near-field` on the mic lane (test first).
8. Whisper on M1: measure `small` vs `base` latency; switch if it fits the
   budget.
9. Investigate the ~8 s Nova last-turn commit.

**Later**
10. Flush before recycle (Soniox empty frame, Deepgram `CloseStream`,
    AssemblyAI `Terminate`) and add a 110 s monologue replay test.
11. Lane start p90 3–5 s is the database (known): compute upgrade.
12. AssemblyAI drafts from `words` including non-final ones.
13. Stateful resampler (AVAudioConverter); per-process tap when a call app is
    detected.
14. Run the replay battery once on Windows.

**Release gate:** rerun the 15-run battery and the real-speaker test. Pass =
speaker WER ≤ 5% on every offered engine, 0 echo lines in "You", paused
question joined, correct order, overlap kept.
