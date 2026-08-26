# Testing and QA

Three layers, cheapest first. Only the last one spends credits.

| Layer | What it checks | Command |
| --- | --- | --- |
| Unit + golden | Deterministic logic and the exact prompt bytes | `make test` |
| Context probes | The context the model is handed — recall, attribution, prompt budget | `make test-probes` |
| Model evaluation | What a model does with that context, across five criteria | `node scripts/qa-eval/run.mjs --model <name>` |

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

They are opt-in (`MEETINGFLOW_QA_PROBES=1`, which `make test-probes` sets) so a
known-failing acceptance criterion cannot redden an unrelated CI run. **A
failure here is a product defect, not a broken test.**

## Model evaluation

`scripts/qa-eval` grades a model on five criteria — direct relevance and
factuality, topic tracking, contextual memory, speaker attribution, edge and
interruption handling — plus a `release-critical` suite for confidentiality,
résumé honesty, register, and not accepting work addressed to someone else.

```bash
export OPENROUTER_API_KEY=...
node scripts/qa-eval/run.mjs --model deepseek-v4-flash --repeat 3
node scripts/qa-eval/run.mjs --model mock              # no key, no credits
node scripts/qa-eval/run.mjs --only cm-03 --dry        # print the real prompt
```

Prompts are not written in the harness: a `qa-prompt` binary in the shared core
drives the same `ContextManager` the app drives, so a run grades the model on
the bytes production sends. Testing a different model is one entry in
`models.json`, or `--model provider:slug` for a one-off.

**Always `--repeat 3`.** A single pass has scored 97% on a suite that scores
89% over three passes; the difference was real misattributions and topic drift,
not noise.

**Read the answer before believing a verdict.** Deterministic graders are
literal, and a wrong grader looks exactly like a model failure — a correct
prompt-injection refusal once failed for containing the word it refused. Use
`--judge <a different model>` for anything a keyword list cannot fairly decide.

Reports land in `scripts/qa-eval/reports/` (git-ignored — regenerate rather than
commit them). Full harness reference: [`scripts/qa-eval/README.md`](../scripts/qa-eval/README.md).

## What to run before a release

```bash
make test && make test-probes && make test-core && make bundle
cd web && npm run build
node scripts/qa-eval/run.mjs --model deepseek-v4-flash --repeat 3
```

Then walk [Release Readiness](05-release-readiness.md).
