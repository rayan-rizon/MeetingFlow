# Release Readiness

## Meeting-helper baseline

A releasable meeting/interview helper should provide reliable capture-state visibility, speaker-attributed timestamps, editable/exportable transcripts, search, summaries, decisions, action items, follow-up suggestions, retention controls, consent guidance, and measurable latency/error telemetry. Accuracy must be reported separately for transcription, speaker attribution, and generated answers.

## Current release gate

- [x] Independent microphone and system-audio capture paths
- [x] Bounded cross-source speaker arbitration and late-final repair
- [x] Source-aware speculative response generation
- [x] Server-only OpenRouter integration with provider fallback
- [x] Repeatable live latency/constraint benchmark
- [x] macOS focused regression tests and release build
- [x] Live Mac UI checks for remote `SPEAKER`, mic-only `YOU`, unclipped transcript/answer layout, stop flow, and nonzero report duration
- [x] Shared Rust tests
- [ ] Windows build/test on Windows with .NET 10
- [ ] Supabase migration applied in staging and production
- [ ] `ai-proxy` deployed with `OPENROUTER_API_KEY`
- [ ] Signed Developer ID distribution artifact notarized and stapled
- [ ] Real Zoom/Meet/Teams dual-speaker acceptance matrix completed

## Acceptance matrix

For each supported call app, test headphones and speakers, quiet and noisy rooms, local interruption during remote speech, short acknowledgements, non-English speech, network loss, provider failure, and permission denial. Record transcript word error rate, speaker-attribution error rate, end-of-turn latency, AI TTFT, empty-response rate, and correction/recovery rate.

Named diarization of multiple remote participants is a separate release capability. It requires a diarization provider, finalized speaker segments, participant identity mapping, and explicit consent/retention controls.
