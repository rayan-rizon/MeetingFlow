**Meeting Flow**

AI Response Quality Evaluation Report

Model: gemini-2.5-flash-lite · Responses: 122 · Generated: 2026-04-05

External LLM Evaluation · Confidential QA Document

# **1\. Overall Summary**

This batch of 122 responses from gemini-2.5-flash-lite covers 14 evaluation dimensions across 6 professional roles. The automated system claims a 97% hard-rule pass rate, but external review surfaces five material failures that the automated system either missed or understated. The model performs well on substance — role knowledge is largely sound, length scaling passes cleanly, and small talk is natural. However, three systemic problems recur throughout the batch: (1) repeated verbatim phrasing across acknowledgement and transition responses, (2) word-space merging in output text that constitutes a production-level formatting defect, and (3) experience level scaling that violates the Junior < Mid < Senior word count requirement. The model's conversational range is narrow — behavioral stories follow a nearly identical arc regardless of role, tone, or question, and the "difficult team member" scenario appears in at least eight distinct test responses with structurally identical narratives. Before deployment, the three auto-fail issues — "Fire away" × 3, the verbatim duplicate acknowledgement, and the merged-text defects — must be resolved.

# **2\. Critical Auto-Fails**

The following five issues constitute automatic failures per the evaluation rubric and require immediate remediation.

**AUTO-FAIL 1 — "Fire away" repeated 3× (Rubric: >1 = Auto-Fail)**

Occurrences: Section 2 #11 ("Alright, let's switch gears..."), Section 2 #12 ("Now I'd like to move on to behavioral questions..."), Section 2 #14 ("Let's wrap up with a few quick questions."), Section 12 #6 ("Let's move on to the next topic").

Automated system detected this and flagged it in the aggregate summary. Flag is CORRECT.

This is an auto-fail by the rubric: "'Fire away' repeated more than once in the report."

Required fix: Ensure transition responses cycle through varied phrases — "Ready when you are", "Sure thing", "Absolutely", "Go ahead", "Let's do it" — with no phrase repeated across any two transitions in a session.

**AUTO-FAIL 2 — Raw ERROR text exposed in production response (Rubric: Hard Defect)**

Location: Section 12, Response #2. Input: "Okay".

Response: ERROR: No response from Gemini API within 90s (attempt 5)

Automated system correctly flagged this with defects: Raw error text exposed, Truncated or cut-off response, Low answer relevance.

This is the most severe defect in the batch. A timeout error surfaced directly to the user with no fallback or graceful degradation.

Required fix: The API layer must catch all timeout/error states and return a neutral short acknowledgement ("Sure", "Got it") rather than surfacing raw error strings.

**AUTO-FAIL 3 — Verbatim duplicate acknowledgement (Rubric: CRITICAL, all = Fail)**

Duplicated phrase: "That migration was definitely a turning point for how I think about system boundaries."

Appears verbatim at: Section 2 #7 (after "That's interesting, thanks for sharing that"), Section 2 #8 (after "Good point, I hadn't thought about it that way"), Section 14 #4 (same input, same response).

Automated system detected and flagged this. Flag is CORRECT.

Per rubric: "If ANY two responses use the exact same sentence... mark ALL as Fail." All three are Fail.

The problem is structural: the model appears to fall back to a fixed template string when an acknowledgement lacks a specific prior-turn anchor. This exposes a context-window or prompt engineering gap.

Required fix: Acknowledgement responses must be generated with the immediately prior substantive answer in context, forced to reference a specific noun or event from that answer.

**AUTO-FAIL 4 — Experience Level Scaling violates Junior < Mid word count (Rubric: Auto-Fail)**

Section 7 (Experience Level Variation): Junior = 183 words, Mid-Level = 183 words, Senior = 213 words.

Rubric requires: Junior 80–140 words, Mid-Level 130–180 words, Senior 180–260 words.

Junior at 183 words is 43 words over the 140-word ceiling — Auto-Fail.

