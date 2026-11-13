# STT regression contract

This is the maintenance gate for the working November 3, 2026 transcript path.
It records behavior to preserve, not a promise of universal ASR accuracy.
The commit containing this document is discoverable with:

```sh
git log -1 --format='%h %s' -- docs/qa/stt-regression-contract.md
bash scripts/verify-stt.sh
```

The script also runs an isolated optimized-core neural cold-start regression;
debug inference may correctly fail open within its processing budget.

Run the script after changing capture, resampling, routing, VAD, streaming,
attribution, turn commit, transcript UI, generated bindings, or native libraries.
It stops at the first failed gate and writes logs under ignored
`out/stt-validation/`. Physical recordings and generated reports are not source
fixtures: keep them out of Git. Keep actual regression tests and model licenses.

## Behavior both desktop platforms must preserve

1. **Source identity:** system playback belongs to Speaker; microphone speech
   belongs to You. Provider diarization must not relabel a separately captured
   candidate. Use audio interval and actual echo evidence, not loudness alone.
2. **Continuous streaming:** send quiet candidate overlap and silence to live
   recognizers. An energy gate must not remove candidate audio before recognition.
3. **Caption continuity:** attribution pending or a missing remote reference is
   not new evidence against already accepted candidate words. Keep those words
   through finalization. Actual speaker matches or echo-only evidence can still
   retract an echo. An attribution-held cloud final must not publish an empty
   live update while its confirmed text remains open.
4. **Exactly one final:** commit once, then retire the corresponding live draft.
   Do not deduplicate legitimate repeated replies merely because their text is
   identical. Do not require a second utterance to release the first.
5. **Detector versus recognizer:** detector-only noise cannot keep a completed
   microphone answer open indefinitely. New recognized continuation and pending
   final jobs still defer commit. Streaming provider turn end owns its lane;
   local VAD cannot reopen that final during attribution.
6. **Bounded attribution:** a finished speaker burst does not overlap every later
   reply. A batch final whose own audio was entirely clear of playback does not
   wait for later speaker activity. Mixed echo/own speech still needs judgement.
7. **Long scenarios:** preserve confirmed heads plus the live tail, apply final
   jobs in capture order, and retain preceding speaker context when the candidate
   interrupts. Finishing one lane must not erase the other lane's scenario.
8. **Audio integrity:** arbitrary callback sizes preserve samples and sample
   clock; native render references reach the echo worker before STT batching.
   Reset on pause/reconfiguration; missing reference or missed processing
   deadlines fail open to original microphone samples. Speaker audio is unchanged.
   Room-echo and own-voice evidence is read from the **raw** microphone level;
   VAD, drafts and recognizers get the echo-cancelled samples.

Do not replace these rules with keyword exceptions, a longer blanket hold timer,
or an extra LLM transcript-cleanup request.

## Tests and corresponding production seams

| Contract | macOS | Windows / shared |
| --- | --- | --- |
| Live draft survives reference gap; actual echo retracts | `DoubleTalkReliabilityTests`, actual `TranscriptPanelView.candidateSuppressed` | `LiveTranscriptLaneTests`, `SttFinalizationRegressionTests`; `CommitFluxTurn` publishes remaining confirmed text |
| Completed answer commits without another utterance | `DoubleTalkReliabilityTests`, `EchoOnlyTurnTests`, `TurnFinalization` | `TurnFinalization.RequestCommit`, `SttFinalizationRegressionTests`; pipeline supplies detector-only evidence |
| Old speaker burst no longer overlaps new reply | `AttributionArbiterTests` | `SpeakerAttributionPolicy.SpeakerBurstOverlapsMicrophone` and regression cases |
| Quiet overlap / source identity / echo | STT hardening and double-talk tests | `SpeakerAttributionPolicyTests`, `SpeakerEchoAttributionTests`, `EchoOwnVoiceTests`, shared turn admission tests |
| Samples, timestamps, early reference | `SystemAudioResamplingTests`, `AudioChunkTimingTests`, `AcousticEchoFrontEndTests` | `StreamingResamplerTests`, `AudioCaptureTimingTests`, `MeetingEchoFrontEndTests`, Rust acoustic/resampler suites |
| Native loading / recovery | bundled Swift FFI | portable C# tests call actual Rust FFI; `MeetingFlow.RecoveryTests` tests recovery boundaries |

