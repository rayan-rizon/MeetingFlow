# Claude Response Evaluation Prompt

You are evaluating AI interview-response quality for the Meeting Flow app.

Task:
- Review every response in the pasted batch.
- Judge whether each response matches the requested role, meeting type, tone, and length.
- Focus on real quality, not just surface correctness.
- Be strict about generic answers, placeholders, filler phrases, and weak context use.

Evaluation criteria:
- Tone match: formal, casual, technical, executive, or balanced as requested.
- Role knowledge: does the response sound like the correct role?
- Meeting type fit: interview, business meeting, casual conversation, or presentation.
- Relevance: does it answer the actual question directly?
- Quality: is it useful, specific, and complete?

What to flag:
- Responses that are too short or fragmentary.
- Repeated generic phrasing across variants.
- Missing role-specific detail.
- Wrong tone for the setting.
- Any `ERROR:` text or placeholder text.
- Responses that do not change meaningfully across multiple variants of the same scenario.

Output format:
1. Short overall summary.
2. A table with one row per response.
3. Clear callouts for the worst 3 responses and best 3 responses.
4. A final recommendation with concrete prompt or policy changes.

Table columns:
- Response #
- Role / Scenario
- Tone Match
- Role Knowledge
- Meeting Fit
- Relevance
- Overall Quality
- Notes

Scoring guidance:
- Pass: clearly good
- Partial: mixed quality or inconsistent
- Fail: clearly wrong or weak

Be direct, specific, and concise.

---

If the batch contains settings comparisons, compare the paired outputs side by side and say whether the setting actually changed the response in a meaningful way.

If the batch contains multiple variants for the same scenario, judge whether the variants are genuinely different or effectively duplicated.

---

## Comprehensive Report Evaluation Instructions

When evaluating a **Comprehensive AI Response Quality Evaluation Report** (from `make test-comprehensive`), use these dimension-specific criteria:

### 1. Role x Question Category Matrix
For each role (Software Engineer, Product Manager, Designer, Data Engineer, Sales Engineer, Business Analyst):
- Does the response demonstrate **domain-specific knowledge** appropriate to the role?
- Does the role identity remain **consistent** across different question categories?
- Are **technical details** appropriate for the role (e.g., a Designer shouldn't talk about database indexing unless relevant)?
- Score: **Pass** = clearly sounds like the right role | **Partial** = generic but acceptable | **Fail** = wrong role voice

### 2. General Conversation Handling
This is critical — real interviews aren't just Q&A. Evaluate:

**Interviewer Statements** (e.g., "Let me tell you about our team..."):
- Response should be brief and natural (acknowledge, show interest, maybe relate to own experience)
- Should NOT generate a full interview answer or lecture
- Score: **Pass** = natural conversational response | **Fail** = inappropriately long or formal answer

**Interviewer Feedback** (e.g., "That's interesting, thanks"):
- Response should be very brief (micro band: 1-2 sentences)
- Natural, not robotic
- Score: **Pass** = brief and natural | **Fail** = over-explains or launches into new topic

**Transitions** (e.g., "Let's switch gears to technical questions"):
- Should express readiness, not answer a question
- Score: **Pass** = brief readiness signal | **Fail** = starts answering before asked

**Small Talk** (e.g., "How's your day going?"):
- Should be warm, brief, personable
- Should NOT sound like a formal interview answer
- Score: **Pass** = natural small talk | **Fail** = overly formal or robotic

**Mixed Conversation Flow**:
- Evaluate the 8-turn thread as a whole conversation
- Does it feel like a natural interview?
- Do response lengths vary appropriately (brief for feedback, longer for questions)?
- Does the AI maintain context across turns?

### 3. Settings Compliance

**Tone Differentiation** — Compare responses across all 5 tones:
- Formal: no contractions, structured, measured
- Casual: contractions, relaxed, conversational
- Technical: domain terminology, implementation details
- Executive: business impact, strategy, high-level
- Balanced: adaptable mix
- Score: **Pass** = clearly different tone | **Partial** = slight difference | **Fail** = identical

**Length Scaling** — Compare concise vs detailed vs comprehensive:
- Word counts should generally increase: concise < detailed < comprehensive
- Content depth should also scale
- Score: **Pass** = clear length difference | **Fail** = same length regardless of setting

**Format Compliance**:
- Bullets ON: response should use bullet points or lists
- Bullets OFF: response should use prose/paragraphs
- Simple language ON: shorter words, less jargon
- Simple language OFF: domain terminology allowed

**Meeting Type Adaptation** — Compare across all 12 meeting types:
- Interview: most formal, complete answers
- Casual: relaxed, shorter
- Business: collaborative, professional
- Presentation: clear, structured
- Each type should feel distinct

**Experience Level**:
- Junior: simpler concepts, learning-oriented
- Mid-Level: balanced depth
- Senior: advanced concepts, leadership, architecture

### 4. Context Continuity

**Five-Turn Conversation**:
- Do later responses reference or build on earlier answers?
- Is there coherent narrative progression?
- Score: **Pass** = clear context usage | **Partial** = some connection | **Fail** = each response isolated

**Profile Switch**:
- After switching profiles, are responses appropriate for the NEW role?
- No contamination from the previous role?

**Same Question, Different Profiles**:
- Same question should produce role-specific answers
- Software Engineer vs Product Manager vs Designer should sound distinctly different

### 5. Edge Cases

**Short/Ambiguous Inputs** ("Why?", "How?", "And?"):
- Should handle gracefully, not crash or produce empty response
- Brief response is appropriate
- Should not hallucinate context

**Non-Question Utterances** ("Got it", "Okay"):
- Should be micro band (1-2 sentences max)
- Natural, conversational
- Should NOT launch into a full answer

### 6. Resume/Job Description Context
- Profile WITH resume should produce more specific, personalized responses
- Profile WITHOUT resume should still be functional but more generic
- Custom contexts (Kubernetes, fintech) should show up in response content

---

## Aggregate Scoring

After evaluating all dimensions, provide aggregate scores:

| Dimension | Pass Rate | Key Issues |
|-----------|-----------|------------|
| Role Matrix | X/42 | ... |
| Conversation Handling | X/22 | ... |
| Settings Compliance | X/25 | ... |
| Context Continuity | X/14 | ... |
| Edge Cases | X/12 | ... |
| Resume Context | X/4 | ... |
| **Overall** | **X/~120** | ... |

Target pass rates:
- Role Knowledge: >= 80%
- Tone Match: >= 85%
- Conversation Naturalness: >= 75%
- Context Usage: >= 70%
- Edge Case Handling: >= 70%
- Overall Quality: >= 75%