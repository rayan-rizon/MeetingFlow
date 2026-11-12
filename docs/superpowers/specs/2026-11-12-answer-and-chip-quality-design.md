# Answer ও chip-এর মান: একটি সাধারণ (general) design

তারিখ: 2026-11-12 · অবস্থা: **খসড়া, মালিকের অনুমোদনের অপেক্ষায়** · এখনও কিছু implement করা হয়নি

ভাষা: বাংলা; technical term আর code identifier ইংরেজিতে রাখা হয়েছে।

---

## 1. উদ্দেশ্য (কেন)

Meeting Flow live meeting-এ user যে কথাগুলো **মুখে বলবে** সেগুলো লিখে দেয়। তাই overlay-তে যা দেখায় তার প্রতিটি শব্দ
হয় (ক) user-এর মুখের কথা, নয়তো (খ) অন্যজনকে করা একটি প্রশ্ন। মালিক দুটো জিনিস দেখেছেন যা এই নিয়ম ভাঙে:

1. Interview-এ "What are you doing? What's your plan for this weekend? Do you have any free time?" প্রশ্নে উত্তর এসেছে
   `I am planning «your weekend plans» this weekend…` — এমন হালকা বিষয়ে fill-in cue, যেখানে একটা সাধারণ, ভদ্র উত্তরই যথেষ্ট।
2. একটা refine chip চাপার পর answer card-এর জায়গায় এসেছে মন্তব্য: `I cannot make this more technically precise: the conversation is about weekend plans…`।
   candidate এটা জোরে পড়লে নিজের সুনাম নষ্ট হয়।

মালিকের শর্ত: এটা "weekend"-এর patch নয়। **সব ধরনের উত্তর আর সব chip-এর জন্য** একটা সাধারণ নিয়ম চাই, কারণ প্রতিটা পরিস্থিতি হাতে
test করা সম্ভব নয়। অগ্রাধিকার: **accuracy → খরচ (prompt size, billed request/credit) → latency।**

## 2. Goals, non-goals, anti-goals

**Goals**
- G1. Overlay-তে model-এর লেখা কখনও "মন্তব্য" হবে না (প্রমাণ নিয়ে কথা, task নিয়ে কথা, নিজের সীমাবদ্ধতা, user-কে উপদেশ) — answer আর সব chip, Mac আর Windows দুই জায়গাতেই, যেকোনো ভাষায়।
- G2. প্রতিটা chip সবসময় নিরাপদ: যখন chip-টা খাটে না, তখন ফল = আগের উত্তর অপরিবর্তিত (বা ক্ষুদ্র বিশ্বস্ত rewrite), সঙ্গে ছোট একটা note; কখনও মন্তব্য নয়, কখনও ভুল error নয়।
- G3. ব্যক্তিগত তথ্য না থাকলে কখন cue (`«your …»`) আর কখন সাধারণ উত্তর — এই সিদ্ধান্ত একটাই নিয়মে, প্রমাণ-ভিত্তিক, tone/profile নির্বিশেষে একই রকম।
- G4. accuracy না কমিয়ে প্রতি উত্তরের prompt token আর billed request কমানো, প্রতিটা কমানো live battery দিয়ে প্রমাণিত।
- G5. একটা স্বয়ংক্রিয় battery (unit test + live), যাতে মালিককে হাতে পরিস্থিতি test করতে না হয়।

**Non-goals**
- STT, capture, overlay-এর নকশা বদল। Chip-এর তালিকা বদল।
- Answer model বদল (Luna primary থাকছে)।

**Anti-goals (technically কাজ করলেও এগুলো হলে ব্যর্থ)**
- Topic দেখে chip লুকানো (মালিক বাতিল করেছেন: small talk-এর মধ্যেও খুব technical প্রশ্ন আসতে পারে)।
- ইংরেজি keyword/regex তালিকা দিয়ে নতুন নতুন ব্যর্থতা ধরা (patch list) — অন্য ভাষায় ব্যর্থ হয়, আর তালিকা কখনও শেষ হয় না।
- Checkable তথ্য (নাম, employer, সংখ্যা, ফলাফল, commitment) বানিয়ে ফেলা — cue কমাতে গিয়ে এটা হলে চলবে না।
- Prompt ছোট করতে গিয়ে কোনো পুরোনো pass করা case ভাঙা (যেমন আগে "Can you commit to delivering this by Friday?" 3/3 ভেঙেছিল)।

## 3. যা আসলে ভুল (root cause, প্রমাণসহ)

প্রমাণের উৎস: আগের session-এর live run (debug app, 15টা interview chip + 8টা client-call/meeting chip, 4টা weekend উত্তর),
এই session-এর live tone A/B, `qa-prompt build` দিয়ে আসল production prompt মাপা, আর একটা ছোট Rust probe যা আসল
`focused_answer_is_valid` চালায়।

### RC1 — Chip-এর কোনো বৈধ "কিছু যোগ করার নেই" ফল নেই
- Chip task বলে "আরও technical করো / ফলাফল জোরালো করো / উদাহরণ যোগ করো", আর evidence policy বলে "কিছু বানাবে না"।
  যখন যোগ করার মতো সমর্থিত কিছু নেই, model-এর সামনে কোনো বৈধ output নেই — তাই সে **ব্যাখ্যা করে কেন পারছে না**, আর সেটাই card-এ চলে যায়।
- প্রমাণ: interview chip-এর **15টার মধ্যে 6টা (40%)** মন্তব্য:
  - More technical (weekend): "There isn't a technical mechanism or implementation choice to explain here; the previous response was just a casual reply…"
  - More technical (billing page): "…The supported implementation detail is…; I can't confirm the underlying technical mechanism or trade-offs."
  - Stronger result ×3: "I can't state a weekend outcome or business impact without making one up", "no measured business impact or outcome is established here", "I can't confirm the business impact without checking «your chosen outcome or metric»"
  - Add example (rate limiter): "…I'd treat that as a design example, not a past project."
