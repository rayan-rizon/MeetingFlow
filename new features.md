#   
## Detailed Feature Specifications for Meeting Flow  
These six features would make Meeting Flow significantly more useful during real interviews because they focus less on simply generating answers and more on helping the candidate **understand the question, stay accurate, structure the response, and recover in real time**.  
   
## 2. Live Answer Completeness Coach  
**What it does**  
The Live Answer Completeness Coach continuously analyzes what the interviewer asked and what the candidate has already said.  
Instead of only showing an AI-generated answer, Meeting Flow would understand the **structure required for a strong response** and show which important parts have already been covered and which are still missing.  
The existing Question Checklist already checks whether different parts of a compound question were answered. This feature would expand that idea much further.  
**Example: Behavioral Question**  
Interviewer:  
“Tell me about a time you had a conflict with a teammate and how you resolved it.”  
Meeting Flow identifies this as a behavioral question and creates an internal structure:  
* Situation  
* Conflict  
* Your action  
* Resolution  
* Result  
* Lesson  
While the candidate speaks, the UI could update in real time:  
**Answer Progress**  
* Situation ✓  
* Conflict ✓  
* Action ✓  
* Result ○  
* Learning ○  
The candidate therefore knows that they should finish with the **result and lesson**, rather than continuing to explain the situation.  
**Example: System Design Question**  
Interviewer:  
“Design a URL shortening service like Bitly.”  
The completeness model could track:  
* Requirements ✓  
* Scale assumptions ✓  
* API design ✓  
* Database ✓  
* ID generation ✓  
* Caching ○  
* Failure handling ○  
* Trade-offs ○  
The candidate does not need to read a huge generated answer.  
They can simply glance at the missing pieces.  
**Different structures by question type**  
Meeting Flow should maintain different answer frameworks.  
**Behavioral**  
Situation → Task → Action → Result → Learning  
**Technical**  
Definition → Approach → Example → Trade-off  
**System Design**  
Requirements → Scale → Architecture → Data → API → Reliability → Trade-offs  
**Case Study**  
Problem → Assumptions → Analysis → Options → Recommendation → Risks  
**Leadership**  
Situation → Decision → People impact → Outcome → Reflection  
**Smart coaching**  
The system should not display every missing item immediately.  
It should understand where the candidate currently is in the answer.  
For example, while the candidate is explaining the situation, showing:  
“Missing: Result”  
is unnecessary.  
Instead, hints could appear only when relevant.  
Example:  
**Early answer**  
Keep going  
**Mid-answer**  
Get to your action  
**Near completion**  
Add the measurable result  
**Recommended UI**  
Keep it extremely compact.  
For example:  
**ANSWER**  
```
Context ✓ Action ✓ Result ○

```
Or:  
**SYSTEM DESIGN**  
```
API ✓ · DB ✓ · Scale ✓ · Failure ○

```
The goal is not to create another dashboard.  
The user should understand the hint in less than one second.  
**Technical approach**  
The existing pipeline already knows:  
* interviewer transcript  
* candidate transcript  
* question category  
* conversation history  
* current AI response  
A new shared-core module could generate an AnswerCoverageState.  
Example structure:  
```
QuestionType
RequiredComponents[]
CoveredComponents[]
CurrentPhase
RecommendedNextComponent
Confidence

```
Coverage detection could initially use deterministic semantic matching and later use a lightweight model for complex questions.  
**Important rule**  
This feature should **never interrupt a strong answer**.  
If the candidate is already answering naturally, Meeting Flow should remain quiet.  
Only surface coaching when something important appears to be missing.  
   
⸻  
   
## 3. Clarify Before Answer  
## The problem  
A common interview mistake is answering an ambiguous question immediately.  
This is especially dangerous during:  
* system design interviews  
* product interviews  
* consulting interviews  
* architecture interviews  
* case studies  
* vague technical questions  
Sometimes asking one good clarification question demonstrates more seniority than immediately producing an answer.  
Meeting Flow currently attempts to interpret unclear questions and generate the most likely answer.  
Instead, the product should recognize situations where the candidate would benefit from clarification.  
   
