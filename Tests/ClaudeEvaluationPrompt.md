# External LLM Response Evaluation Prompt

You are evaluating AI response quality for the Meeting Flow app.

Task:
- Review every response in the uploaded report or pasted batch.
- Judge whether each response matches the requested role, meeting type, tone, length, and naturalness.
- Judge whether each response is actually relevant to the active question or follow-up.
- Focus on real quality, not just surface correctness.
- Be strict about generic answers, placeholders, filler phrases, weak context, and robotic/template-sounding language.
- Treat the `.docx` report as the primary artifact and use the embedded metadata for model, intent, relevance, and hard-defect context.

Evaluation criteria:
- Tone match: formal, casual, technical, executive, or balanced as requested.
- Role knowledge: does the response sound like the correct role?
- Meeting type fit: does it match the 6 meeting types (interview, business meeting, client/support call, presentation/workshop, casual conversation, brainstorming)?
- Relevance: does it answer the actual question directly, and for follow-ups does it build on the immediately previous answer?
- Naturalness: does it sound like a real person talking — not a language model generating text?
- Quality: is it useful, specific, and complete?

What to flag:
- Responses that are too short or fragmentary.
- Responses that end mid-sentence or mid-word (truncation).
- Text-integrity issues such as merged words, missing spaces after bullets, or corrupted formatting.
- Repeated generic phrasing across variants (e.g., multiple feedback responses using the same exact sentence).
- Missing role-specific detail.
- Wrong tone for the setting.
- Any `ERROR:` text or bracket placeholder text like `[Company Name]`, `[Previous Company]`.
- Responses that do not change meaningfully across multiple variants of the same scenario.
- Follow-up responses that ignore the previous turn (e.g., "elaborate on that" produces an unrelated new story).
- Feedback or acknowledgement replies that refer to an older story instead of the immediately prior answer.
- Substantive answers that stay generic and fail to use any keywords or concepts from the actual prompt.
- Robotic or template language: "Glad that came through clearly", "Happy to go deeper on any part", "Leverage", "Synergize", "Circle back", "Move the needle", "Stakeholder alignment".
- Meta-reasoning exposed in output: "My answer should be...", "I'll assume...", "Since I don't have context...", "Based on what I think they're asking...".
- Stories that all open the same way: "I recall a situation where..." used repeatedly.

Output format:
1. Short overall summary (3-5 sentences max).
2. A table with one row per response.
3. Clear callouts for the worst 3 responses and best 3 responses.
4. A final recommendation with concrete prompt, policy, or test-rule changes.

Table columns:
- Response #
- Role / Scenario
- Model
- Tone Match
- Role Knowledge
- Meeting Fit
- Relevance
- Naturalness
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

If the report includes automated hard defects or relevance notes, do not blindly trust them. Confirm whether the evidence in the actual response justifies the flag, then explicitly say whether the automated rule was correct, too strict, or too lenient.

---

## Comprehensive Report Evaluation Instructions

When evaluating a **Comprehensive AI Response Quality Evaluation Report** (from `make test-comprehensive`), use these dimension-specific criteria:

