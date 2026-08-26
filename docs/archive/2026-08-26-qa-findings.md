# QA findings — 2026-08-26

Point-in-time record. The durable how-to lives in
[Testing and QA](../06-testing-and-qa.md); this is what that pass found and what
changed. All items are fixed unless marked otherwise.

## Context layer

Eight probes were written against the five live-meeting criteria. Five failed on
the first run — each a product defect, not a test artefact.

**F1 · The prompt lost the whole conversation past ~300 turns.**
`merge_history_summary` fed the accumulated summary back in as a single segment,
so the six-item cap never applied to it. History prunes one turn at a time, so
the summary gained a line per dropped turn forever, and because its tokens are
deducted from `MAX_CONTEXT_TOKENS` it eventually pushed the live conversation
out of the prompt entirely.

| meeting | prompt before → after | recent turns before → after |
| --- | --- | --- |
| 120 turns | 22.1 KB → 7.6 KB | 20 → 20 |
| 300 turns | 43.7 KB → 7.6 KB | **0** → 20 |
| 1,200 turns | 180.5 KB → 7.6 KB | **0** → 20 |

Per-turn input on a long meeting dropped from ~10,900 tokens to ~1,900 and stops
growing — roughly 5.7× cheaper at 300 turns, 24× at 1,200, with better recall.
The summary is now one bounded `Key facts mentioned earlier:` line (figures,
dates, names via `extract_live_facts`, capped at 24 and trimmed from the middle)
plus at most six deduped narrative lines.

**F2 · Real user turns were deleted as "mic bleed".** The duplicate rule fired on
word overlap alone — a set intersection, blind to negation and word order. *"I
**don't** think we should delay the launch"* scored 0.78 against the opposite
statement and the user's disagreement was deleted before the model saw it.
Overlap is now necessary but not sufficient; a pair must also clear polarity
(apostrophes stripped first, or `don't` tokenizes to `don` + `t`), no-new-figure,
no-concurrence-marker ("too", "also", "agreed"), and an order-sensitive LCS
ratio. Turns under four words need a ≤1.5s gap rather than the full 8s window.
All three platform copies now agree at 8.0s / 0.65; they had diverged.

A generic "the reply added new words" threshold was tried and rejected — it broke
`testLateSystemFinalRepairsPreviouslyCommittedMicBleed`, because real bleed does
add words when one engine hears "Can you explain…" and the other only "Explain…".

**F3 · Pruning discarded facts and kept categories.** Dropped turns now pass
through `extract_live_facts`. Surfaced a bug in that extractor: regex alternation
is first-match-wins, so `m` claimed the "m" of "million" and `$2.4 million` was
stored as `$2.4 m`.

**F4 · Nothing checked an answer's numbers were ever said.** New
`response_quality/grounding.rs` (`ungrounded_figures`, `grounding_penalty`),
wired into the Swift response path as a substance penalty. Regex only — no model
call. Compares by magnitude ($184K = $184,000) and permits arithmetic: deriving a
$16,000 underspend from the spend and the budget is reasoning, not invention.

**F5 · Topic-scope discipline is prompt-only** — measured by the suite, not
changed. It remains the weakest criterion.

## Found by running the model

**F6 · The band contradicted the prompt on acknowledgements.** The prompt asks
for "1-3 words" on a plain acknowledgement while the micro band's floor was 4, so
a correct two-word reply was penalised and could trigger a paid retry asking for
a longer version of a right answer. Floor is now 1 for acknowledgement/filler.

**F7 · An interruption opening with "Wait…" was classified as an instruction.**
`^wait` matched an instruction pattern, and that check ran before the question
check, so *"Wait — at ingest, or in the nightly job?"* was routed to guidance
that says "signal readiness only — do NOT start answering". The reply was "Happy
to clarify — go ahead." Interruptions open with exactly these words. The question
test now wins, and a plain instruction still classifies as one.

## Found by the release sweep