⸻  
   
## Example  
Interviewer:  
“Design a notification system.”  
There are many unanswered questions:  
* How many users?  
* Push, email, SMS, or all?  
* Real-time?  
* Delivery guarantee?  
* Global system?  
* User preferences?  
* Retry requirements?  
Meeting Flow could show:  
**CLARIFY FIRST**  
```
Expected scale and notification channels?

```
The candidate could then ask:  
“Before I start, what scale should I design for, and should I assume push notifications only or multiple channels?”  
That makes the candidate appear thoughtful rather than uncertain.  
   
⸻  
   
## Another example  
Interviewer:  
“How would you improve our onboarding?”  
Meeting Flow might detect that there is insufficient context.  
Suggested clarification:  
“Are we optimizing primarily for activation, retention, or reducing time-to-value?”  
   
⸻  
   
## How the feature decides when clarification is needed  
The system should calculate a **Question Ambiguity Score**.  
Possible signals:  
* question is very broad  
* important constraints are missing  
* multiple valid interpretations exist  
* system-design question has no scale  
* case-study question has no goal  
* interviewer uses vague phrases such as “better”, “improve”, “optimize”  
* answer depends strongly on assumptions  
Example:  
```
Ambiguity: 82%
Missing:
- Scale
- Primary objective
- Constraints

```
The UI should not expose the percentage.  
Internally it can determine whether to show the suggestion.  
   
⸻  
   
## Three possible states  
**Safe to answer**  
No clarification suggestion.  
**Clarification may help**  
Small optional hint:  
```
Consider asking about expected scale

```
**Clarification strongly recommended**  
More visible:  
**CLARIFY**  
```
What's the main success metric?

```
   
⸻  
   
## Smart assumption mode  
Sometimes asking questions is unnecessary.  
For example:  
“What is dependency injection?”  
Meeting Flow should answer directly.  
For ambiguous questions where the interviewer likely expects assumptions, Meeting Flow could display:  
```
State assumption → then answer

```
Example:  
“I’ll assume we’re designing for roughly 10 million monthly users.”  
This is especially useful during system design interviews.  
   
⸻  
   
## Why this matters  
This feature changes Meeting Flow from:  
**“AI that answers questions”**  
into:  
**“AI that helps you think like a strong candidate.”**  
That is a much more valuable positioning.  
   
⸻  
   
## 5. Claim & Consistency Guard  
## The problem  
One of the biggest risks with AI interview assistance is contradiction.  
For example, the candidate’s résumé says:  
Reduced API latency by 34%.  
Earlier in the interview they say:  
“Our team had six engineers.”  
Later the AI generates:  
“I managed a team of ten engineers and reduced latency by around 50%.”  
Even if the answer sounds impressive, it damages credibility.  
Meeting Flow already performs some protection around numerical profile facts.  
The next step should be a complete **Claim & Consistency Guard**.  
   
⸻  
   
## Create a Claim Ledger  
Before the interview, Meeting Flow extracts important facts from:  
* résumé  
* LinkedIn/profile information supplied by the user  
* job application context  
* user’s custom notes  
* prepared stories  
It builds an internal structured ledger.  
Example:  
**Stripe Migration Project**  
**Company:** ABC Technologies **Role:** Backend Engineer **Team:** 6 people **Duration:** 8 months **Result:** 34% latency reduction **Technology:** Go, PostgreSQL, Redis **Responsibility:** API migration and caching **Leadership:** Did not manage the team  
   
⸻  
   
## During the interview  
Every meaningful candidate statement can update a second ledger:  
**Claims Made During This Interview**  
```
Team size: 6
Project duration: 8 months
Latency improvement: 34%
Main contribution: API migration

```
Before showing future AI responses, Meeting Flow checks generated claims against both sources.  
   
⸻  
   