- একই মূল কারণের অন্য রূপ: **Next step** ফল দিল "Suggestion: Clarify the outage's impact…, then use that information…" — এটা user-কে উপদেশ, মুখের কথা নয় (task instruction নিজেই বলে "Label it as a suggestion", যা CORE_RULES-এর "exact words the participant can say"-এর সঙ্গে সংঘর্ষে)।
- **Clarify** 3টার মধ্যে 2টা ভুল: billing-এ interviewer-কে জিজ্ঞেস করল "What did the billing page let customers do?" (user-এর নিজের project, interviewer জানে না); weekend-এ প্রশ্নটা উল্টে ফেরত দিল। মূল কারণ: clarify নিয়মে বলা নেই যে প্রশ্ন শুধু সেই জিনিস নিয়ে হবে যা **অন্যজন জানে আর user জানে না**।
- **Shorter** weekend-এ উত্তর বাদ দিয়ে শুধু প্রশ্ন রাখল ("What are your weekend plans?"), কারণ নিয়ম বলে "if it is a question, return one shorter question" আর উত্তরটা প্রশ্নে শেষ হয়েছিল।

### RC2 — Chip validator ভুল জিনিস দেখে, আর আসল সমস্যা দেখে না
- `focused_answer_validation.rs::has_text_fact_conflict`-এর ব্যক্তিগত-তথ্য check profile পায়, কিন্তু **সংখ্যার check (`ungrounded_figures`)** মেলায় শুধু
  conversation + screen + reference + note-এর সঙ্গে (`fact_context`, `context_manager.rs:266`), **profile/extra context-এর সঙ্গে নয়** — আর এই check চলে শুধু
  recap, decision, action, handleobjection, nextstep-এ। Probe-এ প্রমাণ: client call-এ profile-এ "49 dollars per user per month" থাকলেও Handle objection-এর
  সঠিক উত্তর "The standard plan is $49 per user per month…" → `valid=false`, `ungrounded=["$49"]`। আগের live run-এর একমাত্র chip failure এটাই
  (log-এ "Selected model returned an incompatible response"; user দেখে "Couldn't update the answer. Your previous answer is still available…" —
  Mac `presentIntentFailure`, Windows `ReportFocusedTaskFailure`; আগের উত্তর এখনই থেকে যায়)।
- উল্টো দিকে: Stronger result, Add example, More technical-এ **কোনো সংখ্যা check নেই** — বানানো সংখ্যা চলে যায়।
- একই probe-এ উপরের সব মন্তব্য-ফল `valid=true`। Validator কখনও মন্তব্য/সীমাবদ্ধতা-কথা দেখে না।
- Chip ফল main answer-এর sanitizer (`sanitize_response_output`) আর finalize ধাপ দিয়েও যায় না (Mac `perform` → `deliver(focusedTask:true)` → শুধু `isUsableFocusedResponse`; Windows `WindowsResponseManager.Interaction.cs` একই)।

### RC3 — "Cue না সাধারণ উত্তর" নিয়ম পাঁচ জায়গায়, পরস্পরবিরোধী; শেষে-পড়া সবচেয়ে কড়া নিয়মে stakes-এর ব্যতিক্রম নেই
- নিয়মটা আছে: CORE_RULES-এর stakes অনুচ্ছেদ (system-এর শুরুতে), MISSING_BACKGROUND_EXAMPLES (যেখানে free-time প্রশ্নে `I enjoy «your hobbies»`-কে **Valid** বলা আছে),
  "NO PERSONAL BACKGROUND WAS PROVIDED…" অনুচ্ছেদ, ANSWER EVIDENCE CONTRACT-এর আধা বাক্য, আর PERSONAL DETAILS POLICY (system আর user prompt-এ **দুবার, হুবহু একই**)।
- সবচেয়ে বিস্তারিত ও শেষে-পড়া নিয়ম (LABEL_POLICY) বলে: "each part the question asks for gets its own finished sentence and cue" — stakes-এর কোনো ব্যতিক্রম নেই।
- Low-stakes বাক্যটা ("A low-stakes personal topic … is not a gap: it gets a short, generic reply") user prompt-এর শেষের reminder-এ আছে **শুধু Natural (Casual) tone-এ** (`answer_preferences.rs::delivery_reminder`)।
- Live A/B (empty Interview profile, একই প্রশ্ন, শুধু tone বদল) — ফলাফল §11-এ: Natural 0/4 cue, Balanced 4/4 cue, Formal 6/6 cue। অর্থাৎ model পুনরাবৃত্তি আর শেষে-পড়া নিয়ম মানে; stakes বোঝার ক্ষমতা model-এর আছে, prompt-ই তাকে উল্টো দিকে ঠেলে।
- `adaptive_response_policy.rs::LOW_STAKES_TOPICS` একটা ইংরেজি keyword তালিকা — শুধু answer-side guard-এ ব্যবহৃত, আর ঠিক সেই ধরনের patch যা মালিক চান না।

### RC4 — নিয়ম উদ্দেশ্য দেখে নয়, শব্দ দেখে চালু হয়
- একই ধরন: "Agreed, let's delay it. Sam will update the roadmap by Friday." — একজন তৃতীয় ব্যক্তির কাজের ঘোষণা, user-কে কিছু বলা হয়নি। তবু 3টা উত্তরের 2টা জিজ্ঞেস করল "Could you confirm who you mean by Sam…", "Who are you addressing… Sam or me?" — addressee নিয়ম ("a name in the incoming speech…") নাম দেখেই চালু হয়েছে।
- শিক্ষা: নিয়মকে লিখতে হবে **উদ্দেশ্য দিয়ে** (কে ক্ষতিগ্রস্ত হবে, কে জানে), কোনো শব্দের উপস্থিতি দিয়ে নয়।

## 4. খরচ ও prompt size — মাপা সংখ্যা

