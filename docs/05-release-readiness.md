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
- [x] Whole Swift suite runs unfiltered and green (`make test`)
- [x] Context QA probes green (`make test-probes`)
- [x] Prompt goldens agree across the Rust and Swift harnesses
- [x] Supabase migrations applied in production (verified 2026-08-26)
- [x] All edge functions deployed, including `admin-users` (2026-08-26)
- [x] Admin RPCs verified to reject non-admin callers
- [ ] Windows build/test on Windows with .NET 10
- [ ] C# bindings regenerated (`sync-rust-core.ps1`) so `ExtractLiveFacts` is callable
- [ ] Supabase leaked-password protection enabled
- [ ] Graded model QA run against the production model (`--model deepseek-v4-flash --repeat 3`)
- [ ] Signed Developer ID distribution artifact notarized and stapled
- [ ] Real Zoom/Meet/Teams dual-speaker acceptance matrix completed

See [Testing and QA](06-testing-and-qa.md) for what each gate runs, and
[the latest QA findings](archive/2026-08-26-qa-findings.md) for the last full pass.

## Acceptance matrix

For each supported call app, test headphones and speakers, quiet and noisy rooms, local interruption during remote speech, short acknowledgements, non-English speech, network loss, provider failure, and permission denial. Record transcript word error rate, speaker-attribution error rate, end-of-turn latency, AI TTFT, empty-response rate, and correction/recovery rate.

Named diarization of multiple remote participants is a separate release capability. It requires a diarization provider, finalized speaker segments, participant identity mapping, and explicit consent/retention controls.
