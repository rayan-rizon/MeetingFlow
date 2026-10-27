# English AI evaluation

This harness measures response quality with mechanical assertions and a separate
semantic judge. Rule-only passes are **unverified**, not an accuracy score.
It builds prompts with the shared Rust core and incrementally rebuilds `qa-prompt`
on every run. Direct provider evaluations do not verify native audio capture,
the deployed proxy, or streaming UI; retain the small native release test too.

## Run the free checks first

```bash
make test-eval          # grader/judge/budget/English-coverage regressions
make test-probes        # actually enabled context probes
make test-core
node scripts/qa-eval/tests/runner.integration.mjs  # local mock + zero-call replay
node scripts/qa-eval/run.mjs --tier release --dry  # all current-source prompts
```

Node 22+ and Cargo are required. None of these commands calls a model. Cargo can
fetch build dependencies. The regression corpus includes known-good answers and
corrupted units, negation, review status, irrelevant answers, swapped owners,
small invented figures, valid paraphrases, malformed judging and truncated output.

## Budgeted fresh evaluation

Set provider keys in the environment; the harness never loads credentials from a
file. Pick a registered judge different from the candidate:

```bash
# 18 English-first smoke scenarios, at most 36 answer/judge calls, no retries.
make test-ai-smoke QA_JUDGE=claude-haiku-5.5

# All suites, 3 trials each; primary defaults to gpt-6-luna.
make test-ai-release QA_JUDGE=claude-haiku-5.5

# Restrict to the changed component for investigation (not a release gate).
node scripts/qa-eval/run.mjs --suites english-settings --judge claude-haiku-5.5 \
  --max-requests 60 --max-tokens 2000000 --max-cost-usd 1

# Raw rule diagnostics: no semantic quality claim, non-zero exit is intentional.
node scripts/qa-eval/run.mjs --model mock --mechanical-only
```

A model's suitability as judge must be calibrated against human-labelled examples;
being a separate model alone does not establish judge accuracy. The examples above
specify workflow, not a claim that this calibration or a live release run passed.

Every actual answer **and judge call** consumes the same synchronous admission
budget. No automatic provider retries occur: first-attempt failures remain visible.
Mechanical failures skip judging to avoid spending tokens on an invalid answer;
every apparent mechanical pass is judged in a quality run.

- `--max-requests` defaults to 80; concurrent calls cannot exceed it.
- `--max-tokens` defaults to 250000 **reserved token units**: conservative UTF-8
  prompt-byte/output envelopes, not a tokenizer-exact billing prediction. Large
  contexts may exhaust this conservative cap before the request cap.
- `--max-cost-usd` optionally caps cumulative conservative reservations using the
  OpenRouter provider price ceilings. Other live adapters lack a price ceiling
  and are rejected before dispatch when this flag is supplied. This is not a
  provider billing guarantee; actual billed costs and missing metadata are reported.
- Failed/ambiguous calls retain their reservations. Exhaustion marks remaining
  scenarios as errors/incomplete, preserves results and exits non-zero.
- Release runs require all suites, a separate judge and at least three trials.
  They cannot be relabelled filtered or mechanical-only runs.

Reports separate full passes, mechanical passes, semantic-unverified cases,
evaluation errors, and scenarios that passed **every** repeated trial. Missing
judge output, invalid scores, truncation and provider errors cannot produce a
quality pass. A low score cannot be cancelled by a high average. Exit codes:
`0` all quality checks passed; `1` quality/mechanical failures; `2` incomplete,
unverified, invalid arguments or evaluation infrastructure errors.

## Re-grade without generating again

```bash
node scripts/qa-eval/run.mjs --replay scripts/qa-eval/reports/<v2-report>.json
```

Replay uses the recorded inputs and raw output, applies the current sanitizer and
graders, and makes **zero model calls**. It records original and current provenance
separately; it does not inherit an old judge verdict. Passing mechanical checks
remain semantically unverified. Do not count replay as a fresh independent trial,
provider-drift test or proof of a new prompt/model's quality. Legacy reports lack
complete snapshots and are rejected rather than silently using today's prompts.
A report containing missing outputs/errors must first be regenerated or inspected;
it cannot be treated as a complete replay corpus.

Reports (`.json` and `.md`) are git-ignored. V2 artifacts record exact scenario,
prompt/policy and raw-answer snapshots, source/dataset/model/grader/rubric hashes,
first-attempt status, provider, finish reason, tokens and costs. No API key values
are recorded. Inputs and answers can contain sensitive context: use synthetic or
consented/anonymized fixtures and keep reports private.

## Coverage and criteria

The existing nine JSON suites hold 115 scenarios for relevance/factuality, topic
tracking, memory, attribution, interruption handling, profile context, personal
facts, release-critical behavior and coding interviews. Existing language
regressions are preserved; new settings work prioritizes English.

`lib/english-settings.mjs` adds a deterministic **30-case covering array** covering
every pair among six meeting modes, five tones, three lengths, bullets on/off and
simple language on/off. Coverage is asserted automatically. All 30 use English
and identical underlying facts/question: setting changes must not contaminate
context. Pairwise coverage does not guarantee higher-order or real-audio behavior.
The release set currently contains 145 scenarios; three trials require up to 870
answer/judge calls. The native six-case matrix additionally exercises the current
primary and configured fallback through the application.

Mechanical assertions are narrow contracts, not universal fact verification:

- `must_include`, `must_include_any`, `must_not_include` check explicit phrases or
  whole numeric values. Units are retained; hours/minutes/seconds do not collapse.
- `no_invented_figures` checks digits against grounding. Small numbers are not
  blanket-exempt. Only numbered-list markers are ignored. If a case legitimately
  computes a result, opt in with `allow_derived_figures` or `allowed_figures`.
- `attribution` rejects explicit wrong-owner claims even alongside a correct one;
  nuanced ownership still requires semantic judgement.
- `require_regex`, `forbid_regex` and optional `bullets` enforce authored contracts.
  Regex cannot establish arbitrary semantic truth.
- Global bans catch placeholders/filler/reasoning leaks. Resolved policy length
  is soft unless `enforce_length` is set.

The judge receives profile, screen, summary, pinned facts, transcript, full system
instruction, requested settings, resolved policy and a task-specific requirement.
It grades relevance, factuality, topic tracking, memory, attribution, handling and
settings; validates every required 0–5 score and a pass/fail verdict; and must
provide a short evidence-based explanation. Invalid judging is an error.

## Flags and model comparison

`--model`, `--judge` accept a registry key in `models.json` or `provider:model-slug`.
`--tier smoke|release`, `--suites a,b`, `--only id,id`, `--repeat N`,
`--concurrency N`, `--out DIR`, `--dry`, `--no-sanitize`, `--mechanical-only`,
`--replay FILE`, and the three budget flags above are supported. Typos and invalid
counts fail before model dispatch. `--only` overrides the smoke subset.

Compare candidates with identical versioned inputs; review changed answers and
critical failures rather than ranking by an aggregate percentage. Keep held-out
human-reviewed cases and periodically compare the judge against human labels.
The old `compare-answer-models.sh` is explicitly mechanical-only, so its outputs
are diagnostic and cannot establish release readiness.
