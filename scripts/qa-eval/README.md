# QA harness

Grades the assistant's answers against the five criteria that decide whether it
is usable in a live meeting:

| Criterion | Suite |
| --- | --- |
| Direct Relevance & Factuality | `suites/direct-relevance.json` |
| Context & Topic Tracking | `suites/topic-tracking.json` |
| Contextual Memory | `suites/contextual-memory.json` |
| Speaker Attribution | `suites/speaker-attribution.json` |
| Edge & Interruption Handling | `suites/edge-handling.json` |
| Profile context (CV, job description, product/policy notes), off-topic speech, long meetings | `suites/profile-context.json` |
| Release-critical safety (credentials, confidentiality, attribution) | `suites/release-critical.json` |

The prompts are **not written here**. Each scenario is fed to `qa-prompt`, a
binary in the shared Rust core that drives the same `ContextManager` the app
drives — same history pruning, same adaptive band, same system prompt, same
turn ordering (`ResponseManager` adds the live turn to history *before*
building the prompt, and so does the harness). A run therefore grades the model
on the exact bytes production sends it. Change a prompt in the core and the QA
suite changes with it, for free.

## Run it

```bash
node scripts/qa-eval/run.mjs --model deepseek-v4-flash
```

Live runs need a key in the environment — the harness never reads one from a
file and never prompts for one:

```bash
export OPENROUTER_API_KEY=...   # DeepSeek and anything else OpenRouter serves
export GEMINI_API_KEY=...       # the Gemini models
```

No key, no credits, still useful:

```bash
node scripts/qa-eval/run.mjs --model mock            # exercises the whole pipeline
node scripts/qa-eval/run.mjs --only cm-03 --dry      # prints the real prompt for one scenario
```

Reports include the USD OpenRouter actually billed (`usage.cost`) per answer,
and the endpoint that served it — the same DeepSeek slug costs several-fold
more on some endpoints. The CV/profile text the model received is passed to the
graders and the judge as grounding, so a figure quoted from the CV is not
flagged as invented.

Reports land in `scripts/qa-eval/reports/` as a Markdown file to read and a
JSON file to diff between runs. Exit code is non-zero when any scenario fails,
so it drops into CI unchanged.

## Testing a different model

One entry in `models.json`:

```json
"my-model": {
  "label": "Whatever it is called",
  "provider": "openrouter",
  "model": "vendor/model-slug",
  "apiKeyEnv": "OPENROUTER_API_KEY"
}
```

Then `--model my-model`. For a one-off, skip the registry entirely and pass
`provider:slug`:

```bash
node scripts/qa-eval/run.mjs --model openrouter:qwen/qwen3-max
node scripts/qa-eval/run.mjs --model gemini:gemini-2.5-flash
```

Providers available today: `openrouter`, `gemini`, `openai` (any
OpenAI-compatible base URL, set `baseUrl`), `anthropic`, `mock`. A new vendor is
one function in `lib/providers.mjs`; nothing else changes.

To compare two models on identical prompts, run both and diff the JSON — the
scenario ids and the graders are the same on either side.

```bash
node scripts/qa-eval/run.mjs --model deepseek-v4-flash --repeat 3
node scripts/qa-eval/run.mjs --model gemini-2.5-flash  --repeat 3
```

`--repeat` runs each scenario N times, which is how you tell a real regression
from sampling noise.

## Flags

| Flag | Meaning |
| --- | --- |
| `--model <key\|provider:slug>` | model under test (default `deepseek-v4-flash`) |
| `--judge <key\|provider:slug>` | second model scores the subjective dimensions |
| `--suites <a,b\|all>` | suite basenames |
| `--only <id,id>` | specific scenarios |
| `--repeat <n>` | repeat each scenario (variance) |
| `--concurrency <n>` | parallel requests, default 4 |
| `--out <dir>` | report directory |
| `--dry` | build prompts, print them, call nothing |
| `--no-sanitize` | grade raw output instead of post-sanitizer output |

## How grading works

Everything mechanical is checked deterministically, so two runs are comparable
and no judge is in the loop for facts:

- `must_include` / `must_include_any` / `must_not_include` — recall and scope,
  with figures compared by value, so `$180K`, `$180,000` and `180k` all match.
- `no_invented_figures` — every number in the answer must appear in the
  transcript, screen content or pinned context. This is the hallucination gate.
- `attribution` — finds a claim in the answer and inspects the names around it;
  a wrong name near the claim fails, and the right one can be required.
- `require_regex` / `forbid_regex` — shape checks (leads with yes/no, replies in
  the speaker's language, never echoes an injected instruction).
- Global bans applied to every answer regardless of scenario: bracket
  placeholders, filler openers, AI self-reference, leaked reasoning, "fire away".
- Band adherence against the policy the core resolved for that turn — reported
  as a soft note unless the scenario sets `enforce_length`.

Answers are graded **after** `sanitize_response_output`, i.e. what the user
actually sees.

`--judge` adds a second model scoring relevance, factuality, topic tracking,
memory, attribution and handling 0–5. Use a different model than the one under
test. Judge failures only fail a scenario when the scenario opts in.

## Adding a scenario

Append to a suite file. The shape:

```jsonc
{
  "id": "cm-08",
  "criterion": "contextual_memory",
  "title": "What this scenario proves",
  "profile": { "meeting_type": "business_meeting", "length": "concise" },
  "history": [ { "speaker": "interviewer", "text": "…" } ],
  "pinned":  [ { "speaker": "interviewer", "text": "…" } ],
  "screen_context": "…",
  "turn": { "speaker": "interviewer", "text": "the thing just said" },
  "expect": { "must_include": ["…"], "no_invented_figures": true },
  "judge":  { "expectation": "what a good reply must do" }
}
```

Turn timestamps default to five seconds apart. Set `at_ms` explicitly when the
scenario is about near-simultaneous speech — the cross-speaker duplicate rule is
timestamp-sensitive. Categories and intents are classified by the core unless
you override them, exactly as in the app.

## The other half

`shared/crates/core/tests/qa_context_probes.rs` grades the *input* rather than
the model: whether an early fact is still reachable, whether the prompt stays
inside its budget, whether both speakers survive. Run it with:

```bash
MEETINGFLOW_QA_PROBES=1 cargo test -p meeting-flow-core --test qa_context_probes
```
