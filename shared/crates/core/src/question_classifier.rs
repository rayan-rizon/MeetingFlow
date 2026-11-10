//! Question + intent classification using regex pattern matching.
//!
//! Faithful port of the deterministic parts of `QuestionClassifier.swift`.
//!
//! Parity contract:
//! - `classify_question` mirrors Swift `classify()` regex pass EXACTLY: same
//!   patterns, same category order (first match wins). It returns `Unknown` when
//!   no regex matches — the Swift wrapper then runs its native NaturalLanguage
//!   (NLTagger) fallback, which stays platform-side (no faithful Rust equivalent).
//! - `classify_intent` mirrors Swift `classifyIntent()` exactly (fully
//!   deterministic — regex + punctuation only).
//!
//! Any change here MUST keep the pattern lists and ordering in lockstep with
//! QuestionClassifier.swift, or classification will diverge between platforms.

use once_cell::sync::Lazy;
use regex::{Regex, RegexSet};

use crate::models::{QuestionCategory, UtteranceIntent};

// ─────────────────────────────────────────────
// MARK: - Category Pattern Sets (compiled once)
// ─────────────────────────────────────────────

static BEHAVIORAL_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)tell me about a time",
        r"(?i)give me an example",
        r"(?i)describe a situation",
        r"(?i)have you ever",
        r"(?i)walk me through a (time|situation|scenario)",
        r"(?i)can you share an example",
        r"(?i)what did you do when",
        r"(?i)how did you handle",
        r"(?i)talk about a time",
        r"(?i)tell me about your experience with",
        // Superlative experience prompts are the most common behavioral form
        // in real interviews and were classified Unknown, which also gave
        // them the short answer band.
        r"(?i)(tell me about|describe|walk me through|what (is|was)) (the|a|an|your) (hardest|toughest|biggest|worst|best|most (difficult|challenging|complex|interesting|impactful|stressful)|proudest|favou?rite)",
        r"(?i)\b(a|the) time (when )?you\b",
        r"(?i)(tell me about|describe) (a|an) (project|situation|mistake|failure|conflict|decision|incident|challenge|disagreement)",
        r"(?i)(decision|mistake) (that )?you (regret|made)",
    ])
    .expect("behavioral patterns should compile")
});

static TECHNICAL_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)how does .* work",
        r"(?i)explain .*(algorithm|pattern|concept|protocol|data structure|difference)",
        r"(?i)explain (the )?(difference|how|what|big)",
        r"(?i)what is (the difference between|a|an)",
        r"(?i)implement",
        r"(?i)write (a|an|the) (function|class|method|algorithm)",
        r"(?i)what (is|are) .*(complexity|big.?o)",
        r"(?i)debug",
        r"(?i)optimize",
        r"(?i)what (happens|would happen) (when|if)",
        r"(?i)time complexity",
        r"(?i)(code|coding) (challenge|problem|question)",
        r"(?i)(unit|integration) test",
    ])
    .expect("technical patterns should compile")
});

// P2: System Design — separated from technical for targeted prompting.
static SYSTEM_DESIGN_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)design a (system|service|api|database|platform|architecture)",
        r"(?i)how would you (design|architect|build|scale)",
        r"(?i)(system|software|high.?level) design",
        r"(?i)(scalab|distribut|microservice|load balanc)",
        r"(?i)design (an|a) .*(that handles|for|to support)",
        r"(?i)draw (a|the) (architecture|diagram|flow)",
    ])
    .expect("system design patterns should compile")
});

static SITUATIONAL_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)what would you do if",
        r"(?i)how would you handle",
        r"(?i)if you (were|had to)",
        r"(?i)imagine you",
        r"(?i)suppose",
        r"(?i)hypothetically",
        r"(?i)what would you do in",
        r"(?i)how would you approach",
    ])
    .expect("situational patterns should compile")
});

// P2: Case Study — real-world problem-solving scenarios.
static CASE_STUDY_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)(case study|business case|scenario analysis)",
        r"(?i)let'?s (work|walk) through (a|this) (scenario|problem|case)",
        r"(?i)(consider|analyze) (this|the following) (situation|scenario|case)",
        r"(?i)(estimate|calculate|figure out) (how many|how much|the number)",
        r"(?i)(market sizing|fermi|estimation) (question|problem)",
        r"(?i)break down (this|the) problem",
    ])
    .expect("case study patterns should compile")
});

