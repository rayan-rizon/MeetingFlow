# Cue economy for open personal questions (short design, approved 2026-11-14)

## Problem
With no profile, "Tell me about a project you're proud of" came back as a form: 3 to 5
`«your …»` cues, one per sentence ("The project I'm proudest of is «…». My role was «…».
The result was «…»."). Measured 112 of 112 open-question answers across five tones.
"What's your plan for this weekend?" still got `I have «your free time»` in 3 of 10.

## Causes found
1. The cue example and the policy taught the form: "each part the question asks for gets
   its own sentence and its own cue" and "one lumped cue is invalid".
2. The prompt's last-read length target ("about 3-5 sentences") for a question with
   nothing supplied about the user was filled with one cue per sentence.
3. The low-stakes weekend/free-time cue was never shown as invalid for "I have «…»".

## Chosen approach (A: cue economy, prompt only)
- Policy: a cue stands for the smallest checkable fact the question needs; facts that
  belong together share one cue; no more than two cues; a part the question does not ask
  for gets neither a sentence nor a cue; around the cues, a stance in the present tense,
  never something that happened.
- Cue examples (label form and draft form) now show two-cue answers.
- Last-read length line: "The target is a ceiling, not a quota: when most of the answer
  would be missing personal facts, say less, with no more than two «your …» cues."
- Evidence example 3 shows `I have «your free time»` as invalid.

## Rejected
- B: a competitor-style invented hypothetical story (breaks the no-invention rule).
- C: a shorter length band for questions with an empty profile. Tested in code and dropped
  before the live check: it conflicts with the pinned rule that interview length does not
  depend on the question category, and the resolver cannot see the conversation, so it
  would shrink follow-up probes that quote the user's earlier answer.
- A post-hoc rewrite of cue-heavy answers: shown text is never rewritten.

## Evidence (live, fresh app process, empty profile, 5 tones)
Cues per open-question answer: 4-5 before, 2.4 on average now (project 2.4, disagreement
2.3, weakness 1.6, failure 2.6, role 2.2, achievement 1.8, challenge 3.1). Weekend 0 of 10
with a cue. Checkable facts still get their cue (name and place 2, salary 1, start date 1).
Existing 46-answer, 53-chip battery: 0 unexpected cues, 0 missing cues, 0 commentary.
Remaining: "What do you do for fun?" still gets a hobby cue in 4 of 11 (about as before).

## Cost
System prompt about +1.2% bytes (cached), user prompt about +90 bytes. Guarded by tests.
