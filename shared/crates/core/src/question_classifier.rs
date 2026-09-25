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
    if text.contains('?') || QUESTION_LEAD_PATTERNS.is_match(text) {
        return true;
    }
    text.split(['.', '!', ';', ':', '—', '–', ',', '-'])
        .map(str::trim)
        .filter(|clause| !clause.is_empty())
        .any(|clause| {
            let core = DISCOURSE_OPENER.replace(clause, "");
            let core = core.trim();
            if core.is_empty() {
                return false;
            }
            if INDIRECT_REQUEST.is_match(core) {
                return true;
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
