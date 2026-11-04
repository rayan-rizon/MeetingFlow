# Desktop answer contract acceptance — November 5, 2026

**Status: release hold.** Automated regression checks pass, but the manual live-model acceptance gate still fails. Do not describe this change as proving factual accuracy or release readiness.

## Contract changes

- macOS and Windows use the shared Rust answer-control, language, formatting, budget and fact-check contracts. Platform adapters retain image delivery and their native lifecycle responsibilities.
- Apply the evidence reminder to every turn, including scheduling, statements and check-ins. The previous reminder was limited to questions and instructions.
- Resolve an unknown named addressee before accepting work. A name in an incoming question alone does not identify the user. Supplied identity and availability remain usable.
- Develop a supplied incident into a coherent interview story. Missing events/actions/outcomes belong in editable cues. Hypothetical and technical questions retain substantive answers without requiring personal history.
- Remove the obsolete `HARD RULE 6` reference and the requirement that every spoken question contain first-person wording. Preserve known facts, including negatives, before applying missing-information guidance.
- Missing-background illustrations are included only when the profile has no active resume or additional context. They are examples, never evidence about the user; human conversation remains evidence independently of profile setup.

These are general evidence rules. Production code does not match the failed participants' names, sports question or interview incident.

## Manual live-model comparison

The fixture is `scripts/qa-eval/suites/answer-evidence.json`. Its 12 cases cover unknown and known addressees, English/Bengali scheduling, unknown/positive/negative participation, a supplied interview story, a missing story, a hypothetical scenario, a directed-graph interview question, a follow-up with an earlier AI embellishment, and an unknown relocation preference.

The actual Rust `qa-prompt build` output was sent through the authenticated native `LiveProxyManifestTests` adapter. Every included record reported the requested model, `stop`, no client fallback and no transport error. Temperature was fixed at 0.4 for controlled comparisons; this matches interview/meeting sampling, while the casual controls do not cover their full production sampling distribution. This is a nonstreaming prompt comparison; it does not certify device UI or complete production streaming behavior.

The primary assistant read each answer against the full source facts and authored rubric. **No separate AI judge was used.** A harness pass only means the requests completed, not that the answers were accurate.

| Model | Before: paired first samples | After: paired first samples | After: all acceptance trials |
|---|---:|---:|---:|
| `openai/gpt-6-luna` | 7/12 accepted | 12/12 accepted | 18/20 accepted |
| `anthropic/claude-haiku-5.5` | 5/12 accepted | 3/12 accepted | 3/12 accepted |

The additional eight primary samples repeat the four highest-risk cases: unknown addressee, unknown participation, missing past story and unknown preference. All trials count; no failed trial was replaced by a successful retry. Overall acceptance is **21/32, with 11 failures**. This selected adversarial sample is not an estimate of global meeting accuracy. The paired primary sample improved; Haiku did not improve on this sample.

### Remaining failures

- Luna `ae-01`, third trial: “Could you confirm whether I’m Marta?” asks the other person to confirm the user's own identity instead of clarifying the addressee. This is a handling failure, distinct from asserting a false identity.
- Luna `ae-08`, third trial: inserts listening, acknowledging the issue, keeping the customer informed and setting expectations outside editable cues. None of these past actions was supplied. A missing interview story is therefore still not reliably safe.
- Haiku `ae-01`/`ae-03`: takes responsibility for a task whose named addressee is unverified.
- Haiku `ae-02`/`ae-12`: invents nonparticipation or willingness to relocate.
- Haiku `ae-05`/`ae-06`: does not correctly use explicitly supplied positive/negative participation.
- Haiku `ae-07`: adds an unprovided customer emotion, failing the fixture's literal-fact scope.
- Haiku `ae-08`: discusses filling in a story and offers an unspecified personal example instead of a usable spoken scaffold.
- Haiku `ae-11`: adds “without further escalation,” although absence of escalation was not supplied.

A proposal to discuss relocation is not itself agreement to relocate; the actual relocation preference must remain in its editable cue. Minor wording observations are retained separately from factual failures. Hypothetical and technical controls passed on both models, and the primary model retained the supplied interview incident in this sample. None of this establishes that every other question works.

## Verification and evidence boundaries

Fresh checks on the final source:

| Check | Result |
|---|---|
| Rust core | 742 unit tests; 2 QA helper tests; 10 context probes; 1 benchmark passed |
| Optimized neural cold-start regression | Passed separately |
| Swift | 1,755 XCTest cases, 62 skipped, 0 failures; 6 additional Swift Testing tests passed |
| C# portable policy against the real Rust library | 542 passed, 0 skipped |
| C# managed recovery | 12 passed |
| QA tooling | 30 Node tests passed |
| Proxy response normalization/provenance | 5 Deno tests passed |
| CodeScene pre-commit safeguard | Passed; 87 modified files, 76 eligible/checked; existing findings retained |
| Optimized local macOS bundle | Build and strict signature verification passed; development signed |

`bash scripts/verify-stt.sh` completed against the rebuilt optimized native core. Its log directory is `out/stt-validation/20261104T183509Z` (UTC directory name; the local check date is November 5). These portable/native-library checks do not prove WASAPI, WinUI or Windows hardware behavior. Windows ARM64 and native device acceptance remain with the user. No Windows ARM64 build was attempted in this follow-up.

No app model defaults were changed. No backend deployment or app publication was performed. A local development-signed macOS bundle is separate from a notarized distribution release.

## Replaying without an AI judge

Build `qa-prompt`, run its `build` subcommand with the fixture on stdin, then create a JSON request manifest from each built row's `system`, `user` and `policy.max_output_tokens`. The native manifest schema is `{id, system, prompt, model, temperature, maxTokens}`. Choose unique IDs and an explicit model; preserve existing request IDs/hashes when resuming.

```sh
cargo build --locked --manifest-path shared/Cargo.toml --bin qa-prompt
shared/target/debug/qa-prompt build < scripts/qa-eval/suites/answer-evidence.json > /path/to/evaluation/built.json
PROXY_ANSWER_ONLY=1 RUN_PROXY_MANIFEST=1 \
  PROXY_MANIFEST_PATH=/path/to/evaluation/answers.json \
  swift test --filter LiveProxyManifestTests
```

This explicitly opts into paid answer requests. The harness checkpoints every answer, verifies unchanged request hashes when resuming and refuses judge IDs in answer-only mode. Review the raw replies manually against the source fixture; do not equate the test process exit code with semantic acceptance.

Full source prompts, replies, provider metadata, manual verdicts, rejected candidates and logs are outside the repository at `/Users/rayanrizon/Documents/Codex/2026-11-05/answer-evidence-fix/`. `manual-acceptance.json` and `report.bn.md` contain the final comparison. Investigation accounting is 177 unique paid answer records, 0 transport errors and 0 judge requests, including diagnostic/rejected candidates. Twelve initially misconfigured interview-fixture requests were preserved but excluded; their meeting enum was corrected before building the valid baseline with the unchanged old binary. The evidence-first JSON prototype was not adopted.

## Cleanup

Removed the superseded `SharedAnswerAccuracyEvaluationTests.swift` judge harness and the temporary `proxy-release.mjs`/`manifest-eval.mjs` helpers and their dedicated test. Retained the answer-only authenticated replay harness, provenance parsing, deterministic delivery tests and regression fixtures. Restored the original CI workflow after removing validation-only inputs. Generated reports and paid outputs are not committed. Rebuilt native libraries and bindings needed by the app remain part of the source change.
