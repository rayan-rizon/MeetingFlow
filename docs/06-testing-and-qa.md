# Testing and QA

Three layers, cheapest first. Only the last one spends credits.

| Layer | What it checks | Command |
| --- | --- | --- |
| Unit + golden | Deterministic logic and the exact prompt bytes | `make test` |
| Context probes | The context the model is handed — recall, attribution, prompt budget | `make test-probes` |
| Model evaluation | What a model does with that context, across five criteria | `make test-ai-smoke QA_JUDGE=<different-model>` |

## Unit and golden tests

```bash
make test          # whole Swift suite, ~10s; live-API suites skip themselves
make test-core     # shared Rust core
make bundle        # build check
```

`swift test` runs to completion. Suites that call a live provider —
`ContextRelevanceTests`, `SettingsImpactTests`, `AllModelsQualityTests`,
`NaturalnessValidationTests`, `RoleSpecificResponseTests`,
`ComprehensiveAIEvaluationTests` — skip themselves via `LiveAPITestGate` unless
you ask for them:

```bash
RUN_LIVE_API_TESTS=1 make test-context     # spends credits
RUN_RELEASE_AI_EVALUATION=1 make test-release-ai
```

`CoreData: Failed to create NSXPCConnection` lines during a run are sandbox
noise, not failures.

### The prompt golden

`Tests/MeetingFlowTests/Golden/ContextManagerPrompts.golden.txt` holds the
byte-exact system and user prompts for 18 profile/meeting/history combinations.
**Two harnesses share it** — `context_manager::tests::golden_matches` (Rust) and
`ContextManagerGoldenTests` (Swift) — and that is deliberate: the user prompt is
built in Rust, the macOS system instruction is built in Swift, so only the pair
of them proves a prompt change reached users.

Changing a prompt is a five-step sequence, in this order:

```bash
# 1. edit the Rust prompt, and port the identical text to Swift + C#
cd shared && cargo test -p meeting-flow-core          # 2. Rust logic still sound
./shared/build-swift-bindings.sh                       # 3. rebuild bindings FIRST
MEETINGFLOW_REGEN_GOLDEN=1 cargo test -p meeting-flow-core --lib golden_matches
swift test --filter ContextManagerGoldenTests          # 5. Swift must agree
```

Step 3 before step 4 matters: regenerating the golden against stale bindings
re-baselines it on the old binary and the divergence goes unnoticed. See
the [macOS ↔ Windows parity audit](2026-08-26-macos-windows-parity.md) for which copy of a given behaviour is authoritative.

## Context probes

```bash
make test-probes
```

`shared/crates/core/tests/qa_context_probes.rs` asserts the properties the model
cannot compensate for: an opening fact still reachable 300 turns later, the
prompt inside its token budget, both speakers surviving mic-bleed
deduplication, a bare "And?" anchored to the previous answer, and the prompt's
formatting instructions agreeing with the policy the platform is handed.

They use `MEETINGFLOW_QA_PROBES=1`, which `make test-probes` and both AI-related
CI probe steps set explicitly. **A failure here is a product defect, not a
broken test.**

## English-first model evaluation

Run `make test-eval` first. The offline regression suite verifies the graders,
judge schema/error handling, budgets, English settings pair coverage and repeated
reliability reporting. It does not call a model.

The harness adds 30 English settings scenarios with verified pairwise coverage
across meeting modes, tones, lengths and both formatting toggles. Mechanical
passes alone are labelled semantically unverified. Fresh quality evaluations
require a separate judge that receives the real settings, resolved policy and
context. Judge errors and budget exhaustion prevent acceptance.

```bash
make test-ai-smoke QA_JUDGE=claude-haiku-5.5   # up to 36 answer/judge calls
make test-ai-release QA_JUDGE=claude-haiku-5.5 # all cases, three trials
node scripts/qa-eval/run.mjs --replay scripts/qa-eval/reports/<v2-report>.json
```

Replay makes zero model calls and re-grades saved outputs with current code;
it is not a fresh model evaluation. Every run rebuilds the shared prompt binary
incrementally, records input/evaluator provenance, and enforces shared
request/token budgets including judge calls. There are no automatic provider
retries. Review actual answers and calibrate the judge against human labels.
Do not interpret a mechanical pass rate as real-world accuracy.

The opt-in native release matrix separately exercises five primary-model
settings scenarios and one fallback scenario, all in English and on first
attempt. Direct-provider evaluation does not verify audio capture, deployed
proxy integration or native streaming. Continue native/audio replay checks.

See [the harness reference](../scripts/qa-eval/README.md) for caps, replay,
exit statuses, English coverage, artifacts and remaining evaluation limits.

## What to run before a release

```bash
make test-eval && make test && make test-probes && make test-core && make bundle
cd web && npm run build
```

Run the budgeted semantic release gate above and the native release matrix,
then walk [Release Readiness](05-release-readiness.md). A finite passing test
set is evidence about covered cases, not a guarantee of zero model errors.