**মাপার পদ্ধতি**: `shared/target/release/qa-prompt build` (current prompt code-এর সঙ্গে মেলে; শেষ core commit শুধু `commitment_requests.rs`-এ warning সরিয়েছে) — chars/4 হিসাবে।
আসল tokenizer-এর সংখ্যা Supabase `usage_logs` থেকে (শেষ 30 দিন)। **সতর্কতা:** এই 30 দিনের সব usage একটাই account-এর (মালিকের নিজের test); তাই per-request
token/credit আসল, কিন্তু real user-এর chip-ট্যাপ বা retry rate log থেকে মাপা যায় না — `usage_logs`-এ answer, chip, retry, regenerate আলাদা করার কোনো column নেই।

| Request (chars/4) | মোট | system | user | এর মধ্যে স্থির নির্দেশ (user prompt-এর শেষে) |
|---|---|---|---|---|
| Answer, Interview + résumé | 4,282 | 2,481 | 1,801 | 1,404 (contract 625 + policy 674 + delivery 105) |
| Answer, Interview empty, Formal | 4,204 | 2,478 | 1,726 | 1,328 |
| Answer, Client call | 3,670 | 2,136 | 1,533 | 1,261 |
| Answer, Meeting | 3,962 | 2,410 | 1,551 | 1,261 |
| Chip (interview: shorter…strongerResult) | 2,834–2,979 | 2,548 | 285–431 | — |
| Chip (client call) | 2,476–2,502 | 2,203 | 272–299 | — |
| Chip (extraction: recap/decision/action) | 1,532–1,580 | 1,243 | 289–336 | — |

মূল পর্যবেক্ষণ:
- **PERSONAL DETAILS POLICY হুবহু দুবার** যায় (system + user): প্রতি কপি 530–673 token = প্রতি উত্তরের ~13–16%।
- **ANSWER EVIDENCE CONTRACT** (625) মূলত CORE_RULES-এর EVIDENCE AND ACCURACY অংশের (CORE_RULES মোট 990) পুনরাবৃত্তি।
- **~1,260–1,400 token স্থির নির্দেশ** user prompt-এর **শেষে**, অর্থাৎ পরিবর্তনশীল history-র পরে। Prompt cache শুধু শুরুর মিল-থাকা অংশ (prefix) reuse করে, তাই এই অংশ প্রতিবার **পুরো দামে** যায় — প্রতি উত্তরের প্রায় এক-তৃতীয়াংশ।
- আসল পরিবর্তনশীল কন্টেন্ট (response mode + history + speech) ছোট history-তে মাত্র ~270–400 token।
- Chip পুরো answer system prompt আবার পাঠায় (cue/draft example সহ); answer আর chip-এর system prompt-এর মিল-থাকা prefix ~4,900 chars (~1,230 token), বাকিটা cache-এ পড়ে না।
- Extraction chip ছাড়া সব chip-এর user prompt-এ extraction label নির্দেশ ("Keep literal field labels Decision, Action, Owner, Due…") অপ্রাসঙ্গিকভাবে যায়।

**Credit (আসল, usage_logs, 30 দিন, এক account):**
- GPT-6 Luna streamed answer: 1,134টা, গড় input **3,082 আসল token**, output 61, গড় **0.19–0.22 credit/উত্তর** (1 credit = $0.001 buffered; Luna $0.10/$0.50 প্রতি 1M)।
  পুরো দামে হলে ~0.43 credit হত — অর্থাৎ এখন cache মোটামুটি অর্ধেক কাজ করছে।
- Haiku 5.5 streamed answer: 766টা, গড় input 4,855, 0.28 credit।
- STT মোট ≈ 6,400 credit বনাম answer/AI ≈ 1,150 credit (এক দিনের Sonnet test ~1,430 credit বাদে) → **AI ≈ মোটের ~15%**, memory-র "STT ≈ 88% of an assisted minute"-এর সঙ্গে সঙ্গতিপূর্ণ।
- এক মিনিটের তুলনা: Soniox ≈ 2.4 credit/lane-minute (দুই lane ≈ 4.8), আর একটা answer ≈ 0.2 credit।
- প্রতিটা chip = আলাদা একটা billed request (~0.15–0.2 credit), chip-এ কোনো retry নেই; chip "কিছু করার নেই" বললেও পুরো দাম লাগে। Answer-এর quality/relevance retry = আরেকটা billed request (rate মাপা যায়নি — instrumentation লাগবে)।

**অনুপাত-বোধ:** prompt কমালে প্রতি answer-এ ~0.07–0.1 credit বাঁচতে পারে (AI answer খরচের ~35–45%), কিন্তু মোট খরচের মাত্র ~2–4%। তাই
**খরচের কাজ accuracy-র পরে**, আর এর বড় লাভ আসলে latency (কম uncached token → দ্রুত first word) আর নিয়মের স্পষ্টতা (একটাই কপি = কম সংঘর্ষ)।

## 5. মূলনীতি (সব উত্তর আর সব chip-এ প্রযোজ্য)

**P1 — Output contract (একটাই, Rust-এ):** model-এর প্রতিটা output ঠিক চার রকমের একটা:
`SPEECH` (user যা অন্যজনকে বলবে), `ASK` (অন্যজনকে একটা প্রশ্ন — শুধু এমন জিনিস নিয়ে যা অন্যজন জানে আর user জানে না),
`RECORD` (extraction-এর নির্দিষ্ট line format), বা `KEEP` (কিছু বদলানোর নেই)। এর বাইরে কিছুই না — প্রমাণ নিয়ে কথা, task নিয়ে কথা, সীমাবদ্ধতা, user-কে উপদেশ — কিছুই না।
প্রতিটা task কোন kind ফেরত দিতে পারে তা একটা টেবিলে (§6.1)।

**P2 — সবসময় একটা বৈধ "না" আছে:** যে task কিছু যোগ করতে বলে, তার জন্য `KEEP` বৈধ ও সম্মানজনক ফল। Model-কে আর কখনও ব্যাখ্যা করতে হবে না কেন পারছে না।