static COMPETENCY_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)what (are|is) your (greatest|biggest|main) (strength|weakness|challenge)",
        r"(?i)\byour (\w+ )?(strengths?|weakness(es)?)\b",
        r"(?i)what (drew|attracted|brings|brought|led) you (to|here)",
        r"(?i)why (did |do )?you (apply|applied|chose|picked|want to (work|join))",
        r"(?i)why (this|our) (company|role|team|position)",
        r"(?i)how do you (handle|deal with|manage) (stress|pressure|conflict|failure)",
        r"(?i)what motivates you",
        r"(?i)where do you see yourself",
        r"(?i)why (do you want|are you interested|should we hire)",
        r"(?i)what (are|is) your (goal|plan|vision)",
        r"(?i)tell me about yourself",
        r"(?i)why (this company|us|here|are you leaving)",
        r"(?i)(salary|compensation|pay) expectation",
    ])
    .expect("competency patterns should compile")
});

// P2: Culture Fit — team dynamics, values, work style.
static CULTURE_FIT_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)how would your (coworkers|colleagues|team|manager|boss) describe you",
        r"(?i)what (kind|type) of (work environment|culture|team) (do you|would you)",
        r"(?i)what (are|is) your (work style|leadership style|management style)",
        r"(?i)how do you (collaborate|communicate|work with)",
        r"(?i)what do you value (most|in a)",
        r"(?i)(culture|values|mission) (fit|alignment|matter)",
        r"(?i)describe your (ideal|perfect) (workplace|team|role)",
        r"(?i)what's important to you in a (job|role|company|workplace)",
    ])
    .expect("culture fit patterns should compile")
});

static SMALL_TALK_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)how are you",
        r"(?i)nice to meet",
        r"(?i)how was your",
        r"(?i)good (morning|afternoon|evening)",
        r"(?i)thank(s| you)",
        r"(?i)any questions for (us|me)",
        r"(?i)that('s| is) all",
        // Pleasantries and check-ins about the moment. Each is bounded by the
        // end of the sentence (or a short fixed tail) so a work question that
        // merely starts the same way ("what are you doing to improve
        // coverage", "how is it going with the migration") is not caught.
        r"(?i)\bwhat(?:['’]?s| is)\s+up(?:\s+with you)?(?:\s+(?:today|man|dude|buddy|guys))?\s*(?:[?.!,]|$)",
        r"(?i)\bwhat are you (?:up to|doing)(?:\s+(?:right now|now|today|tonight|these days|at the moment|lately))?\s*(?:[?.!,]|$)",
        r"(?i)\bhow(?:['’]?s| is) (?:it going|everything|life)(?:\s+(?:today|so far|with you|over there))?\s*(?:[?.!,]|$)",
        r"(?i)\bhow are (?:things|you doing)(?:\s+(?:today|going|with you|over there|on your end))?\s*(?:[?.!,]|$)",
        r"(?i)\bhow have you been(?:\s+(?:lately|doing|recently))?\s*(?:[?.!,]|$)",
        r"(?i)\bhow(?:['’]?s| is) your (?:day|week|morning|afternoon|evening|weekend)(?:\s+(?:going|been))?(?:\s+so far)?\s*(?:[?.!,]|$)",
        r"(?i)\b(?:plans?|doing|up to)\s+(?:anything\s+|something\s+|much\s+)?(?:fun\s+)?(?:for|over|this|during)\s+(?:the\s+|this\s+|your\s+|next\s+)?(?:weekend|holidays?|vacation|break)\s*(?:[?.!,]|$)",
        r"(?i)\b(?:weekend|holiday|vacation)\s+plans\s*(?:[?.!,]|$)",
        r"(?i)\b(?:how(?:['’]?s| is) the weather|what(?:['’]?s| is) the weather like)(?:\s+(?:there|today|where you are|over there))?\s*(?:[?.!,]|$)",
        r"(?i)\b(?:nice|lovely|beautiful|terrible|awful|crazy) weather\b",
    ])
    .expect("small talk patterns should compile")
});