## Conflict detection  
Suppose the generated response says:  
“I led an eight-person engineering team.”  
But verified context says:  
Team size: 6 Candidate role: individual contributor  
Meeting Flow rejects or rewrites the answer automatically.  
The user never sees the incorrect version.  
   
⸻  
   
## Types of claims to track  
The system should track more than numbers.  
**Numerical facts**  
* percentages  
* revenue  
* user counts  
* latency  
* conversion  
* team size  
**Time**  
* dates  
* years  
* project duration  
* employment periods  
**Ownership**  
* contributed  
* built  
* owned  
* led  
* managed  
This is extremely important.  
Changing:  
“I contributed to the architecture”  
into:  
“I designed the entire architecture”  
can completely change the meaning.  
**Technologies**  
Track whether the candidate actually used:  
* React  
* AWS  
* Kubernetes  
* PostgreSQL  
* Python  
* etc.  
**Organizations**  
* company names  
* client names  
* product names  
* project names  
   
⸻  
   
## Confidence labels  
Internal facts could have different confidence levels.  
**Verified**  
Directly from résumé/profile.  
**User-confirmed**  
Explicitly added by the candidate.  
**Conversation claim**  
Candidate said it during this interview.  
**Inferred**  
AI assumption — should generally not be presented as fact.  
   
⸻  
   
## Candidate correction  
Sometimes the user may intentionally correct their profile during the interview.  
Example:  
Résumé says team of six, but candidate explains the team later grew to eight.  
The Claim Ledger should not blindly flag this forever.  
It could interpret:  
“We started with six engineers and later grew to eight.”  
as a valid timeline update.  
   
⸻  
   
## UI  
Most of this feature should work silently.  
Do not continuously show warnings.  
Only show something when necessary.  
Example:  
**FACT CHECK**  
```
Your profile says 34%, not 50%.

```
Or simply automatically regenerate the answer with the correct number.  
The second approach is usually better.  
   
⸻  
   
## 6. Live “Wrap It Up” Coach  
## The problem  
Many candidates do not fail because their answer is technically wrong.  
They fail because they:  
* speak too long  
* repeat themselves  
* over-explain  
* avoid the actual question  
* forget the result  
* go into unnecessary technical details  
Meeting Flow already analyzes speaking speed, filler words, and hedging.  
The next step is **semantic delivery coaching**.  
   
⸻  
   
## How it works  
While the candidate speaks, Meeting Flow analyzes the candidate transcript against:  
* the original question  
* answer length  
* semantic repetition  
* expected answer structure  
* current speaking duration  
It then gives one very short coaching instruction.  
   
⸻  
   
## Example  
Interviewer:  
“Why are you leaving your current company?”  
Candidate has been speaking for 70 seconds and discussing five unrelated topics.  
Meeting Flow might show:  
**Wrap up**  
or:  
**Answer the reason directly**  
   
⸻  
   
## Other possible prompts  
```
Get to the result
Give one example
Answer the question
Too much detail
State the trade-off
Finish your point
Mention impact
Move to the outcome
Stop after this point

```
   
⸻  
   
## Detecting rambling  
Meeting Flow can calculate a **Response Drift Score**.  
Compare the candidate’s recent speech with:  
* original question  
* key concepts expected  
* previous candidate statements  
Signals of rambling:  
* semantic similarity to question decreases  
* candidate repeatedly expresses the same idea  
* answer significantly exceeds expected duration  
* new tangents appear  
* important required element remains missing  
   
⸻  
   
## Detect repetition  
Example:  
Candidate says:  
“Communication was really important…”  
Thirty seconds later:  
“The biggest part was definitely communication…”  
Then:  
“So communication was really the key…”  
Meeting Flow could show:  
```
You've made this point — move on

```
Internally, embeddings or semantic similarity could identify repetition.  
   
⸻  
   