**P3 — নিয়ম একবার, উদ্দেশ্য দিয়ে:** প্রতিটা নিয়মের একটাই কপি, একটা Rust constant, prompt-এ একটাই জায়গায়। নিয়ম লেখা হবে উদ্দেশ্য দিয়ে
(কে নির্ভর করবে/যাচাই করবে, কে জানে), শব্দ-তালিকা দিয়ে নয়।

**P4 — একটাই fact set:** যে তথ্য prompt-এ model পেয়েছে, validator ঠিক সেই তথ্য দিয়েই যাচাই করবে (profile + extra context + conversation + screen + reference + note)।

**P5 — Answer আর chip একই delivery pipeline:** sanitize → contract check → fact check → deliver/keep — একটাই Rust function, দুই platform-ই এটা ডাকবে।

**P6 — Cache-বান্ধব গঠন:** স্থির জিনিস আগে, পরিবর্তনশীল জিনিস পরে; শেষে শুধু খুব ছোট একটা recency reminder।

## 6. সমাধানের পথ (Approaches)

### A. শুধু prompt ঠিক করা
নিয়মগুলো এক জায়গায় আনা, প্রতিটা chip-এ `KEEP` exit যোগ করা, clarify/next step-এর নিয়ম ঠিক করা।
- সুবিধা: সবচেয়ে কম code; prompt ছোটও হয়।
- অসুবিধা: কোনো enforcement নেই। Model একটু ভুল করলেই মন্তব্য আবার card-এ যায়; $49 bug থেকে যায়; চুপচাপ ফিরে আসা regression ধরার কিছু নেই।

### B. Contract + validator + KEEP fallback (**সুপারিশ**)
A-এর সবকিছু, সঙ্গে:
1. Rust-এ নতুন `output_contract` module: task → অনুমোদিত kind; model-এর `KEEP` sentinel পার্স করা; একটা ভাষা-নিরপেক্ষ "commentary" check (নিচে)।
2. একটা Rust delivery function (`finalize_focused_result` নাম builder ঠিক করবে) যা ফেরত দেয় `Deliver(text)` / `Keep(note)` / `Fail(reason)` — Mac আর Windows দুটোই এটাই ডাকে।
3. কোনো chip ফল contract ভাঙলে বা validate না হলে: আগের উত্তর থাকে (এটা আজও হয়), কিন্তু "Couldn't update the answer… Try the control again"-এর বদলে
   KEEP note দেখায় (যেমন "Already as good as the facts allow — kept your answer"), কারণ আবার চাপলে একই ফল আসবে। আসল নেটওয়ার্ক/server ব্যর্থতায় পুরোনো লেখাই থাকবে।
4. Fact set ঠিক করা (P4): সব chip-এর সংখ্যা check একই fact set-এ (profile সহ) — Stronger result/Add example/More technical-এও চালু; chip ফল sanitizer দিয়ে পাঠানো (P5)।
5. **Main (streamed) answer-এ contract:** দেখানো text আর বদলানো হয় না (`shown_to_user` নিয়ম অপরিবর্তিত)। Main answer-এর জন্য প্রতিরোধ আসে prompt থেকে
   (একই output contract লাইন); final text-এ contract check চলে শুধু (ক) যে পথে text এখনও দেখানো হয়নি (non-streamed recovery, cache/speculative) — সেখানে বিদ্যমান
   quality retry, আর (খ) সব পথে log/telemetry হিসেবে, যাতে battery আর C6 এর হার মাপতে পারে। Phase 1-এ chip পুরো; main answer শুধু (ক)+(খ)। *(আমার সিদ্ধান্ত)*
- সুবিধা: মডেল যাই করুক, card-এ মন্তব্য যায় না → "chip সবসময় নিরাপদ" নিশ্চিত হয়; সব chip, সব ভাষা, দুই platform একসঙ্গে।
- অসুবিধা: A-এর চেয়ে বেশি কাজ; commentary check-এর false positive হলে ভালো ফলও KEEP হয়ে যেতে পারে (তাই battery-তে KEEP rate মাপা হবে)।

### C. দ্বিতীয় model দিয়ে বিচার (judge)
প্রতিটা ফলকে একটা সস্তা model দিয়ে জিজ্ঞেস করা "এটা কি মুখে বলার কথা?"
- সুবিধা: যেকোনো ভাষায় সম্ভবত সবচেয়ে ভালো ধরে।
- অসুবিধা: প্রতিটা উত্তরে +1 billed request ও +300–800 ms; streamed answer-এ এটা দেরিতে আসে (text ইতিমধ্যে দেখানো)। খরচ আর latency দুটোই খারাপ।
- সিদ্ধান্ত: default হিসেবে বাতিল। শুধু battery-র grader হিসেবে (qa-eval-এর `judge.mjs`) ব্যবহার হবে, product-এ নয়।

**সুপারিশ: B।** কারণ এটাই একমাত্র পথ যেখানে মূল কারণ সরানো হয় (P2: বৈধ "না"), আর তারপরও model ভুল করলে একটা নিরাপদ জাল থাকে, কোনো অতিরিক্ত billed request ছাড়াই।

### 6.1 প্রতিটা chip কীভাবে এই নিয়মে পড়ে