The finalization extraction adds a shared timeline fixture, reset-safe queued
jobs and an attribution hold that retains confirmed text without drain/restore.
See [turn-finalization-contract.md](turn-finalization-contract.md). The historical
verification counts below describe the earlier maintenance baseline.

Windows uses the same Rust echo/resampling core and generated binding API as
macOS, with native OS capture and UI adapters. Identical source files, devices,
recognizers and latency are not implied. Windows native build and integration
tests run in `.github/workflows/ci.yml`, including the portable policy suite.
That workflow is currently manual (`workflow_dispatch`), not an automatic push
gate. Run it on Windows before a Windows release. A green portable suite on Mac
does not prove WASAPI, WinUI, hardware timing, or Windows model installation.

## Required short app acceptance test

Use English first. Record expected candidate words independently of ASR.
Use a fresh session/process when switching cloud engines so old sockets/finals
cannot contaminate results. Keep AI replies on request to avoid unrelated costs.

- Remote-only playback: candidate side must contain no speaker echo.
- Speak once during playback, then once after playback. Each answer must appear
  on You, survive finalization, and commit without needing another utterance.
- Repeat the same reply deliberately after a pause: retain both separate turns.
- Watch the end of every visible draft through its final: no blank-then-return,
  no persistent live-plus-final duplicate, no source swap.
- Read a longer scenario, interrupt briefly, then ask a scenario-based question:
  preserve the scenario and separate candidate answer in conversation history.
- Check local, Smart Saver, Flux, Soniox, AssemblyAI English/Universal and Nova.
  A run with no visible draft cannot certify live-draft continuity. An unsettled,
  disconnected or timed-out run is not a pass. Separate first-caption delay from
  a visible caption disappearing.
- For release, also check real speakers/headphones, quiet double-talk,
  pause/resume and device changes on both operating systems.

## Evidence boundary and development preview

Final unattended validation on November 3, 2026 ran the complete script:

| Gate | Result |
| --- | --- |
| Swift XCTest | 1691 executed, 56 skipped, 0 failures; 6 additional Swift Testing tests passed |
| Rust | 716 unit tests, 10 context probes, 1 benchmark test passed |
| Windows portable policy / actual native FFI | 465 passed, 0 skipped |
| Windows managed recovery | 7 passed |
| macOS bundle | `make bundle` passed |
| CodeScene | Task-scoped handwritten-source safeguard passed; full dirty-workspace request timed out |

The recovery project needed its real AppConfig dependency and logger substitute
updated. The portable suite needed its native resolver installed at module load,
before parallel classes touch FFI. Earlier loader/dependency failures were not
counted as product passes. Debug-core deadline failures were followed by a full
pass with the optimized native core; use the script's Release core for FFI checks.
The native WinUI build attempted on Mac stopped at the Windows XAML compiler;
this is not a successful Windows build. Run native CI before releasing Windows.

The November 3 macOS physical-recording replays reproduced a 0.42s pre-final
candidate blank in Flux before the continuity fix. Corrected Flux, Soniox,
AssemblyAI Universal and Nova retained accepted live words through finalization;
all five cloud engines retained the candidate final once on the correct source.
AssemblyAI English produced no accepted live draft in that run: continuity is
unproven there. The user subsequently confirmed the app was working.

The follow-up Windows fixes cover final-held live text, provider/VAD ownership,
detector-only commit, and ended-speaker-burst overlap. Native Windows device
acceptance is still required; do not label it physically verified from Mac tests.

Neural echo cancellation is **on by default for cloud streaming microphone lanes
that hear captured playback**, macOS and Windows (2026-11-13), and bypassed only
when the OS reports the default output as headphones (Core Audio transport/data
source; Windows endpoint form factor). Unknown output cancels. The mic-level
room-echo judge must never disable it. The on-device Whisper mic path keeps its segment echo trim. AEC3 is
retired: it deleted a candidate sentence talked over a speaker with no echo
present. The evidence is replay-only (scripted voices, a synthetic echo path) plus
one real-loudspeaker run with nobody speaking. Not yet verified: physical
double-talk with a human voice, headsets, device and route changes mid-meeting,
long sessions, and native Windows audio. See
[acoustic-echo-preview.md](acoustic-echo-preview.md) for the policy, overrides,
diagnostics, provenance and replay instructions.

When a regression is reported, first capture the visible draft/final/source
timeline and provider events, reproduce it with a failing test or bounded replay,
then fix the responsible layer. Preserve the failing evidence as well as the
corrected run. Update this document if a contract or verification boundary changes.