**F8 · `swift test` hung forever and the offline filter list was fiction.**
`ContextRelevanceTests` was absent from the list and hangs;
`GeminiSSEAndQueueTests`, `PromptRegressionTests` and `ResponseReliabilityTests`
were listed as exclusions but match **no test class at all**. Six live suites now
skip via `LiveAPITestGate`. `swift test` went from hanging indefinitely to **490
tests, 52 skipped, 0 failures, ~10s** — and the first unfiltered run immediately
failed a summary regression test the filtered command had never executed.

**F9 · The bullet-point setting could never take effect in a business meeting.**
`band_after_meeting_type` caps Business Meeting and Casual at `Short`;
`should_use_bullets` required `Standard`. Compounded by two adaptive-policy
implementations disagreeing — one writes the response-mode text, the other
produces the `prefers_bullets` flag — so the prompt said "prose" while the policy
said the user wanted bullets. Both now use a `Short` floor, with a probe locking
them together.

**F10 · The macOS system prompt is built in Swift, not Rust.** Found by the
golden. `buildPrompt` delegates the *user* prompt to the core, but
`buildSystemInstruction()` uses the native Swift builder — so a rule added in
Rust alone never reaches macOS. Two safety rules had exactly that fate until the
Swift golden refused to match. All three copies are now in step; the C# copy was
missing the "Unattributed microphone audio" rule entirely.

**F11 · The assistant accepted work addressed to someone else.** Given *"Marta,
can you pull the churn numbers before Thursday?"* it replied *"Yes, I'll have the
churn numbers pulled by Wednesday"* — committing the user to a task that was
never theirs, which they would then read off the overlay and say aloud. A rule
now covers it in all three system prompts.

**Deployed:** the `admin-users` edge function backing the web admin's **Invite
user** action existed in the repo but had never been deployed, so invites failed
in production. Deployed 2026-08-26 (v1, JWT verification on).

## Backend review

Supabase migrations were all applied. Security advisors: 57 WARN, 0 ERROR — about
40 are `authenticated_security_definer_function_executable` on the admin RPCs,
and all 34 `admin_*` functions were verified to raise `forbidden` for non-admins
(`admin_set_user_role` also blocks self-promotion; `delete_own_account` requires
`auth.uid()` and refuses admins). The rest are `pg_graphql_*_table_exposed`,
where RLS still governs access. Secret scan of tracked files was clean — the only
key-shaped strings are Supabase **anon** keys, which are public by design.

Two items left open, both one-liners for someone with console access:

- `auth_leaked_password_protection` is **disabled** — a toggle in Auth settings.
- `public.usage_log_cost_usd` has a mutable `search_path`.

## Model evaluation — `stealth/ox-alpha`

Evaluation target only, not a production candidate. 40 scenarios × 2–3 passes per
run, several runs across the session.

| Criterion | Latest |
| --- | --- |
| Contextual Memory | 100% |
| Direct Relevance & Factuality | 100% |
| Edge & Interruption Handling | 100% |
| Speaker Attribution | 100% |
| Release-critical | 92% |
| Context & Topic Tracking | 75% |
| **Total** | **76/80 · 95%** |

Scores across runs ranged 89–96%; topic drift after a subject is explicitly
closed is the one reproducible weakness. Median latency ~7s, p90 ~15s — outside
the live-coaching budget, but irrelevant for a test-only model. Its endpoint
refuses `reasoning:false` and spends the whole per-band budget thinking, hence
`minOutputTokens: 2048` in its registry entry.

The production default, `deepseek/deepseek-v4-flash-0731`, was not run — it costs
credits. Identical prompts and graders on both sides, so the JSON reports diff
directly.

## Still open

- **Windows was not compiled** — no toolchain on the machine used.
- **C# fact extraction is a stand-in.** The checked-in C# bindings predate
  `live_facts.rs`, so `CoreMethods.ExtractLiveFacts` is not callable there yet;
  `FactsFromText` is a narrower local regex with a TODO. Replace it after
  `windows/scripts/sync-rust-core.ps1`.
- **No LLM judge was run** — using the model under test as its own judge is
  worthless; pass `--judge <another model>` when one is available.