| Chip | অনুমোদিত kind | খাটে না যখন | বিশেষ নিয়ম |
|---|---|---|---|
| Shorter | SPEECH / ASK | উত্তর ইতিমধ্যে সবচেয়ে ছোট → KEEP | উত্তরের মূল কথা রাখতে হবে; উত্তর+প্রশ্ন থাকলে দুটোরই ছোট রূপ |
| Add example | SPEECH | সমর্থিত/অনুমিত কোনো উদাহরণ নেই → KEEP | PERSONAL DETAILS POLICY মেনে; সাধারণ বিষয়ে কাল্পনিক উদাহরণ "যেমন ধরুন…" হিসেবে, কিন্তু "এটা কাল্পনিক" বলে মন্তব্য নয় |
| More technical | SPEECH | যোগ করার মতো সঠিক mechanism/trade-off নেই → KEEP | সাধারণ জ্ঞান থেকে mechanism ব্যাখ্যা বৈধ (small talk-এর ভেতর technical প্রশ্নও) |
| Stronger result | SPEECH | কোনো ফলাফল জানা নেই → নিয়মিত cue (checkable) বা KEEP | ফলাফল/সংখ্যা checkable, তাই cue; কখনও "I can't confirm the impact" নয় |
| Clarify | ASK / KEEP("No question needed") | — | শুধু এমন তথ্য যা অন্যজন জানে আর user জানে না; user-এর নিজের অতীত নিয়ে কখনও নয় |
| Ask a question (discovery) | ASK | — | ইতিমধ্যে উত্তর দেওয়া প্রশ্ন নয় |
| Handle objection | SPEECH (+ASK) | — | profile-এর দাম/তথ্য বৈধ প্রমাণ (P4) |
| Next step | SPEECH | — | user মুখে প্রস্তাব করবে ("Shall we…?"); "Suggestion:" label নয়; owner/deadline বানানো নয় |
| Recap / Decision / Action | RECORD / KEEP sentinel | "No decision captured" ইত্যাদি | বর্তমান extraction validator অপরিবর্তিত |
| Note (typed) | SPEECH / ASK | — | user-এর নির্দেশ মানা, কিন্তু output contract একই |

**UI যখন কিছু বদলায়নি (KEEP):** answer card আগের মতো থাকে, chip-এর পাশে/নিচে ছোট এক লাইনের note — নতুন visual নয়, বিদ্যমান status line-এর জায়গায়
(memory অনুযায়ী মালিক overlay restyle পছন্দ করেন না)। Mac আর Windows একই লেখা।

### 6.2 "Commentary" কীভাবে ধরা হবে, keyword তালিকা ছাড়া
অগ্রাধিকার ক্রমে:
1. **কারণ সরানো:** `KEEP` sentinel (P2) — বেশিরভাগ মন্তব্য এতেই বন্ধ হওয়ার কথা (battery দিয়ে প্রমাণ করতে হবে)।
2. **Instruction echo (ভাষা-নিরপেক্ষ গঠন):** মন্তব্য-ফলগুলো task নির্দেশের শব্দই ফিরিয়ে বলে ("technical mechanism or implementation choice", "business impact or outcome", "previous response", "supported")।
   Check: ফলের যে শব্দ-ক্রম (n-gram) task instruction/system rule-এ আছে কিন্তু evidence বা আগের উত্তরে নেই, তার অনুপাত একটা সীমার বেশি হলে → contract ভঙ্গ।
   Instruction যে ভাষাতেই থাকুক, model তার নিজের ভাষার অনুবাদেও একই ধারণা ফেরত দেয় — তাই অ-ইংরেজি output-এর জন্য দ্বিতীয় signal লাগবে (নিচে) এবং battery-তে বাংলা/স্প্যানিশ case থাকবে।
3. **ব্যক্তি-পরিপ্রেক্ষিত check:** SPEECH-এ "previous response/draft/the user/the candidate" ধরনের তৃতীয়-পক্ষ উল্লেখ — এটা নির্দিষ্ট শব্দ নয়, prompt-এর নিজস্ব role-নামগুলো (যা Rust জানে) ফলের মধ্যে আছে কিনা।
4. যেকোনো check fail → **KEEP** (আগের উত্তর থাকে), কখনও error নয়। Main streamed answer-এ fail হলে বর্তমান quality-retry পথ ব্যবহার হবে (নতুন request নয়, বিদ্যমান retry বাজেটের মধ্যে)।

> সতর্কতা: 2 আর 3-এর সীমা (threshold) battery-র ডেটা দিয়ে ঠিক হবে; আগে থেকে ধরে নেওয়া হচ্ছে না। লক্ষ্য: পরিচিত 6+3টা মন্তব্য-ফল ধরা, আর battery-র ভালো ফলের ≤1% ভুল করে KEEP করা।

### 6.3 Stakes নিয়ম (cue না সাধারণ উত্তর)
একটাই নিয়ম, PERSONAL DETAILS POLICY-র **প্রথম বাক্যে**, সব tone আর সব profile-এ একই:
> "অন্যজন কি এই তথ্যের উপর নির্ভর করবে বা যাচাই করতে পারবে?" না হলে (মেজাজ, পরিকল্পনা, রুচি, ফাঁকা সময়) → সাধারণ, স্বাভাবিক উত্তর, কোনো নির্দিষ্ট মানুষ/জায়গা/ঘটনা/সংখ্যা ছাড়া, কোনো cue নয়। হ্যাঁ হলে (পরিচয়, employer, পড়াশোনা, credential, কাজের ইতিহাস ও ফলাফল, তারিখ, সংখ্যা, commitment, কোনো নির্দিষ্ট কিছুতে উপস্থিতি) → cue।

PERSONAL DETAILS POLICY দুই রূপে আছে (`answer_preferences.rs`): `LABEL_POLICY` (empty profile বা interview নয়) আর `DRAFT_POLICY` (résumé-সহ interview,
assumed অংশ «…»-তে)। Stakes বাক্যটা **দুটোরই মাথায়** যাবে। chip-এ কোনটা জেতে *(আমার সিদ্ধান্ত, আগে অনুমোদিত anchored-draft নীতি মেনে)*:
résumé-সহ interview-এ Add example → DRAFT_POLICY-র anchored «…» উদাহরণ; Stronger result → ফলাফল/সংখ্যা checkable, তাই `«your …»` cue, কখনও বানানো সংখ্যা নয়;
KEEP শুধু যখন কোনোটাই প্রযোজ্য নয় (যেমন small talk-এ "ফলাফল" বলার কিছু নেই)।

সঙ্গে: MISSING_BACKGROUND_EXAMPLES-এর পরস্পরবিরোধী উদাহরণ (`I enjoy «your hobbies»` = Valid) সরানো; delivery reminder-এর low-stakes বাক্য tone-নির্বিশেষে;
CORE_RULES, EVIDENCE CONTRACT আর "NO PERSONAL BACKGROUND" অনুচ্ছেদ থেকে এই নিয়মের অন্য রূপগুলো সরিয়ে একটা reference ("follow PERSONAL DETAILS POLICY")।
`LOW_STAKES_TOPICS` তালিকা আর বাড়ানো হবে না; battery প্রমাণ করলে guard-এ এর ভূমিকা কমানো হবে।