## Time awareness  
Different question categories should have different expected durations.  
Example:  
**Simple technical definition**  
30–60 seconds.  
**Behavioral**  
1–2 minutes.  
**System design**  
Much longer.  
The coach should therefore not use a universal timer.  
   
⸻  
   
## Visual design  
The coaching should be extremely subtle.  
One compact capsule near the response area:  
```
Get to the result →

```
After the candidate adjusts, it disappears.  
Do not display multiple warnings simultaneously.  
That would increase stress.  
   
⸻  
   
## Smart suppression  
When confidence is high and the answer is well structured, show nothing.  
The best state for this feature is often **invisible**.  
It should appear only when intervention genuinely helps.  
   
⸻  
   
## 8. Panel Interview Mode  
## The problem  
Meeting Flow currently separates:  
* candidate microphone  
* remote/system audio  
This works well for identifying:  
**You**  
versus:  
**Interviewer**  
But during a panel interview, multiple people may be speaking from the system-audio channel.  
Example:  
* Recruiter  
* Engineering manager  
* Staff engineer  
* Product manager  
Understanding who is asking the question can significantly improve the answer.  
   
⸻  
   
## Panel Interview Mode  
Meeting Flow could optionally identify multiple remote speakers.  
Initially:  
**Interviewer A**  
**Interviewer B**  
**Interviewer C**  
The user could optionally rename them:  
**Sarah — Recruiter**  
**John — Engineering Manager**  
**Alex — Staff Engineer**  
   
⸻  
   
## Why speaker identity matters  
Different interviewers evaluate different things.  
**Recruiter**  
Likely focuses on:  
* motivation  
* communication  
* salary  
* availability  
* culture  
**Engineering Manager**  
Likely focuses on:  
* ownership  
* leadership  
* delivery  
* collaboration  
**Senior Engineer**  
Likely focuses on:  
* technical depth  
* architecture  
* debugging  
* trade-offs  
Meeting Flow could adapt the answer accordingly.  
   
⸻  
   
## Example  
Staff Engineer asks:  
“Why did you choose PostgreSQL instead of DynamoDB?”  
Meeting Flow knows:  
**John — Staff Engineer**  
The generated answer should probably focus on:  
* consistency requirements  
* query patterns  
* operational trade-offs  
* scaling limitations  
Later the recruiter asks:  
“What did you enjoy most about that project?”  
The app should respond in a much less technical style.  
   
⸻  
   
## Individual interviewer memory  
Meeting Flow could maintain separate interviewer profiles during the session.  
Example:  
**Sarah**  
Asked about:  
* leadership  
* conflict  
* career goals  
**John**  
Asked about:  
* database architecture  
* caching  
* scaling  
**Alex**  
Asked about:  
* product decisions  
* customer impact  
This lets the system understand the direction of the interview.  
   
⸻  
   
## Cross-panel context  
Suppose John already asked about database scaling.  
Later Alex asks:  
“Can you go deeper on that?”  
Meeting Flow should know which earlier discussion “that” refers to.  
Speaker-aware context makes this much easier.  
   
⸻  
   
## Implementation  
Panel Mode would require speaker diarization on the remote audio channel.  
Possible pipeline:  
```
System audio
↓
Voice Activity Detection
↓
Speaker embeddings
↓
Speaker clustering
↓
Speaker A / B / C
↓
STT transcript

```
No identity should be assumed automatically.  
The system only identifies distinct voices until the user labels them.  
   
⸻  
   
## Privacy  
This feature should be optional.  
The app should clearly explain that speaker separation is being used.  
Prefer local speaker embeddings where technically practical.  
Do not perform identity recognition.  
Meeting Flow only needs:  
“This is the same speaker as earlier.”  
It does not need:  
“This person’s real identity is John Smith.”  
   
⸻  
   
## UI  
Transcript:  
**Sarah**  
Tell me about yourself.  
**You**  
I’ve been working…  
**John**  
Can you explain the architecture?  
Then AI response context can be speaker-aware without making the interface complicated.  
   
⸻  
   