static ROLEPLAY_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)pretend",
        r"(?i)role.?play",
        r"(?i)act as",
        r"(?i)you are now",
    ])
    .expect("roleplay patterns should compile")
});

// ─────────────────────────────────────────────
// MARK: - Intent Pattern Sets (compiled once)
// ─────────────────────────────────────────────

static ACKNOWLEDGEMENT_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)^(thanks|thank you|sounds good|got it|makes sense|perfect|great|awesome|well done|right|okay|ok|alright|sure|fine)\b",
        r"(?i)\b(that works|works for me|understood|noted|all good|looks good)\b",
    ])
    .expect("acknowledgement patterns should compile")
});

static CHECK_IN_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)\b(can you hear me|hear me properly|are you there|ok with this|okay with this|does that make sense|are you with me|following so far|is this speed okay|is that okay)\b",
    ])
    .expect("check-in patterns should compile")
});

static INSTRUCTION_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)^(pause|hold on|wait|take a look|let me know|please share|please send|write down|put that|keep going|continue|stop there|move on)\b",
        r"(?i)\b(let me know|please|comment below|in the comments|follow up with)\b",
    ])
    .expect("instruction patterns should compile")
});

static SCHEDULING_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)\b(next week|tomorrow|later today|this afternoon|monday|tuesday|wednesday|thursday|friday|schedule|reschedule|calendar|start from|start next|follow up next|we can start|let's start)\b",
    ])
    .expect("scheduling patterns should compile")
});

static QUESTION_LEAD_PATTERNS: Lazy<RegexSet> = Lazy::new(|| {
    RegexSet::new([
        r"(?i)^(what|why|how|when|where|who|which)\b",
        r"(?i)^(can|could|would|will|do|does|did|are|is|am|have|has|had|should)\b",
        // Spoken requests often omit a question mark. These are still prompts
        // that require an answer, even when politeness also matches the broad
        // instruction pattern below (for example, "Please explain …").
        r"(?i)^(please\s+)?(explain|describe|define|compare|summarize|outline|list|name|tell me|walk me through|give me)\b",
        // Spoken work requests: "Write a function that reverses a list" is the
        // interviewer's question. Read as a statement it got "that's an
        // implementation task for the engineering team".
        r"(?i)^(please\s+)?(write|implement|code|sketch|draft)\s+(me\s+|us\s+)?(a|an|the|some)\b.*\b(function|program|script|query|class|method|algorithm|code|regex|test|sql|snippet|solution|loop|endpoint|api|pseudocode|cache|queue|stack|parser|limiter|iterator|structure)\b",
        r"(?i)^(please\s+)?(solve|design|optimi[sz]e)\s+(this|a|an|the)\b",
    ])
    .expect("question lead patterns should compile")
});

// ─────────────────────────────────────────────
// MARK: - Public API
// ─────────────────────────────────────────────

/// Classify the given text into a `QuestionCategory` using the regex pass only.
///
/// Mirrors Swift `classify()` order exactly (first match wins). Returns `Unknown`
/// when nothing matches — the Swift caller then applies the native NLTagger
/// fallback. WinUI callers should apply their own platform fallback (or treat
/// Unknown as "General").
#[uniffi::export]
pub fn classify_question(text: &str) -> QuestionCategory {
    let normalized = text.to_lowercase();

    // Order MUST match QuestionClassifier.swift `patterns` array (first match wins).
    let ordered_patterns: [(&RegexSet, QuestionCategory); 9] = [
        (&BEHAVIORAL_PATTERNS, QuestionCategory::Behavioral),
        (&TECHNICAL_PATTERNS, QuestionCategory::Technical),
        (&SYSTEM_DESIGN_PATTERNS, QuestionCategory::SystemDesign),
        (&SITUATIONAL_PATTERNS, QuestionCategory::Situational),
        (&CASE_STUDY_PATTERNS, QuestionCategory::CaseStudy),
        (&COMPETENCY_PATTERNS, QuestionCategory::Competency),
        (&CULTURE_FIT_PATTERNS, QuestionCategory::CultureFit),
        (&SMALL_TALK_PATTERNS, QuestionCategory::SmallTalk),
        (&ROLEPLAY_PATTERNS, QuestionCategory::Roleplay),
    ];

    ordered_patterns
        .iter()
        .find(|(patterns, _)| patterns.is_match(&normalized))
        .map(|(_, category)| *category)
        .unwrap_or(QuestionCategory::Unknown)
}