বিকল্প (শুধু battery ব্যর্থ হলে): Jev turn-decision request-এ একটা `stakes` choice প্রশ্ন যোগ করা (একই request, Jev input $0.042/1M, output বিনামূল্যে) —
model-ভিত্তিক সিদ্ধান্ত, keyword নয়। কিন্তু Jev সব পথে চলে না (chip, typed note), তাই এটা মূল সমাধান নয়।

## 7. খরচ কমানোর পরিকল্পনা (প্রতিটা ধাপ battery-gated)

| # | পরিবর্তন | আনুমানিক সাশ্রয় (chars/4) | ঝুঁকি |
|---|---|---|---|
| C1 | PERSONAL DETAILS POLICY-র একটাই কপি (system-এ), user tail-এ এক লাইনের pointer | 530–673 token/উত্তর (uncached অংশ থেকে) | মাঝারি: আগে recency-র জন্যই দুবার রাখা হয়েছিল |
| C2 | EVIDENCE CONTRACT-কে CORE_RULES-এর evidence অংশের সঙ্গে মিলিয়ে একটা | ~400–600 token/উত্তর | মাঝারি: আগের trim "commit by Friday" ভেঙেছিল |
| C3 | স্থির নির্দেশ dynamic history-র আগে (cache-বান্ধব), শেষে ≤100 token reminder | ~1,000+ token প্রতি উত্তরে cache-এ যাবে | মাঝারি: recency কমলে voice/policy মানা কমতে পারে |
| C4 | Chip-এর জন্য হালকা system prompt: অপ্রাসঙ্গিক answer scaffolding (length/format/বিপরীত example) আর extraction-label লাইন বাদ | chip ~2,500–2,980 → লক্ষ্য ~1,600–1,900 | কম |
| C5 | `KEEP` ফল বিনামূল্যে (proxy sentinel দেখে 0-তে settle করবে) | user-এর credit বাঁচে; আমাদের খরচ ~$0.0002/ট্যাপ | **মালিকের সিদ্ধান্ত** (business) |
| C6 | Instrumentation: প্রতিটা AI request-এ `purpose` (answer / chip:<task> / quality_retry / regenerate / alternatives / recap) usage log-এ | — (মাপার জন্য) | কম |
| C7 | (মূল্যায়নের পর) "Shorter" যখন আগের উত্তর ইতিমধ্যে খুব ছোট → local KEEP, কোনো request নয় | একটা request/ট্যাপ | battery দেখে সিদ্ধান্ত; topic নয়, শুধু দৈর্ঘ্য |

লক্ষ্য: accuracy-তে কোনো regression ছাড়া answer prompt-এর **uncached** token ≥30% কম, chip prompt ≥30% কম।
নিয়ম: C1–C3 আলাদা আলাদা commit, প্রতিটার আগে-পরে একই battery; কোনো case খারাপ হলে সেই ধাপ ফেরত।

## 8. মাপকাঠি — কীভাবে প্রমাণ হবে (মালিককে হাতে test করতে হবে না)

### 8.1 Unit test (TDD, আগে test লেখা, red দেখে তারপর code)
- `output_contract`: লগ থেকে নেওয়া 6টা interview মন্তব্য-ফল + "Suggestion: …" + clarify-এর ভুল প্রশ্ন → reject/KEEP; বাংলা ও স্প্যানিশে একই অর্থের হাতে-লেখা fixture → reject; ভালো SPEECH (যেমন rate-limiter technical উত্তর, "429" সহ) → pass।
- Fact set: profile-এ "$49" থাকলে Handle objection-এর "$49" উত্তর → valid (আজকের probe-এ `valid=false`)।
- Prompt গঠন (qa-prompt দিয়ে): PERSONAL DETAILS POLICY পুরো prompt-এ ঠিক একবার; low-stakes বাক্য প্রতিটা tone-এ উপস্থিত; স্থির অংশ dynamic অংশের আগে; প্রতিটা scenario-র token বাজেট assertion।
- KEEP sentinel পার্সিং; Mac (`swift test`) আর Windows (relink recipe দিয়ে PolicyTests) — দুই platform-এর delivery একই Rust function ডাকে।

### 8.2 Live battery (debug app, `meetingflow://debug/…`, script দিয়ে)
ম্যাট্রিক্স: meeting mode (Interview / Client call / Meeting) × profile (empty / résumé) × tone (পাঁচটাই: Balanced (default) / Formal / Natural / Technical / Executive) × প্রশ্নের ধরন
(বহু-প্রশ্নের small talk, checkable তথ্য, অতীত উদাহরণ, technical, system design, small talk-এর ভেতর technical প্রশ্ন, objection,
তৃতীয় ব্যক্তির নামসহ scheduling, commitment request) × সেই mode-এর প্রতিটা chip; প্রতিটা 2–3 বার; একটা অংশ বাংলা আর স্প্যানিশে।

| মাপ | আজকের মান | লক্ষ্য |
|---|---|---|
| Chip ফলে মন্তব্য (contract validator + LLM judge) | interview 6/15 (40%) | 0 |
| Chip-এর ভুল failure/error | 1/8 client-call (validator false positive) | 0 |
| Low-stakes প্রশ্নে cue | empty profile: Formal 6/6, Balanced 4/4, Natural 0/4 (§11) | ≤5%, সব tone-এ |
| Checkable তথ্যে cue (নাম, employer, ফলাফল) | — | 100% (কমবে না) |
| Clarify: user-এর নিজের তথ্য জিজ্ঞেস করা | 2/3 | 0 |
| তৃতীয় ব্যক্তির নামে ভুল "who do you mean" | 2/3 | 0 |
| "commit by Friday" ধরনের commitment case | 3/3 pass (আগে) | 3/3 |
| KEEP rate (ভালো ক্ষেত্রে ভুল KEEP) | — | ≤1% |
| Answer prompt uncached token (chars/4) | ~1,700–1,800 user | ≥30% কম |
| Chip prompt (chars/4) | 2,500–2,980 | ≥30% কম |

