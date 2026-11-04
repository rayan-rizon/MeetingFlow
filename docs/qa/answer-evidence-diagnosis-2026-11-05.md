# Evidence failure diagnosis — November 5, 2026

The earlier 11 failures are not all one defect. The archived requests include the required evidence and accurate provider provenance; transport success did not mean semantic success.

Two competing instruction paths were reproduced with failing production-prompt tests:

1. Interview situation guidance told the model to give a general approach when a past example was absent. The core and final evidence contract instead required an editable past-story scaffold. The archived Haiku ae-08 answer followed the general-approach instruction, then offered an unsupported personal example. Interview guidance now distinguishes supported past incidents, missing incidents, hypotheticals and general questions explicitly.
2. Adaptive question guidance asked for clarification when any necessary fact was missing, competing with the missing-personal-fact cue policy. Clarification now addresses unclear question meaning or referents. Missing personal details consistently follow the evidence contract.

These fixes apply to the shared Rust prompt builder used by both desktop platforms, without participant-name matching or test-specific rules. They do not guarantee that a model obeys instructions.

The archived Haiku ae-05 request explicitly contained the user saying they watched the match and enjoyed its finish, but the model answered that it lacked the match identity. This is model instruction noncompliance, not proof of omitted source data. Unknown identity and unsupported-history errors likewise cannot be declared solved merely by deterministic prompt tests. The existing release hold stays in force pending manual live acceptance. The November 5 earlier report remains historical evidence; its 21/32 count is not a measurement of this revision.

## Fresh verification

Both new production-prompt tests were observed failing before their fixes. The corrected Rust unit suite passed 779/779. A full workspace run initially failed the existing acoustic startup timing test; its isolated retry and the subsequent complete workspace run passed. This intermittent failure was not hidden or repaired as part of prompt work. CodeScene reviews of changed production files scored 10; the staged safeguard passed.

Eight new answer-only requests used the rebuilt production `qa-prompt` binary, the native authenticated manifest transport, temperature 0.4, and the requested model with stop/no fallback provenance. Manual acceptance against the unchanged fixtures: Luna 3/4, Haiku 1/4, overall 4/8. Luna's missing-story response added an unsupported past action outside cues. Haiku contradicted supplied positive participation, embellished the supplied story and answered the missing-past-example question as a hypothetical. Both hypothetical controls passed. This is a small diagnostic sample, not a global accuracy estimate or proof of causal improvement. The two prompt contradictions are fixed, while model factual compliance remains unresolved. No AI judge was used.

Raw requests and outputs: `/Users/rayanrizon/Documents/Codex/2026-11-05/evidence-diagnosis/`. No release, backend deployment, native device test or Windows ARM64 build was performed. Native bundled libraries were not regenerated; these source changes require the normal native rebuild before shipping.