/// Classify the conversational intent of a turn.
///
/// Faithful port of Swift `classifyIntent(_:category:)`. Pass the question
/// category from `classify_question` (use `Unknown` when none) — only the
/// `SmallTalk` branch consults it. Fully deterministic.
#[uniffi::export]
pub fn classify_intent(text: &str, category: QuestionCategory) -> UtteranceIntent {
    let normalized = normalize(text);

    if normalized.is_empty() {
        return UtteranceIntent::Filler;
    }
    // A question that opens with an interruption word is still a question.
    // "Wait — at ingest, or in the nightly job?" matched the instruction
    // pattern on `^wait` and was answered with "go ahead" instead of the
    // answer, because the instruction guidance says to signal readiness and
    // explicitly not to address the topic. Interruptions in real meetings open
    // with exactly these words, so the question test has to win.
    let is_question = looks_like_full_question(&normalized);
    if let Some(intent) = pattern_intent(&normalized) {
        if !(is_question && intent == UtteranceIntent::Instruction) {
            return intent;
        }
    }
    if ACKNOWLEDGEMENT_PATTERNS.is_match(&normalized) && !is_question {
        return UtteranceIntent::Acknowledgement;
    }
    if is_question {
        return UtteranceIntent::Question;
    }
    if category == QuestionCategory::SmallTalk {
        return UtteranceIntent::Acknowledgement;
    }
    UtteranceIntent::Statement
}

/// The intents resolved purely by a pattern match, in Swift-parity order.
fn pattern_intent(normalized: &str) -> Option<UtteranceIntent> {
    if CHECK_IN_PATTERNS.is_match(normalized) {
        return Some(UtteranceIntent::CheckIn);
    }
    if SCHEDULING_PATTERNS.is_match(normalized) {
        return Some(UtteranceIntent::Scheduling);
    }
    if INSTRUCTION_PATTERNS.is_match(normalized) {
        return Some(UtteranceIntent::Instruction);
    }
    None
}

// ─────────────────────────────────────────────
// MARK: - Helpers (mirror Swift private helpers)
// ─────────────────────────────────────────────

/// Openers that carry no meaning of their own. Interviewers almost never start
/// a question cold: "Okay, so what's your biggest weakness", "Awesome. Tell me
/// about a time you failed", "and why are you leaving". Testing only the first
/// word read all of those as acknowledgements or statements, and a turn read
/// that way is dropped on the device without an answer.
pub(crate) static DISCOURSE_OPENER: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r"(?i)^(?:(?:so|and|but|okay|ok|right|alright|all right|well|now|um+|uh+|er+|hmm+|great|awesome|cool|perfect|nice|good|yeah|yes|yep|sure|fine|thanks|thank you|then|also|actually|anyway|lovely|excellent|got it|makes sense|sounds good)\b[\s,.!:;—–-]*)+",
    )
    .expect("discourse opener pattern should compile")
});

/// Answer-seeking requests that are phrased as statements.
static INDIRECT_REQUEST: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r"(?i)^(?:i'?d like (?:you )?to (?:hear|know|understand|describe|explain|tell|walk|talk|go)|i want (?:you )?to (?:hear|know|understand|describe|explain|tell|walk)|i'?d love to (?:hear|know|understand)|i'?m curious (?:about|how|what|why|whether|if|to)|i was wondering (?:how|what|why|whether|if)|i'?m interested in (?:hearing|knowing|how|what|why))\b",
    )
    .expect("indirect request pattern should compile")
});