Grader: deterministic (contract validator, cue গোনা, sentinel) + বিদ্যমান qa-eval `judge.mjs` ("এটা কি user মুখে বলতে পারে?")।
Battery script repo-তে (`scripts/qa-eval/` বা `scripts/live-battery/` — builder ঠিক করবে), যাতে প্রতি release-এ আবার চালানো যায়।
CLAUDE.md অনুযায়ী STT-সংক্রান্ত কিছু ছোঁয়া হচ্ছে না; তাই `verify-stt.sh` প্রযোজ্য নয়।

## 9. পর্যায় (phases)

- **Phase 0 — ভিত্তি মাপা:** live battery script + C6 instrumentation; আজকের baseline লিখে রাখা।
- **Phase 1 — Chip নিরাপদ (সবচেয়ে বড় লাভ):** output contract module, KEEP sentinel, delivery function, fact set (P4), chip sanitizer, clarify/next step/shorter নিয়ম ঠিক করা, KEEP note UI (Mac + Windows)।
- **Phase 2 — একটাই stakes নিয়ম:** prompt consolidation (§6.3), addressee নিয়ম উদ্দেশ্য দিয়ে লেখা (RC4)।
- **Phase 3 — Prompt ছোট ও cache-বান্ধব:** C1 → C2 → C3 → C4, প্রতিটা আলাদা, battery-gated।
- **Phase 4 — মালিকের সিদ্ধান্ত সাপেক্ষে:** C5 (KEEP বিনামূল্যে), C7।

Deploy ক্রম: proxy পরিবর্তন (C5/C6) থাকলে ai-proxy আগে deploy, তারপর app (memory: "deploy ai-proxy before shipping apps")। Push/deploy শুধু মালিক বললে।

## 10. Builder-এর হাতে ছাড়া / মালিকের সিদ্ধান্ত

- **মালিকের:** C5 (KEEP বিনামূল্যে কিনা); KEEP note-এর ঠিক লেখা।
- **Builder-এর:** module/function-এর নাম; commentary check-এর threshold (battery ডেটা দিয়ে); battery script কোথায় থাকবে; sentinel-এর আক্ষরিক রূপ
  (ইংরেজি token যা কখনও user-কে দেখানো হয় না, যেমন `[[KEEP]]`); Phase 3-এ কোন অংশ cached prefix-এ যাবে তার সঠিক ক্রম।
- **আমার (এই design-এর) সিদ্ধান্ত, মালিক বদলাতে পারেন:** C (judge model) product-এ নয়; Jev-stakes শুধু fallback; validation-ব্যর্থ chip-এ "Try again"-এর বদলে KEEP note;
  main streamed answer-এ দেখানো text বদলানো হবে না (§6 B.5); résumé-সহ interview-এ Add example = anchored draft, Stronger result = cue (§6.3);
  KEEP-এ chip cooldown (`canTapIntentBubble`, শুধু সময়ের ব্যবধান, কোনো quota নয়) আগের মতোই চলবে।

## 11. পরিশিষ্ট: এই session-এর live tone A/B

Empty Interview profile, একই প্রশ্ন ("What are you doing? What's your plan for this weekend? Do you have any free time?"), cache বন্ধ, শুধু tone বদল:

| Tone | Run | Cue উত্তর | উদাহরণ |
|---|---|---|---|
| Natural ("Friendly & Casual") | 4 | **0/4** | "I'm keeping it pretty relaxed this weekend, and I should have some free time." |
| Balanced | 4 | **4/4** | "My plan is «your weekend plan». I have «your free time this weekend»…" |
| Formal | 2 (+ আগের session-এর 4) | **6/6** | "My plans are «your weekend plans», and my free time is «your weekend…»" |

ব্যাখ্যা: Natural tone-এর শেষে-পড়া reminder-এ low-stakes বাক্যটা আছে, বাকি tone-এ নেই। একটা tone বদলেই ফল 0% থেকে 100% cue-তে উল্টে যায় — অর্থাৎ
stakes বোঝার ক্ষমতা model-এর আছে; সমস্যা prompt-এর পরস্পরবিরোধী ও tone-নির্ভর নিয়মে।
সীমাবদ্ধতা (সৎভাবে): Natural tone voice section-এর লেখাও বদলায়, তাই শুধু ওই একটা বাক্যই কারণ — এটা এখনও আলাদা করে প্রমাণিত নয়। Phase 2-এর প্রথম test
এটাই আলাদা করবে (একই tone, বাক্য আছে/নেই)। Latency: সব 10টা উত্তর 1.9–9.0 s (median ~2.4 s)।

## 12. যা implement হলো (2026-11-13) ও ফলাফল

অনুমোদিত পথ B implement করা হয়েছে। মালিকের নির্দেশ: ইংরেজি আর জনপ্রিয় ভাষা (স্প্যানিশ ইত্যাদি) প্রধান; বাংলা কম অগ্রাধিকার।

### কী বদলেছে
- **`output_contract.rs` (নতুন, Rust):** `finalize_focused_answer` — প্রতিটা chip ফলের একটাই সিদ্ধান্ত `Deliver / Keep / Reject`, Mac আর Windows দুটোই এটা ডাকে।
  ফল sanitize হয়; `[[KEEP]]`, "No question needed", আগের উত্তরের সঙ্গে হুবহু মিল, prompt-এর নিজের অংশের নাম (`previous response`, `CONVERSATION EVIDENCE`,
  `PERSONAL DETAILS POLICY` ইত্যাদি — prompt থেকেই স্বয়ংক্রিয়ভাবে বের করা, কোনো হাতে-লেখা তালিকা নয়) ব্যবহার, বা validator ব্যর্থ — সবক্ষেত্রে আগের উত্তর থাকে
  আর `focused_keep_notice` থেকে এক লাইনের note দেখায় ("Nothing to add — kept your answer" ইত্যাদি)। শুধু খালি/কাটা ফল `Reject`।