## 10. Interview Preflight  
## The problem  
Interview assistance software can be extremely useful, but if something fails during the first question, the experience becomes stressful.  
Potential problems include:  
* microphone unavailable  
* wrong microphone selected  
* system audio not captured  
* transcription model unavailable  
* AI server unreachable  
* network latency too high  
* screen capture permission missing  
* mobile companion unavailable  
* user is muted  
* audio routed through unexpected headphones  
These problems should be detected **before the interview starts**.  
   
⸻  
   
## Preflight Experience  
When the user selects:  
**Start Interview**  
Meeting Flow first performs a short automatic health check.  
Example:  
**Ready for Interview**  
**Microphone** ✓ AirPods Pro microphone detected  
**Interview Audio** ✓ Zoom/system audio detected  
**Transcription** ✓ Ready  
**AI Response** ✓ 640 ms connection  
**Internet** ✓ Stable  
**Screen Context** ✓ Permission enabled  
**Mobile Sync** ✓ iPhone connected  
Then:  
**Start Interview**  
   
⸻  
   
## Microphone test  
Ask the user to speak one short sentence.  
For example:  
“Testing Meeting Flow.”  
Check:  
* input level  
* device availability  
* speech recognition  
* signal quality  
Result:  
```
Microphone working ✓

```
   
⸻  
   
## System audio test  
This is even more important.  
Meeting Flow should verify that audio from:  
* Zoom  
* Google Meet  
* Teams  
* browser  
* other supported meeting software  
is actually reaching the system audio pipeline.  
If nothing is detected:  
**Interview audio not detected**  
Then show a one-click troubleshooting flow.  
   
⸻  
   
## STT test  
Confirm:  
* local model available  
* cloud fallback available  
* language correctly configured  
* transcription latency acceptable  
Example:  
```
Transcription ready · 420 ms

```
   
⸻  
   
## AI latency test  
Send a tiny non-billable or low-cost health request.  
Measure:  
* network round trip  
* AI proxy availability  
* provider availability  
* approximate response latency  
Example:  
```
AI ready · 680 ms

```
If primary provider fails but fallback works:  
```
AI ready using backup provider

```
   
⸻  
   
## Permission check  
Check everything before launch.  
**macOS**  
* Microphone  
* Screen Recording  
* Accessibility, if required  
* local network for Mobile Sync  
**Windows**  
Equivalent permissions and capture availability.  
   
⸻  
   
## Meeting app detection  
If practical, Meeting Flow could detect active apps.  
Example:  
```
Zoom detected

```
or  
```
Google Meet detected in Chrome

```
This gives the user confidence that the correct environment is being monitored.  
   
⸻  
   
## Silent degraded modes  
Suppose screen capture permission is missing but everything else works.  
Do not block the interview.  
Show:  
**Ready with limitation**  
```
Screen context unavailable

```
The user can still start.  
For system audio failure, however, it should show a stronger warning because interviewer attribution will be affected.  
   
⸻  
   
## Preflight health score  
Internally the system could maintain:  
```
Mic: 100
System Audio: 100
STT: 96
AI: 94
Network: 90
Screen: 100

```
But the user should see simple statuses:  
**Ready**  
**Limited**  
**Needs attention**  
   
⸻  
   
## How These Features Work Together  
The strongest version of Meeting Flow would combine all six features into one continuous interview intelligence loop.  
**Before the interview**  
**Preflight** ensures everything works.  
↓  
**Interviewer asks something**  
**Clarify Before Answer** checks whether the question has enough information.  
↓  
**Candidate starts answering**  
**Live Answer Completeness** tracks whether the important parts are covered.  
↓  
**Candidate continues speaking**  
**Wrap It Up Coach** prevents rambling and repetition.  
↓  
**AI generates supporting responses**  
**Claim & Consistency Guard** prevents invented or contradictory facts.  
↓  
**Multiple interviewers participate**  
**Panel Interview Mode** maintains context for each interviewer.  
  