/// Statements that still expect the candidate to respond. Interviewers push
/// back, ask for depth, set up scenarios, open topics and hand over at the end
/// without a question mark; all of these were routed "ignore" as ordinary
/// statements, so the candidate got no help at exactly the hardest moments.
static RESPONSE_PROMPT: Lazy<Regex> = Lazy::new(|| {
    Regex::new(concat!(
        r"(?i)^(?:",
        // Topic prompts.
        r"let'?s (?:talk|chat) about|let'?s (?:dig|dive|go) (?:into|deeper)|i'?d like to (?:talk|chat|discuss|dig|dive|focus)",
        // Requests for more depth.
        r"|tell me more|say more|go deeper|elaborate|expand on|give me (?:an|a|some) (?:example|specifics?)",
        r"|i'?m looking for (?:more )?(?:specifics|details?|detail|an example|something more|numbers)",
        r"|(?:that'?s|that is|it'?s|this is) (?:a bit |a little |too |pretty |very |quite )*(?:high.?level|vague|generic|abstract|hand.?wavy)",
        // Pushback and challenges.
        r"|i'?m not (?:sure|convinced) (?:that|this|it|your|you|about|how|if|whether)|i disagree|i don'?t (?:agree|buy|see how|see why)",
        r"|i don'?t think (?:that|this|it|your|you|the|we)|that (?:doesn'?t|won'?t|wouldn'?t|can'?t) (?:work|scale|hold)",
        r"|i'?d push back|my concern (?:is|would be)|i worry (?:that|about)|that seems (?:risky|expensive|slow|fragile|like overkill)",
        // Scenario set-ups.
        r"|imagine|suppose|let'?s say|picture this|assume that",
        // Hand-overs: the other side is done and it is the listener's turn.
        r"|(?:that'?s|those are|that was) (?:all|it for) (?:the |my |our )?questions|that'?s everything (?:from|on) my side",
        r"|(?:it'?s )?your turn|over to you|the floor is yours|any questions (?:for|about)|feel free to ask|ask me anything|happy to answer",
        r")\b",
    ))
    .expect("response prompt pattern should compile")
});

/// A relative clause hanging off a statement: "we moved offices, which was an
/// adventure", "my manager, who is great". Only applied to clauses after the
/// first and only when nothing in the turn is marked as a question.
static RELATIVE_CLAUSE: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)^(?:which|who|whom|whose|where|when) (?:was|is|are|were|has|had|have|we|i|they|he|she|it|you|made|makes|meant|means)\b")
        .expect("relative clause pattern should compile")
});

/// A clause that opens with a WH-word but is declarative: "so what we do here
/// is payments", "how we work is async". Only applied to clauses reached by
/// stripping an opener, where no question mark confirms the reading.
static DECLARATIVE_WH: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)^(?:what|how|where|when|why|who)\s+(?:i|we|they|he|she|it|this|that|our|my)\b")
        .expect("declarative wh pattern should compile")
});

/// Question leads for a clause found behind an opener. An auxiliary only counts
/// with a subject after it: "so can you walk me through it" is a question,
/// "sure, will do" and "yeah, do that" are not.
static CLAUSE_QUESTION_LEAD: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r"(?i)^(?:(?:what|why|how|when|where|who|which)\b|(?:please\s+)?(?:explain|describe|define|compare|summarize|outline|list|name|tell me|tell us|walk me through|walk us through|give me|give us|talk me through|talk about)\b|(?:can|could|would|will|do|does|did|should|have|has)\s+(?:you|we|i|they|he|she|your|anyone|someone|anybody)\b|(?:are|is|am|were|was)\s+(?:you|we|i|they|he|she|it|there|your|the|this|that|anyone|someone|anybody)\b)",
    )
    .expect("clause question lead pattern should compile")
});

/// Mirrors Swift `looksLikeFullQuestion`: a literal '?' or a question-lead word,
/// tested on every clause once any filler opener has been removed.
fn looks_like_full_question(text: &str) -> bool {
    // Full-width '？' (Chinese, Japanese) and Arabic '؟' end questions too.
    if text.contains(['?', '？', '؟']) || QUESTION_LEAD_PATTERNS.is_match(text) {
        return true;
    }
    text.split(['.', '!', ';', ':', '—', '–', ',', '-'])
        .map(str::trim)
        .filter(|clause| !clause.is_empty())
        .enumerate()
        .any(|(index, clause)| {
            let core = DISCOURSE_OPENER.replace(clause, "");
            let core = core.trim();
            if core.is_empty() {
                return false;
            }
            if INDIRECT_REQUEST.is_match(core) || RESPONSE_PROMPT.is_match(core) {
                return true;
            }
            if index > 0 && RELATIVE_CLAUSE.is_match(core) {
                return false;
            }
            CLAUSE_QUESTION_LEAD.is_match(core) && !DECLARATIVE_WH.is_match(core)
        })
}