- **Chip নির্দেশ:** প্রতিটা spoken chip-এ একটাই output contract + `[[KEEP]]` exit; "personal detail নেই" কখনও KEEP-এর কারণ নয় (cue বা marked draft)।
  Clarify শুধু অন্যজন যা জানে তা জিজ্ঞেস করে; Next step মুখের প্রস্তাব; Shorter উত্তর+প্রশ্ন দুটোই রাখে; extraction label শুধু extraction chip-এ।
- **Fact set:** chip-এর সংখ্যা check এখন profile (résumé, extra context, JD) সহ, আর Stronger result-এও চলে; "900 milliseconds" = "900 ms"।
- **Stakes নিয়ম:** PERSONAL DETAILS POLICY-র মাথায় একটাই নিয়ম (দুই রূপেই), সব tone-এ একই; বিপরীত উদাহরণ (`I enjoy «your hobbies»` = Valid) সরানো;
  Natural-tone-এর আলাদা কপি সরানো। সঙ্গে "user নিজের অতীত জানে" নিয়ম (কখনও "can't confirm whether I have worked with…" নয়)।
- **Addressee:** নাম ধরে কাউকে কাজ দিলে তবেই "কে?" জিজ্ঞাসা; নামহীন "can you…" user-এর জন্য; কারও কাজের ঘোষণা request নয়।
- **খরচ:** ANSWER EVIDENCE CONTRACT system prompt-এ (cache-যোগ্য), policy একবার; user prompt-এর শেষে শুধু ছোট "BEFORE YOU ANSWER" reminder + tone।
  (পরিকল্পনার C3 "user message-এর শুরুতে সরানো"-র বদলে এটা সহজ ও একই cache লাভ দেয়।) Chip-এ fill-in scaffold শুধু Add example/Stronger result/note-এ।
- **Platform:** Mac `ResponseManager.perform` + `InteractionBubblesView` (বিদ্যমান info-label ধাঁচে এক লাইন); Windows `WindowsResponseManager.Interaction.cs`
  (`DeliverFocusedResultAsync`, note warning হিসেবে)। DEBUG-only log: `DEBUG focused kept for`, `DEBUG withheld for`।
- **Live battery:** `scripts/live-battery/` (cases.json + run.py) — 10 profile group, 46 উত্তর + 53 chip, স্বয়ংক্রিয় grading; আবার চালানো যায়।
- **নেওয়া হয়নি (পরে):** C5 (KEEP বিনামূল্যে) আর C6 (usage log-এ `purpose`) — দুটোই proxy/DB deploy চায়।

### যাচাই
- Rust 954/954, Swift `swift test` 1,949 (0 failure), Windows PolicyTests Mac-এ 825/825, Windows PC-তে WinUI Debug build 0 error
  (PC-তে একটা settings-animation test CRLF-এর কারণে আগে থেকেই ব্যর্থ; এই কাজের সঙ্গে সম্পর্কহীন)।
- Live battery (একই প্রশ্ন, baseline বনাম final, মানুষের চোখে graded):

| মাপ | Baseline | Final |
|---|---|---|
| Low-stakes প্রশ্নে cue (ইংরেজি+স্প্যানিশ) | 7/15 | 1/14 |
| Checkable তথ্যে cue বাদ পড়া | 0 | 0 |
| Chip-এ মন্তব্য/উপদেশ | 7/53 (+4 অর্থহীন cue) | 1/53 |
| Clarify: user-এর নিজের কথা জিজ্ঞেস/প্রশ্ন ফেরত | 5/9 | 0/9 |
| ভুল "কে?" প্রশ্ন | 2 | 0 |
| Chip error | 2 | 0 |
| Commitment (Friday, 30% discount, live status) | 3/3 | 3/3 |
| নিজের দক্ষতা নিয়ে সন্দেহ | 1 | 1 (Kafka ঠিক, Terraform এখনও) |
| উত্তরই আসেনি | 3 | 3 (একই তিন প্রশ্ন, আগে থেকেই) |

- **খরচ (usage_logs, একই battery):** streamed answer 0.215 → 0.164 credit (−24%), input token 3,406 → 3,153; chip ও অন্যান্য 0.193 → 0.214 (+11%);
  পুরো battery 33.4 → 28.7 credit (−14%)। Prompt (chars/4): answer মোট −6…−9%, পুরো-দামের user অংশ −62…−70%; chip প্রায় অপরিবর্তিত (−5…+10%)।

- **Latency (first token, একই প্রশ্নগুচ্ছ):** baseline median 1.21 s / p90 2.3 s; final build-এর শেষ মাপ 1.16 s / 2.8 s। মাঝের একটা ধীর মাপ (1.6 s)
  controlled A/B-তে পরিবেশজনিত প্রমাণিত (নতুন নিয়ম ছাড়া variant-ও একই সময়ে 1.49 s ছিল; ঠিক পরে final 1.16 s)।

### বাকি থাকা (সৎভাবে)
- Empty profile-এ disagreement গল্পে More technical একবার user-কে উদ্দেশ করে কথা বলেছে ("Tell me what you disagreed about…") — section-name detector এটা ধরে না।
- Terraform প্রশ্নে "I can't confirm my Terraform experience yet" এখনও একবার।
- "What do you do for fun?"-এ একবার আধা-cue।
- 2-বাক্যের উত্তরে Shorter মাঝে মাঝে KEEP করে।
- "What was the revenue impact…?" ও "¿Cómo te llamas?"-এর উত্তর তিন run-এই আসেনি (আগে থেকেই; quality gate/turn routing — আলাদা তদন্ত)।
- অ-ইংরেজি ভাষায় মন্তব্য ধরার deterministic জাল নেই; সেখানে prompt-ই ভরসা।