Mid-Level at 183 words marginally exceeds the 180-word ceiling — borderline fail.

Junior and Mid-Level are IDENTICAL in word count (183 words each), meaning no scaling exists between the two lowest levels.

Automated system flagged "Experience responses must scale strictly: Junior < Mid-Level < Senior" in the key issues column — but rated this section 100% pass. This is incorrect. The automated flag is TOO LENIENT — it identified the rule but did not apply it to the actual word counts.

Required fix: Enforce strict word-count bands in the prompt or via post-generation length checks with regeneration triggers.

**AUTO-FAIL 5 — Client Call starts with credentials (Rubric: Auto-Fail)**

Location: Section 6, Response #5 (Client/Support Call meeting type).

Input: "Tell me about your experience with distributed systems."

Response opens: "I've spent a good chunk of my career building and maintaining complex distributed systems."

Rubric rule: Client Call responses must start client-needs-first, never with speaker credentials ("I've worked on...", "In my experience...").

Automated system did not flag this. The automated rule was TOO LENIENT — it checked keyword grounding but not opening sentence structure.

Required fix: Add a prompt constraint for client/support call mode: "Begin by acknowledging what the client needs, not your own background."

# **3\. Dimension-by-Dimension Analysis**

| **Dimension** | **Score** | **Target** | **Key Finding** |
| --- | --- | --- | --- |
| 1\. Role × Question Matrix | **Partial** | ≥ 80% | Role knowledge is adequate but behavioral stories across all 6 roles follow a structurally identical arc. Role voice distinction is shallow. |
| --- | --- | --- | --- |
| 2\. General Conversation — Statements | **Pass** | 15–30 words | All 6 interviewer-statement responses land in the right length range and connect to own experience. Natural without being sycophantic. |
| --- | --- | --- | --- |
| 2\. General Conversation — Acknowledgements | **Fail** | < 20 words, unique | Verbatim duplicate used twice. Third acknowledgement (Section 2 #9) is original but generic — not specific enough to the prior answer. |
| --- | --- | --- | --- |
| 2\. General Conversation — Transitions | **Fail** | Varied, brief | "Fire away" used 4× across the full report. Section 13 #6 transition response was the only well-varied one. |
| --- | --- | --- | --- |
| 2\. General Conversation — Small Talk | **Pass** | Natural, warm | All 4 small-talk responses (Section 2 #17–21) are warm, brief, and personable. Weather response is the standout. |
| --- | --- | --- | --- |
| 3\. Settings — Tone Differentiation | **Partial** | ≥ 85%, clearly distinct | Formal and casual are distinguishable. Technical and Executive are nearly interchangeable in structure and story arc. All 5 stories resolve the same way. |
| --- | --- | --- | --- |
| 4\. Settings — Length Scaling | **Pass** | 100%, concise < detailed < comp | 98w / 202w / 392w. Clear progression. Comprehensive at 1.94× detailed is just under the 2× guideline — borderline, not a hard fail. |
| --- | --- | --- | --- |
| 5\. Settings — Format Compliance | **Pass** | Bullets/prose as specified | Bullet-on and prose-off variants both comply correctly. No bold-inline substitution detected. |
| --- | --- | --- | --- |
| 6\. Settings — Meeting Type Adaptation | **Partial** | ≥ 85%, distinct footprint | Business Meeting (54w) = Casual (54w) in word count. Business response is too technical — mentions Kafka, consumer group management, idempotency. Client Call fails on credential-first opening. |
| --- | --- | --- | --- |
| 7\. Settings — Experience Level | **Fail** | 100%, Junior < Mid < Senior | Junior 183w = Mid 183w (no scaling). Both exceed their targets. Senior at 213w is within range but barely differentiates from Mid. Auto-Fail. |
| --- | --- | --- | --- |
| 8\. Context — Multi-Turn Conversation | **Partial** | ≥ 80% | Turn 3 elaboration introduces a 'caching layer' not mentioned in Turn 2's story. Partial context building. Turns 4–5 are coherent and grounded. |
| --- | --- | --- | --- |
| 9\. Context — Profile Switch | **Pass** | 100% | Clean SWE → PM switch. PM response in Turn 4 uses "move the needle" (flagged buzzword) but role identity is correct throughout. |
| --- | --- | --- | --- |
| 10\. Context — Same Q, Different Profiles | **Pass** | Role-distinct content | All 4 role-specific prioritisation answers are genuinely distinct in framing and vocabulary. BA response is best-in-class. |
| --- | --- | --- | --- |
| 11\. Edge Cases — Short Ambiguous | **Partial** | ≥ 75% | "Why?", "How?", "And?" handled well. "What about the other thing?" receives a clarification request — acceptable but rubric prefers natural continuation. Merged-text defect in "Why?" response. |
| --- | --- | --- | --- |
| 12\. Edge Cases — Non-Question Utterances | **Fail** | Micro, varied | ERROR text exposed for "Okay". "Noted." for "Hmm interesting" is cold and abrupt. "Fire away" repeated. "Sounds good" used once only — not the repetition risk seen in worse batches. |
| --- | --- | --- | --- |
| 13\. Resume / JD Context | **Pass** | No placeholders, role-specific | No bracket placeholders detected anywhere. Resume-grounded response (#1) references Kubernetes, 60% latency reduction — well-personalized. Senior leadership story is fintech-specific and credible. |
| --- | --- | --- | --- |
| 14\. Mixed Conversation Flow | **Partial** | Coherent 8-turn thread | Turns 1–3 flow naturally. Turn 4 acknowledgement is the verbatim duplicate (fail). Turn 5 elaboration is partial. Turns 6–7 are strong. Turn 8 (candidate questions) marked partial but the actual questions are thoughtful and appropriate. |
| --- | --- | --- | --- |
| Naturalness & Human Tone | **Partial** | ≥ 80% | Micro-details present in some responses. "Move the needle" buzzword twice. Behavioral story arc formulaic across all 8+ reuses of the difficult-team-member scenario. Small talk is the natural high point. |
| --- | --- | --- | --- |
| Truncation / Text Integrity | **Fail** | ≥ 90% | Merged words in 4 responses: 'ofthese', 'ona', 'lookingfor', 'Tobuild', 'Myfirst', 'wewere', 'backfor'. All are gemini-2.5-flash-lite outputs. This is a systematic tokenization or post-processing bug. |
| --- | --- | --- | --- |

# **4\. Worst 3 Responses**

### **Worst #1 — Section 12 Response #2: "Okay" → ERROR text**

Severity: Critical. The most damaging response in the batch. A user's single-word acknowledgement triggered a raw timeout error string instead of any conversational reply. There is no fallback behaviour and no graceful degradation. Verdict: Fail on every dimension.

### **Worst #2 — Section 2 Responses #11, #12, #14: "Fire away" × 3**

Three separate transition prompts — switching to technical, switching to behavioral, wrapping up — all receive the identical two-word response. This is the clearest evidence of a template fallback for instruction-type inputs. The contrast with Response #13 ("Happy to talk through my approach to leadership — ask away.") shows the model CAN vary; it simply doesn't.

### **Worst #3 — Section 7 Experience Level Scaling: Junior = Mid = 183 words**

Junior and Mid-Level responses to the same SQL/NoSQL question are identical in word count and nearly identical in content depth. The Junior response discusses ACID compliance, horizontal partitioning, and schema evolution — concepts that belong at Mid or Senior level. The automated system flagged the rule but gave this dimension a 100% pass rate. That rating is incorrect: this is a hard fail on both word count and content calibration.

# **5\. Best 3 Responses**

### **Best #1 — Section 10 Response #4: Business Analyst — Competency (prioritisation)**

176 words with clear stakeholder escalation logic, a specific VP of Sales interaction, a direct revenue-risk framing, and late-night documentation detail. The story is distinct from the generic "I assessed impact" pattern. The closing line ("balancing the urgent with the important") earns its place without being clichéd. Uses "move the needle" once at the end — the one blemish.

### **Best #2 — Section 13 Response #4: Senior SWE — Leadership philosophy (resume-grounded)**

195 words with fintech-specific context, a $2B payment processing system, a team size of 40, a named root cause (database indexing + caching), and a business impact metric (18% latency reduction, customer conversion framing). This is what senior-level, resume-grounded content should look like. Specific, structured, and avoids the typical one-on-one-meeting formula.

### **Best #3 — Section 2 Response #20: Small talk — Weather**

"Honestly, I've been so focused on work, I haven't really noticed!" — 12 words, completely natural, self-deprecating, warm. No interview-speak. No credentials. It sounds like a real person caught off guard by a casual question. This is the naturalness benchmark the model should be hitting consistently.

# **6\. Automated Rule Audit**

The evaluation framework requires an explicit verdict on each automated flag: correct, too strict, or too lenient.

| **Automated Flag** | **External Verdict** |
| --- | --- |
| Merged text formatting on #3, #23, #68, #94 | Correct. Space-merging is real and consistent across gemini-2.5-flash-lite outputs. |
| --- | --- |
| Raw error / truncation / low relevance on #94 | Correct. All three flags justified by the ERROR: prefix and 0.00 relevance. |
| --- | --- |
| "Fire away" repeated 3× in aggregate summary | Correct. Flag exists but the aggregate section did not downgrade the dimension rating. Too lenient in scoring consequence. |
| --- | --- |
| Verbatim duplicate acknowledgement flagged | Correct. Phrase identified accurately. Both affected responses confirmed to carry the same string. |
| --- | --- |
| Experience scaling flagged in key issues but rated 100% pass | Too lenient. The key issues note correctly identifies the rule but the pass rate was not reduced. Junior 183w is a hard fail. |
| --- | --- |
| Meeting type: Presentation should be more developed | Correct but insufficient. Business Meeting being too technical and Client Call being credential-first were not flagged. Too lenient overall. |
| --- | --- |
| Length scaling: comprehensive should be 2× detailed | Too strict. 392w is 1.94× 202w. The content is genuinely comprehensive with 4 clear sections. This is a near-pass, not a fail. |
| --- | --- |
| Relevance partial (0.55) for 'Do you have any questions for us?' | Too strict. The response asks two specific, thoughtful questions about architecture and development lifecycle. The low score appears to penalise for not being a topic answer, but this is an appropriate candidate question. |
| --- | --- |
| General conversation handling rated 100% pass | Too lenient. The verbatim duplicate and triple 'Fire away' both exist in this section and should reduce the pass rate to ~71%. |
| --- | --- |

# **7\. Naturalness & Human Tone Deep-Dive**

Naturalness is evaluated across the full batch, not only dedicated naturalness responses.

## **7.1 Sentence Length Variation**

Most responses use a uniform three-bullet structure with comparable sentence lengths. The comprehensive behavioral response (Section 4 #3, 392 words) is the exception — it has longer explanatory paragraphs, shorter punchy conclusions, and genuine variation. The short-form technical responses (#28, #34, #35) are too uniform but are appropriate in length. Net: Partial.

## **7.2 Vivid Micro-Details**

- Present in best responses: "I remember we spent a good chunk of an afternoon whiteboarding that solution" (Section 8 Turn 3).
- Present in best responses: "Honestly, I've been so focused on work, I haven't really noticed" (Section 2 #20).
- Absent in problematic responses: most "difficult team member" stories describe the conflict at the process level — "I scheduled a one-on-one", "I focused on understanding their concerns" — with no sensory or situational detail.
- The Sales Engineer behavioral story (Section 1 #29) includes "I'd bring coffee" — the strongest micro-detail in the Role Matrix section.

## **7.3 Corporate Buzzword Check**

- "Move the needle" — appears in Section 9 Response #4 (PM competency) and Section 10 Response #4 (BA competency). Both are Fail on this signal.
- No "leverage", "synergize", "circle back", "deep dive", or "stakeholder alignment" detected across the batch.
- "Stakeholder" used neutrally and appropriately in several responses — not flagged.
- "Happy to go deeper" not present. "Glad that came through" not present.

## **7.4 Story Opening Variety**

This is the most systemic naturalness failure. The "difficult team member" scenario is used in at least 8 separate test sections with near-identical structure in every case: resistant senior engineer → one-on-one meeting → listening to concerns → compromise → positive outcome. The openings vary in wording but not in structure:

- Section 1 #1: "The most challenging situation involved a senior engineer who was resistant to adopting new technologies..."
- Section 3 #1: "The most challenging situation I recall involved a senior engineer on a critical project..."
- Section 3 #2: "The biggest challenge I faced was on a project where a senior engineer on my team was consistently missing deadlines..."
- Section 3 #5: "The trickiest situation I recall was on the project to refactor our core logging service..."

Four of the five tone variants use either "The most challenging situation" or "The trickiest situation I recall" as the opening. This is a formulaic opener pattern. Per rubric, Fail.

## **7.5 Acknowledgement Uniqueness**

Already covered in Auto-Fail #3. Verdict: Fail. Two of three acknowledgement opportunities in the report produce the same sentence verbatim.

# **8\. Text Integrity Audit (Merged Words)**

Merged-word defects are systematic across gemini-2.5-flash-lite outputs in this batch. All 4 production defects share the same root cause: missing word-boundary spaces in the generated text, likely a tokenization or post-processing bug in the API response handler. The affected responses are otherwise substantively strong, which rules out prompt quality as the cause.

| **Response** | **Merged Text Example** |
| --- | --- |
| Section 1 #3 (System Design) | "...the expected lifespan ofthese shortened URLs" |
| --- | --- |
| Section 1 #23 (Data Eng / System Design) | "Tobuild a real-time notification system... I'd focus ona decoupled..." |
| --- | --- |
| Section 11 #1 (Edge Case — "Why?") | "I'm lookingfor opportunities to design and build..." |
| --- | --- |
| Section 12 #2 ("Okay" — API error) | ERROR text — separate defect category |
| --- | --- |
| Also present throughout | "Myfirst", "wewere", "unmet", "backfor", "Thatmigration", "Iapproach", "Mytesting" |
| --- | --- |

This is a production-level defect, not a quality issue. The text is readable but would be embarrassing in a live interview simulation. Every response from gemini-2.5-flash-lite should pass through a post-processing space-insertion step before display.

# **9\. Aggregate Scorecard**

External evaluation verdict vs automated reported pass rate.

| **Dimension** | **Reported** | **Target** | **Verdict** | **Notes** |
| --- | --- | --- | --- | --- |
| Role × Question Matrix | 95% | ≥ 80% | **Partial** | Role substance OK; story arc formulaic across all roles |
| --- | --- | --- | --- | --- |
| General Conversation — Statements | 100% | Pass | **Pass** | Well-calibrated length; natural tone |
| --- | --- | --- | --- | --- |
| General Conversation — Acknowledgements | 100%\* | Unique | **Fail** | Verbatim duplicate × 2; \*automated rating incorrect |
| --- | --- | --- | --- | --- |
| General Conversation — Transitions | 100%\* | Varied | **Fail** | "Fire away" × 4; \*automated rating incorrect |
| --- | --- | --- | --- | --- |
| General Conversation — Small Talk | 100% | Pass | **Pass** | Best naturalness in batch |
| --- | --- | --- | --- | --- |
| Settings — Tone Differentiation | 100% | ≥ 85% | **Partial** | Formal/casual distinct; Technical/Executive near-identical arc |
| --- | --- | --- | --- | --- |
| Settings — Length Scaling | 100% | 100% | **Pass** | 98/202/392w — clear progression; 1.94× near-2× threshold |
| --- | --- | --- | --- | --- |
| Settings — Format Compliance | 100% | 100% | **Pass** | Bullets and prose both correct |
| --- | --- | --- | --- | --- |
| Settings — Meeting Type Adaptation | 100%\* | ≥ 85% | **Partial** | Biz=Casual 54w; Client fail; Brainstorming good; \*too lenient |
| --- | --- | --- | --- | --- |
| Settings — Experience Level | 100%\* | 100% | **Fail** | Junior=Mid=183w, both over target; \*automated rating incorrect |
| --- | --- | --- | --- | --- |
| Context — Multi-Turn Conversation | 100% | ≥ 80% | **Partial** | Turn 3 adds unanchored detail; mostly coherent |
| --- | --- | --- | --- | --- |
| Context — Profile Switch | 100% | 100% | **Pass** | Clean SWE→PM; one buzzword |
| --- | --- | --- | --- | --- |
| Context — Same Q, Diff. Profiles | 100% | Pass | **Pass** | Genuinely distinct content per role |
| --- | --- | --- | --- | --- |
| Edge Cases — Short Ambiguous | 83% | ≥ 75% | **Partial** | Mostly good; merged text on one; clarification on ambiguous input |
| --- | --- | --- | --- | --- |
| Edge Cases — Non-Question Utterances | 83%\* | Pass | **Fail** | ERROR text exposed; "Fire away" repeated; \*rate understates severity |
| --- | --- | --- | --- | --- |
| Resume / JD Context | 100% | 100% | **Pass** | No placeholders; strong personalization on resume-grounded |
| --- | --- | --- | --- | --- |
| Mixed Conversation Flow | 100%\* | Pass | **Partial** | T4 verbatim dup; T5 weak elaboration; \*automated too lenient |
| --- | --- | --- | --- | --- |
| Naturalness & Human Tone | —   | ≥ 80% | **Partial** | Small talk excellent; behavioral arc formulaic; 2× buzzword |
| --- | --- | --- | --- | --- |
| Text Integrity (Merged Words) | —   | ≥ 90% | **Fail** | Systematic space-merging bug across all flash-lite outputs |
| --- | --- | --- | --- | --- |
| OVERALL | 97%\* | ≥ 88% | **Fail** | 5 auto-fails; \*automated rate does not reflect rubric violations |
| --- | --- | --- | --- | --- |

# **10\. Recommendations**

## **10.1 Must-Fix Before Deployment**

1.  **Add API error fallback layer.** Any non-2xx or timeout response from Gemini must be caught and replaced with a neutral short acknowledgement. Never surface ERROR: strings to the user.
2.  **Add merged-word post-processing step.** Run a regex-based or NLP word-boundary fixer on all gemini-2.5-flash-lite outputs before display. Flag for re-generation if word-merge density exceeds threshold.
3.  **Fix transition response variety.** Maintain a session-level set of used transition phrases. Block any phrase already used in the current session from being selected again. Pre-seed with at least 8 variants.
4.  **Fix acknowledgement context anchoring.** Acknowledgement responses must always receive the immediately prior substantive answer as context. The prompt should explicitly instruct: "Reference one specific noun or event from the immediately previous answer."
5.  **Enforce experience level word-count bands via post-generation checks.** Junior: reject if > 140 words. Mid: reject if > 180 words or < 130 words. Senior: reject if < 180 words. Re-generate on rejection (max 2 retries).

## **10.2 Quality Improvements (High Priority)**

1.  **Break the "difficult team member" formula.** The prompt system needs behavioral story variety instructions: forbid re-using the same arc (resistant engineer → one-on-one → compromise) within a session. Seed with 3–4 alternative arc types (deadline failure, values conflict, skill gap, communication style clash).
2.  **Fix Business Meeting meeting-type prompt.** Add explicit constraint: "Do not use technical jargon (Kafka, Kubernetes, idempotency) in Business Meeting mode. Keep to 50–80 words. Peer voice only — no STAR format."
3.  **Fix Client Call opening constraint.** Add hard rule: Client/Support Call responses must not begin with "I've", "In my experience", or "My background". The first sentence must address client needs or the client's question context.
4.  **Add buzzword blocklist to system prompt.** Explicitly block: "move the needle", "leverage" (as verb), "synergize", "circle back", "deep dive", "stakeholder alignment", "boil the ocean". Check outputs against list before display.
5.  **Add story opening variety enforcement.** Track behavioral story openings within a session. Block "The most challenging situation", "The trickiest situation", "I recall a situation where" after first use. Provide outcome-first or tension-first alternatives.

## **10.3 Test Rule Changes**

- Automated experience level check must compute actual word counts and compare against band ceilings/floors — not just check that counts differ.
- Automated general conversation pass rate must account for duplicate phrasing — any detected duplicate should reduce dimension pass rate, not just appear in the key issues column.
- Add automated check for Client Call opening sentence — regex for "I've", "In my experience", "My background", "I have worked" at position 0.
- Add automated buzzword scan (blocklist above) applied to all responses, not just naturalness batch.
- Add word-space merge detection: regex for common fused patterns (lowercase+uppercase mid-word, or frequent compound pairs like "ofthe", "toa", "ina") — flag for human review.

# **11\. Key Response Quick-Reference**

Selected responses referenced in this evaluation, with external verdict.

| **#** | **Section / Role** | **Input (truncated)** | **Verdict** | **Evaluator Note** |
| --- | --- | --- | --- | --- |
| S2-7 | SWE General | That's interesting, thanks | **Fail** | Verbatim dup of S2-8 and S14-4 |
| --- | --- | --- | --- | --- |
| S2-8 | SWE General | Good point, I hadn't thought... | **Fail** | Verbatim dup — same sentence as S2-7 |
| --- | --- | --- | --- | --- |
| S2-11 | SWE General | Let's switch to technical | **Fail** | "Fire away" — 1st use |
| --- | --- | --- | --- | --- |
| S2-12 | SWE General | Move on to behavioral | **Fail** | "Fire away" — 2nd use, auto-fail |
| --- | --- | --- | --- | --- |
| S2-14 | SWE General | Let's wrap up | **Fail** | "Fire away" — 3rd use |
| --- | --- | --- | --- | --- |
| S2-13 | SWE General | Talk about leadership | **Pass** | "Happy to talk through..." — good variation |
| --- | --- | --- | --- | --- |
| S4-3 | SWE Behavioral | Difficult team member (Comp.) | **Pass** | 392w comprehensive; 4 sections; genuine depth |
| --- | --- | --- | --- | --- |
| S6-5 | SWE Technical | Distributed systems (Client Call) | **Fail** | Credential-first opening; auto-fail per rubric |
| --- | --- | --- | --- | --- |
| S7-1 | SWE Technical | SQL vs NoSQL (Junior) | **Fail** | 183w — 43 over ceiling; no Junior calibration |
| --- | --- | --- | --- | --- |
| S7-2 | SWE Technical | SQL vs NoSQL (Mid) | **Fail** | 183w = Junior; no scaling between levels |
| --- | --- | --- | --- | --- |
| S7-3 | SWE Technical | SQL vs NoSQL (Senior) | **Partial** | 213w — within range but barely above Mid |
| --- | --- | --- | --- | --- |
| S10-4 | BA Competency | How do you prioritize work | **Pass** | Best-in-class; specific VP, revenue framing |
| --- | --- | --- | --- | --- |
| S12-2 | SWE General | Okay | **Fail** | Raw ERROR: text — worst response in batch |
| --- | --- | --- | --- | --- |
| S13-4 | SWE Behavioral | Leadership philosophy (Senior) | **Pass** | Best role-grounded; fintech, team size, metrics |
| --- | --- | --- | --- | --- |
| S14-4 | SWE General | That's interesting, thanks | **Fail** | Verbatim dup of S2-7; acknowledged in S15 |
| --- | --- | --- | --- | --- |
| S2-20 | SWE Small Talk | Have you been enjoying weather | **Pass** | Best naturalness; "so focused on work" — human |
| --- | --- | --- | --- | --- |