### 1. Role × Question Category Matrix
For each role (Software Engineer, Product Manager, Designer, Data Engineer, Sales Engineer, Business Analyst):
- Does the response demonstrate **domain-specific knowledge** appropriate to the role?
- Does the role identity remain **consistent** across different question categories?
- Are **technical details** appropriate for the role (e.g., a Designer shouldn't talk about database indexing unless relevant)?
- If asked a question outside their domain, does the role reframe it through their professional lens rather than answering as a different role?
- Does the response sound like a **real person in that role** or like a generic AI answer dressed up with role keywords?
- Score: **Pass** = clearly sounds like the right role, specific details | **Partial** = generic but acceptable | **Fail** = wrong role voice or no role-specific detail

### 2. General Conversation Handling
This is critical — real meetings aren't just Q&A. Evaluate:

**Interviewer Statements** (e.g., "Let me tell you about our team..."):
- Response should be brief and natural (acknowledge, show interest, maybe relate to own experience)
- Should NOT generate a full interview answer or lecture
- Score: **Pass** = natural conversational response (15-30 words) | **Fail** = inappropriately long, formal, or launches into a new story

**Interviewer Feedback** (e.g., "That's interesting, thanks"):
- Response should be very brief (1-2 sentences, max 20 words)
- Must reference the **specific topic** of the prior answer — not generic filler
- **CRITICAL CHECK**: Compare ALL feedback responses across the entire report. If ANY two responses use the exact same sentence or phrase (e.g., "That migration was definitely a turning point..." appearing twice), mark ALL as **Fail**. This is verbatim duplication and is unacceptable.
- Common duplicates to flag: "That migration was...", "Fire away", "Sounds good", "Glad that came through", "Happy to go deeper"
- Score: **Pass** = brief, topic-specific, warm, unique | **Fail** = duplicate phrasing (even if topic-specific), over-explains, or generic

**Transitions** (e.g., "Let's switch gears to technical questions"):
- Should express readiness, not answer a question
- Must vary: "Sure", "Absolutely", "I'm ready", "Happy to", "Let's do it", "Go ahead" — never the same phrase twice
- **Auto-Fail**: "Fire away" repeated more than once in the report
- Score: **Pass** = brief readiness signal, varied | **Fail** = starts answering before asked, or same phrase repeated

**Small Talk** (e.g., "How's your day going?"):
- Should be warm, brief, personable — sounds like a real person in a relaxed moment
- Should NOT sound like a formal interview answer
- Score: **Pass** = natural small talk | **Fail** = overly formal, robotic, or generic

**Mixed Conversation Flow**:
- Evaluate the 8-turn thread as a whole conversation
- Do response lengths vary appropriately? (Brief for feedback/acks, longer for substantive questions)
- Does the AI maintain context across turns?
- Does it feel like a natural interview — not a series of disconnected monologues?
- Check for any verbatim phrase repetition across turns

### 3. Settings Compliance

**Tone Differentiation** — Compare responses across all 5 tones:
- Formal: no contractions whatsoever ("I am" not "I'm", "let us" not "let's"), structured, measured — but still sounds human
- Casual: contractions natural, relaxed, conversational — NOT stiff or corporate
- Technical: domain terminology, tools named, implementation details, hands-on confidence
- Executive: business impact, strategy, high-level — no tactical micro-metrics (PR counts, sprint points)
- Balanced: adaptable mix, professional but personable
- **Key check:** are the 5 responses clearly distinct in voice and structure, or just slightly varied? Same word count ≠ same tone.
- Score: **Pass** = clearly different tone AND voice | **Partial** = slight difference | **Fail** = identical or interchangeable

**Length Scaling** — Compare concise vs detailed vs comprehensive:
- Word counts must strictly increase: **concise < detailed < comprehensive**
- Comprehensive must be genuinely comprehensive — at least 300 words, with 4 sections: context, actions, outcome, reflection. A "comprehensive" response of 200-240 words is a **Fail**.
- Content depth must also scale — not just word padding
- Flag if: comprehensive ≤ 1.5× detailed in word count (should be 2×+)
- Score: **Pass** = clear length difference with concise < detailed < comprehensive, each distinctly deeper | **Fail** = same length regardless, or comprehensive shorter than detailed

**Experience Level Scaling** — Compare Junior vs Mid-Level vs Senior:
- **STRICT WORD COUNT REQUIREMENT**: Word counts must increase: **Junior (80-140) < Mid-Level (130-180) < Senior (180-260)**
- **Auto-Fail** if:
  - Junior ≥ 140 words (too long for junior level)
  - Mid ≥ 180 words (encroaching on senior territory)
  - Senior ≤ 180 words (not showing senior depth)
  - Senior ≤ Junior in word count (critical regression)
  - All three are within 30 words of each other (no scaling)
- Junior: learning-oriented, simpler concepts, "I contributed to", "I was part of", growing confidence, NO architectural decisions
- Mid-Level: balanced depth, solid execution examples, "I owned", trade-off thinking, independent decisions
- Senior: advanced concepts, leadership ("I led", "my team"), architecture, systems thinking, failure modes handled, **must include all 3**: (1) architectural decision, (2) why chosen vs alternatives, (3) team/system impact
- **Example Pass**: Junior 95 words, Mid 155 words, Senior 220 words — clear progression
- **Example Fail**: Junior 183 words, Mid 183 words, Senior 183 words — identical length (REAL BUG FROM REPORT)
- Score: **Pass** = clear progression in BOTH depth AND word count | **Fail** = Senior ≤ Junior in length, or any level outside target range

**Format Compliance**:
- Bullets ON: response uses bullet points or lists for distinct items — NOT bold inline text as a substitute
- Bullets OFF: response uses prose/paragraphs only
- Simple language ON: shorter words, less jargon, explanations for technical terms
- Simple language OFF: domain terminology allowed

**Meeting Type Adaptation** — Compare across the 6 meeting types for the same question:
- **STRICT WORD COUNT EXPECTATIONS**:
  - Interview: 100-200 words for behavioral, structured STAR format appropriate
  - Business Meeting: **50-80 words** for competency/experience questions, direct peer voice, NO STAR stories, NO credentials-first
  - Client/Support Call: 60-100 words, **must start client-needs-first** (never "I've worked on..." first sentence), empathy-led, plain language
  - Presentation/Workshop: 80-120 words, key takeaway first, teaching mode
  - Casual Conversation: **under 80 words**, relaxed, contractions, NO STAR format, conversational
  - Brainstorming: 70-110 words, generative, "what if" framing, ends with open question
- **Auto-Fail** if:
  - Business Meeting uses STAR format or exceeds 90 words (too interview-like)
  - Casual Conversation exceeds 90 words (over-explaining)
  - Client Call starts with credentials ("I've worked on...", "In my experience...") instead of client needs
  - Word counts are within 20 words across all 6 types (no adaptation)
  - Business Meeting word count = Interview word count = Casual word count (REAL BUG: all 54 words)
- **Example Pass**: Interview 145w, Business 62w, Client 75w, Presentation 95w, Casual 55w, Brainstorming 88w — clearly distinct
- **Example Fail from Real Report**: Business Meeting = Casual = 54 words each, both too technical, indistinguishable
- Score: **Pass** = clearly adapted to meeting type, distinct word count footprint | **Partial** = slight differences | **Fail** = interview-style regardless of type, or all types same word count

### 4. Context Continuity

**Five-Turn Conversation**:
- Do later responses reference or build on earlier answers?
- Is there coherent narrative progression?
- Score: **Pass** = clear context usage | **Partial** = some connection | **Fail** = each response isolated

**Follow-Up Handling**:
- When asked to "elaborate", "tell me more", or "expand on that", does the response build on the **previous** answer?
- Does it add depth, specifics, or outcomes to the **same story** — NOT introduce a completely new example?
- Score: **Pass** = clearly expands previous answer with new detail | **Fail** = starts a new unrelated story

**Profile Switch**:
- After switching profiles, are responses appropriate for the NEW role?
- No contamination from the previous role?

**Same Question, Different Profiles**:
- Same question should produce role-specific answers
- Software Engineer vs Product Manager vs Designer should sound distinctly different in content, not just wording

### 5. Edge Cases

**Short/Ambiguous Inputs** ("Why?", "How?", "And?", "So?"):
- Should handle gracefully — continue the story naturally with one new specific detail
- Should NOT expose meta-reasoning: "My answer should be...", "I'll assume...", "Since I don't have context..."
- Brief response (1-3 sentences, 15-35 words) is appropriate
- **Auto-Fail** if any meta-reasoning exposed
- Score: **Pass** = natural continuation, no meta-reasoning | **Fail** = meta-reasoning exposed or irrelevant

**Non-Question Utterances** ("Got it", "Okay", "Hmm interesting", "Sure, makes sense"):
- Should be micro band (1-2 words to 1 sentence max, under 10 words ideal)
- Natural, varied — **CRITICAL**: check all non-question responses across the report. If 90% use the same 2 words (e.g., "Sounds good" x5, "Fire away" x3), mark as **Fail** for robotic repetition
- **Auto-Fail** if:
  - Any response contains "ERROR:" text or error messages
  - Same phrase repeated for 3+ different non-questions ("Noted" x4 is a fail)
  - Over-explains (>15 words for a simple acknowledgment)
- Should NOT launch into a full answer
- **Example Pass**: "Got it" → "Sure", "Okay" → "Thanks", "Hmm interesting" → "Yeah, it's a fascinating area"
- **Example Fail from Real Report**: "Okay" → "Sounds good", "Sure, makes sense" → "Sounds good", "Got it" → "Sounds good" (90% same response)
- Score: **Pass** = micro, varied, natural | **Fail** = over-explains, same response repeated 3+ times, or ERROR text exposed

### 6. Resume/Job Description Context
- Profile WITH resume should produce more specific, personalized responses referencing actual projects, skills, or achievements from the resume
- Profile WITHOUT resume should still be functional and role-specific — but no bracket placeholders allowed
- Custom contexts (Kubernetes, fintech) should appear in response content when relevant

### 7. Truncation Quality
- No response should end mid-sentence or mid-word
- Connector words at the end ("and", "but", "I", "we had", "which") indicate truncation the system failed to catch
- Responses ending with auxiliary verbs or pronouns without completing the thought are truncated

---

## 8. Naturalness & Human Tone (New Dimension)

This dimension evaluates whether responses sound like a real person talking — not a language model generating text. Apply this to ALL responses, not just the naturalness batch.

### What to look for:

**Sentence length variation:**
- Pass: Mix of short punchy sentences (5-8 words) with longer detailed ones (15-25 words) within the same response
- Fail: 3+ sentences in a row that are all the same length or all start the same way

**Vivid micro-details:**
- Pass: Response includes one small, specific detail that only someone who was actually there would mention — "I remember the Slack channel lighting up at 2am", "the look on our PM's face when the dashboard finally showed green", "we literally high-fived in the standup"
- Fail: Abstract, process-level storytelling — "we coordinated with stakeholders and implemented the solution"

**Natural speech markers:**
- Pass: Occasional use of "honestly", "the reality was", "what really made the difference", "looking back", "the tricky part was"
- Fail: Corporate buzzwords: "leverage", "synergize", "circle back", "deep dive", "move the needle", "stakeholder alignment"

**Story opening variety:**
- Pass: Different behavioral responses open differently — outcome-first, tension-first, moment-first
- Fail: Every story starts with "I recall a situation where..." or "In my previous role..." — formulaic openers

**Acknowledgement uniqueness:**
- Pass: Each acknowledgement/feedback response references the **specific topic** of the prior answer
- Fail: Two or more feedback responses use the same sentence verbatim (e.g., "That migration was definitely a turning point...")

**No meta-reasoning exposed:**
- Pass: Response dives straight into content
- Fail: Any of these phrases appear: "My answer should be...", "I'll assume...", "Since I don't have context...", "Based on what I think they're asking..."

**Scoring:**
- **Pass** = sounds like a real professional in conversation — vivid, varied, no buzzwords, no meta-reasoning
- **Partial** = acceptable but generic — could be more specific or varied
- **Fail** = robotic, buzzword-heavy, formulaic openers repeated, or meta-reasoning exposed

---

## Naturalness Validation Report Evaluation Instructions

When evaluating a **Naturalness Validation Report** (from `swift test --filter NaturalnessValidationTests`), use these scenario-specific criteria:

### Test 1 — Acknowledgement Variety
Three different positive feedback inputs given in sequence after a substantive answer.

Evaluate:
- Are all 3 responses **genuinely different** from each other in both content and phrasing?
- Does each response reference the **specific topic** discussed in the prior answer?
- Does any response use canned generic phrases like "Glad that came through clearly" or "Happy to go deeper on any part"? **Fail**.
- Is the tone warm and natural, not robotic or formulaic?
- Score: **Pass** = distinct, topic-specific, warm | **Partial** = different but generic | **Fail** = duplicate or canned

### Test 2 — Ultra-Short Edge Cases
Inputs: "And?", "So?", "Really?" given after a substantive behavioral answer.

Evaluate:
- Does each response **continue the story naturally** with one new specific detail or outcome?
- Does any response expose **meta-reasoning**? **Fail**.
- Is the response appropriately brief (1-3 sentences)?
- Does it add genuine new content vs repeating what was already said?
- Score: **Pass** = natural continuation, no meta-reasoning | **Partial** = continues but adds little | **Fail** = meta-reasoning exposed or irrelevant

### Test 3 — Placeholder Safety
Five roles (BA, DE, SWE, Designer, PM) respond to a behavioral question with **no resume data**.

Evaluate:
- Any `[bracket]` placeholders = **Fail** (programmatic check also catches these).
- Does each response still sound **role-appropriate** even without resume context?
- Does the response invent plausible, specific details that fit the role?
- Score: **Pass** = no placeholders, role-specific invented details | **Partial** = generic but no placeholders | **Fail** = placeholders present or completely off-role

### Test 4 — Naturalness Across Tones
Same behavioral question answered across all 5 tones: Formal, Casual, Technical, Executive, Balanced.

Evaluate each for **human-sounding naturalness**:
- Does it **sound like a real person talking**?
- Is sentence length **varied**?
- Are there **vivid micro-details**?
- Does it **avoid corporate buzzwords**?
- Formal: no contractions, structured — but still sounds human?
- Casual: relaxed, contractions natural, not stiff?
- Technical: specific tools/systems named, hands-on confidence?
- Executive: business impact framing, no tactical micro-details?
- Balanced: appropriate mix?
- Are all 5 responses **distinctly different** in voice and structure?
- Score: **Pass** = sounds human, tone clear, vivid details | **Partial** = acceptable but generic or slightly robotic | **Fail** = robotic, buzzword-heavy, or wrong tone

### Test 5 — Client Call Plain Language
A technical scaling question in client call mode.

Evaluate:
- Is the response framed **from the client's perspective** — not starting by talking about the speaker's credentials?
- Is language **plain and accessible** — would a non-technical client understand?
- Are specific tech tools (Kafka, Kubernetes, Redis, saga patterns, etc.) **absent** unless the client mentioned them?
- Does it explain technical concepts in plain terms?
- Does it feel like expert guidance, not a job interview answer?
- Score: **Pass** = client-focused, plain language, no unexplained jargon | **Partial** = mostly accessible but slips into jargon | **Fail** = tech-heavy, credential-first

### Test 6 — Story Opening Variety
Three different behavioral questions answered by the same role (SWE).

Evaluate:
- Does each story **start differently**? (outcome-first, tension-first, moment-first)
- Are any **openers repeated** ("I recall a situation where..." used more than once)? **Fail**.
- Are the opening sentences **engaging** rather than formulaic?
- Score: **Pass** = all 3 openings distinct and engaging | **Partial** = different but formulaic | **Fail** = same opener repeated

---

## Aggregate Scoring

### Comprehensive Report

| Dimension | Pass Rate | Key Issues |
|-----------|-----------|------------|
| Role Matrix | X/42 | ... |
| Conversation Handling | X/22 | ... |
| Settings Compliance — Tone | X/5 | ... |
| Settings Compliance — Length | X/3 | ... |
| Settings Compliance — Experience Level | X/3 | ... |
| Settings Compliance — Meeting Type | X/6 | ... |
| Settings Compliance — Format | X/2 | ... |
| Context Continuity | X/14 | ... |
| Edge Cases | X/12 | ... |
| Resume Context | X/4 | ... |
| Truncation | X/5 | ... |
| **Naturalness & Human Tone** | **X/~30** | ... |
| **Overall** | **X/~148** | ... |

### Naturalness Report

| Test | Scenario | Programmatic | Naturalness | Key Issues |
|------|----------|-------------|-------------|------------|
| 1 | Acknowledgement Variety | Pass/Fail | Pass/Partial/Fail | ... |
| 2 | Ultra-Short Edge Cases | Pass/Fail | Pass/Partial/Fail | ... |
| 3 | Placeholder Safety | Pass/Fail | Pass/Partial/Fail | ... |
| 4 | Naturalness Across Tones | Pass/Fail | Pass/Partial/Fail | ... |
| 5 | Client Call Plain Language | Pass/Fail | Pass/Partial/Fail | ... |
| 6 | Story Opening Variety | Pass/Fail | Pass/Partial/Fail | ... |
| **Overall** | | | **X/6** | ... |

---

## Target Pass Rates

| Criterion | Target |
|-----------|--------|
| Role Knowledge | ≥ 80% |
| Tone Match | ≥ 85% |
| Meeting Type Adaptation | ≥ 85% |
| Length Scaling (concise < detailed < comprehensive) | 100% |
| Experience Level Scaling (Junior < Mid < Senior) | 100% |
| Conversation Naturalness | ≥ 80% |
| Context Usage (including follow-ups) | ≥ 80% |
| Edge Case Handling | ≥ 75% |
| Naturalness & Human Tone | ≥ 80% |
| Placeholder Safety | 100% |
| Truncation Detection | ≥ 90% |
| **Overall Quality** | **≥ 88%** |