fn normalize(text: &str) -> String {
    text.to_lowercase()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

#[cfg(test)]
mod response_prompt_tests {
    use super::*;

    #[test]
    fn statements_that_expect_a_reply_are_answerable() {
        for text in [
            "Let's talk about your experience with distributed systems.",
            "I'm not sure that approach would scale to millions of users.",
            "That answer is a bit too high level. I'm looking for specifics.",
            "I disagree, I think microservices add too much overhead for a team our size.",
            "Imagine our checkout service starts timing out during a big sale.",
            "Great, that's all the questions I have from my side.",
            "Okay, tell me more about that migration.",
            "Hmm, that won't scale past one region.",
            "Your turn, any questions for me.",
            "Okay, over to you.",
            "Feel free to ask me anything about the role.",
        ] {
            assert_eq!(classify_intent(text, QuestionCategory::Unknown), UtteranceIntent::Question, "{text}");
        }
    }

    #[test]
    fn narration_and_acknowledgements_stay_quiet() {
        for (text, expected) in [
            ("Let me give you some background on the team. We're twelve engineers across two time zones.", UtteranceIntent::Statement),
            ("Interesting, go on.", UtteranceIntent::Statement),
            ("Okay.", UtteranceIntent::Acknowledgement),
            ("Hmm, I see.", UtteranceIntent::Statement),
            ("We moved offices last year, which was a whole adventure.", UtteranceIntent::Statement),
            ("I report to Priya, who is our head of platform.", UtteranceIntent::Statement),
            ("We mostly use Go and Kafka here.", UtteranceIntent::Statement),
        ] {
            assert_eq!(classify_intent(text, QuestionCategory::Unknown), expected, "{text}");
        }
    }
}

#[cfg(test)]
mod interruption_tests {
    use super::*;

    /// Interruptions in meetings open with the same words as instructions.
    /// Classifying them as instructions routes them to "signal readiness only —
    /// do NOT start answering", so a direct clarifying question came back as
    /// "go ahead" instead of the answer.
    #[test]
    fn an_interrupting_question_is_a_question() {
        for text in [
            "Wait — at ingest, or in the nightly job?",
            "Hold on, which region ships first?",
            "Wait, is that the same number you gave the board?",
            "Stop there — how many are left?",
        ] {
            assert_eq!(
                classify_intent(text, QuestionCategory::Unknown),
                UtteranceIntent::Question,
                "{text}"
            );
        }
    }

    /// A genuine instruction that is not a question still classifies as one.
    #[test]
    fn a_plain_instruction_is_still_an_instruction() {
        for text in [
            "Hold on a second.",
            "Wait for the deploy to finish.",
            "Let me know once it lands.",
            "Move on to the next item.",
        ] {
            assert_eq!(
                classify_intent(text, QuestionCategory::Unknown),
                UtteranceIntent::Instruction,
                "{text}"
            );
        }
    }

    #[test]
    fn a_spoken_work_request_is_a_question_to_answer() {
        for text in [
            "Write a function that reverses a linked list.",
            "Write a function in Python that reverses a linked list.",
            "Please implement an LRU cache.",
            "Design a rate limiter for a public API.",
            "Solve this problem: two sum.",
        ] {
            assert_eq!(
                classify_intent(text, QuestionCategory::Unknown),
                UtteranceIntent::Question,
                "{text}"
            );
        }
    }

    #[test]
    fn a_workplace_assignment_stays_an_instruction_or_statement() {
        for text in ["Write up the notes after the call.", "Please design the invite by Friday"] {
            assert_ne!(
                classify_intent(text, QuestionCategory::Unknown),
                UtteranceIntent::Question,
                "{text}"
            );
        }
    }

    #[test]
    fn a_polite_answer_request_is_a_question_without_punctuation() {
        for text in [
            "Please explain how a meeting assistant should protect user privacy during screen capture, and give three practical safeguards.",
            "Describe the trade-offs of local and cloud transcription",
            "Walk me through the rollout plan",
            "Give me three practical safeguards",
        ] {
            assert_eq!(
                classify_intent(text, QuestionCategory::Unknown),
                UtteranceIntent::Question,
                "{text}"
            );
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Assert every text classifies to the expected category.
    fn assert_all_classify(texts: &[&str], expected: QuestionCategory) {
        for text in texts {
            assert_eq!(classify_question(text), expected, "{text}");
        }
    }

    #[test]
    fn common_interview_phrasings_get_a_category() {
        for (text, expected) in [
            ("Tell me about the hardest production incident you have handled.", QuestionCategory::Behavioral),
            ("Alright. Next one. What is the most complex bug you have fixed?", QuestionCategory::Behavioral),
            ("What is a technical decision you regret, and what did you learn?", QuestionCategory::Behavioral),
            ("Describe a project you are proud of.", QuestionCategory::Behavioral),
            ("What are your strengths?", QuestionCategory::Competency),
            ("that common interview question, what are your strengths? Question", QuestionCategory::Competency),
            ("One, what's your biggest weakness?", QuestionCategory::Competency),
            ("Can you tell me what drew you to this company?", QuestionCategory::Competency),
            ("So first, can you tell me why you applied for this role?", QuestionCategory::Competency),
        ] {
            assert_eq!(classify_question(text), expected, "{text}");
        }
        // Unchanged: design and technical questions keep their categories.
        assert_eq!(classify_question("How would you design a rate limiter?"), QuestionCategory::SystemDesign);
        assert_eq!(classify_question("What is the difference between TCP and UDP?"), QuestionCategory::Technical);
    }

    #[test]
    fn test_behavioral_classification() {
        assert_all_classify(
            &[
                "Tell me about a time you led a team",
                "Can you give me an example of conflict resolution?",
            ],
            QuestionCategory::Behavioral,
        );
    }

    #[test]
    fn test_technical_classification() {
        assert_all_classify(
            &[
                "How does a hash map work?",
                "What is the time complexity of quicksort?",
                "Walk me through the coding challenge",
            ],
            QuestionCategory::Technical,
        );
    }

    #[test]
    fn test_system_design_classification() {
        assert_all_classify(
            &[
                "Design a system that handles 1M users",
                "How would you architect a chat service?",
            ],
            QuestionCategory::SystemDesign,
        );
    }

    #[test]
    fn test_case_study_classification() {
        assert_all_classify(
            &[
                "Let's work through a scenario together",
                "Estimate how many gas stations are in the city",
            ],
            QuestionCategory::CaseStudy,
        );
    }

    #[test]
    fn test_culture_fit_classification() {
        assert_all_classify(
            &[
                "How would your coworkers describe you?",
                "What is your work style?",
            ],
            QuestionCategory::CultureFit,
        );
    }

    #[test]
    fn test_competency_classification() {
        assert_all_classify(
            &["Tell me about yourself", "Why should we hire you?"],
            QuestionCategory::Competency,
        );
    }

    #[test]
    fn test_small_talk_classification() {
        assert_all_classify(&["How are you doing today?"], QuestionCategory::SmallTalk);
    }

    #[test]
    fn social_check_ins_about_the_moment_are_small_talk() {
        assert_all_classify(
            &[
                "Hey, what's up? What are you doing?",
                "What's up?",
                "Hey what is up with you",
                "So what are you up to?",
                "What are you doing right now?",
                "What are you up to these days?",
                "How's it going?",
                "How is it going today?",
                "How are things?",
                "How have you been?",
                "How's your day going?",
                "How's your week been so far?",
                "What's your plan for this weekend?",
                "Any plans for the weekend?",
                "Are you doing anything fun this weekend?",
                "Got any holiday plans?",
                "How's the weather over there?",
                "Crazy weather today, isn't it?",
            ],
            QuestionCategory::SmallTalk,
        );
    }

    #[test]
    fn work_questions_that_start_like_pleasantries_are_not_small_talk() {
        for text in [
            "What are you doing to improve test coverage?",
            "What's your plan for the migration?",
            "What's up with the failing build on main?",
            "How is it going with the migration to Postgres?",
            "How are things configured in the deploy pipeline?",
            "What are you doing about the latency regression?",
            "What do you do in your spare time?",
            "Do you have a plan for the weekend deploy?",
        ] {
            assert_ne!(classify_question(text), QuestionCategory::SmallTalk, "{text}");
        }
        // Unchanged by this broadening: still matched by the older pattern.
        assert_eq!(classify_question("How was your last project?"), QuestionCategory::SmallTalk);
    }

    #[test]
    fn test_unknown_when_no_regex_match() {
        // Regex pass returns Unknown; native NLTagger fallback handles these.
        assert_all_classify(
            &["Let's begin", "Tell me about the database you built"],
            QuestionCategory::Unknown,
        );
    }

    #[test]
    fn test_intent_filler_on_empty() {
        assert_eq!(
            classify_intent("   ", QuestionCategory::Unknown),
            UtteranceIntent::Filler
        );
    }

    #[test]
    fn test_intent_check_in() {
        assert_eq!(
            classify_intent("can you hear me ok", QuestionCategory::Unknown),
            UtteranceIntent::CheckIn
        );
    }

    #[test]
    fn test_intent_acknowledgement() {
        assert_eq!(
            classify_intent("thanks, that makes sense", QuestionCategory::Unknown),
            UtteranceIntent::Acknowledgement
        );
    }

    #[test]
    fn test_intent_question_beats_acknowledgement() {
        // "right, what is the plan?" — acknowledges then asks; '?' => question wins.
        assert_eq!(
            classify_intent("right, what is the plan?", QuestionCategory::Unknown),
            UtteranceIntent::Question
        );
    }

    #[test]
    fn test_intent_scheduling() {
        assert_eq!(
            classify_intent("let's start next week", QuestionCategory::Unknown),
            UtteranceIntent::Scheduling
        );
    }

    #[test]
    fn test_intent_statement_default() {
        assert_eq!(
            classify_intent(
                "the deployment finished cleanly",
                QuestionCategory::Technical
            ),
            UtteranceIntent::Statement
        );
    }

    #[test]
    fn test_intent_small_talk_to_acknowledgement() {
        assert_eq!(
            classify_intent("nice", QuestionCategory::SmallTalk),
            UtteranceIntent::Acknowledgement
        );
    }
}

#[cfg(test)]
mod spoken_opener_tests {
    use super::*;

    fn intent(text: &str) -> UtteranceIntent {
        classify_intent(text, classify_question(text))
    }

    #[test]
    fn questions_behind_filler_openers_are_questions() {
        for text in [
            "Okay so what's your biggest weakness",
            "Right, so explain the difference between a process and a thread.",
            "Awesome. Tell me about a time you failed.",
            "and why are you leaving your current job",
            "So what's the status of the Q3 roadmap",
            "So tell me a little bit about yourself",
            "Great, thanks. So can you walk me through your resume",
            "Um, uh, how would you design a rate limiter",
            "Now, I'd like you to describe your ideal team.",
            "So I'm curious how you handled that outage.",
            "Okay. I'd love to hear about your last project.",
            "Perfect. And do you have any questions for us",
        ] {
            assert_eq!(intent(text), UtteranceIntent::Question, "{text}");
        }
    }

    #[test]
    fn full_width_and_arabic_question_marks_are_questions() {
        for text in ["你能谈谈一个让你感到自豪的项目吗？", "プロジェクトについて話してもらえますか？", "هل يمكنك أن تخبرني عن مشروع تفخر به؟"] {
            assert_eq!(intent(text), UtteranceIntent::Question, "{text}");
        }
    }

    #[test]
    fn openers_alone_and_declaratives_are_not_questions() {
        for text in [
            "Okay, great, thanks",
            "Sure, will do",
            "Yeah, do that",
            "So what we do here is payments infrastructure.",
            "Okay, how we work is mostly async.",
            "Right, that makes sense",
        ] {
            assert_ne!(intent(text), UtteranceIntent::Question, "{text}");
        }
    }
}
