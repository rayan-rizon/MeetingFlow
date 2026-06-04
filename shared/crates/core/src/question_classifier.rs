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
use regex::RegexSet;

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

    // Order MUST match QuestionClassifier.swift `patterns` array.
    if BEHAVIORAL_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Behavioral;
    }
    if TECHNICAL_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Technical;
    }
    if SYSTEM_DESIGN_PATTERNS.is_match(&normalized) {
        return QuestionCategory::SystemDesign;
    }
    if SITUATIONAL_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Situational;
    }
    if CASE_STUDY_PATTERNS.is_match(&normalized) {
        return QuestionCategory::CaseStudy;
    }
    if COMPETENCY_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Competency;
    }
    if CULTURE_FIT_PATTERNS.is_match(&normalized) {
        return QuestionCategory::CultureFit;
    }
    if SMALL_TALK_PATTERNS.is_match(&normalized) {
        return QuestionCategory::SmallTalk;
    }
    if ROLEPLAY_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Roleplay;
    }

    QuestionCategory::Unknown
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
    if CHECK_IN_PATTERNS.is_match(&normalized) {
        return UtteranceIntent::CheckIn;
    }
    if SCHEDULING_PATTERNS.is_match(&normalized) {
        return UtteranceIntent::Scheduling;
    }
    if INSTRUCTION_PATTERNS.is_match(&normalized) {
        return UtteranceIntent::Instruction;
    }
    if ACKNOWLEDGEMENT_PATTERNS.is_match(&normalized) && !looks_like_full_question(&normalized) {
        return UtteranceIntent::Acknowledgement;
    }
    if looks_like_full_question(&normalized) {
        return UtteranceIntent::Question;
    }
    if category == QuestionCategory::SmallTalk {
        return UtteranceIntent::Acknowledgement;
    }
    UtteranceIntent::Statement
}

// ─────────────────────────────────────────────
// MARK: - Helpers (mirror Swift private helpers)
// ─────────────────────────────────────────────

/// Mirrors Swift `looksLikeFullQuestion`: a literal '?' or a question-lead word.
fn looks_like_full_question(text: &str) -> bool {
    text.contains('?') || QUESTION_LEAD_PATTERNS.is_match(text)
}

/// Mirrors Swift `normalize`: lowercase, trim, collapse internal whitespace runs.
fn normalize(text: &str) -> String {
    text.to_lowercase()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_behavioral_classification() {
        assert_eq!(
            classify_question("Tell me about a time you led a team"),
            QuestionCategory::Behavioral
        );
        assert_eq!(
            classify_question("Can you give me an example of conflict resolution?"),
            QuestionCategory::Behavioral
        );
    }

    #[test]
    fn test_technical_classification() {
        assert_eq!(
            classify_question("How does a hash map work?"),
            QuestionCategory::Technical
        );
        assert_eq!(
            classify_question("What is the time complexity of quicksort?"),
            QuestionCategory::Technical
        );
        assert_eq!(
            classify_question("Walk me through the coding challenge"),
            QuestionCategory::Technical
        );
    }

    #[test]
    fn test_system_design_classification() {
        assert_eq!(
            classify_question("Design a system that handles 1M users"),
            QuestionCategory::SystemDesign
        );
        assert_eq!(
            classify_question("How would you architect a chat service?"),
            QuestionCategory::SystemDesign
        );
    }

    #[test]
    fn test_case_study_classification() {
        assert_eq!(
            classify_question("Let's work through a scenario together"),
            QuestionCategory::CaseStudy
        );
        assert_eq!(
            classify_question("Estimate how many gas stations are in the city"),
            QuestionCategory::CaseStudy
        );
    }

    #[test]
    fn test_culture_fit_classification() {
        assert_eq!(
            classify_question("How would your coworkers describe you?"),
            QuestionCategory::CultureFit
        );
        assert_eq!(
            classify_question("What is your work style?"),
            QuestionCategory::CultureFit
        );
    }

    #[test]
    fn test_competency_classification() {
        assert_eq!(
            classify_question("Tell me about yourself"),
            QuestionCategory::Competency
        );
        assert_eq!(
            classify_question("Why should we hire you?"),
            QuestionCategory::Competency
        );
    }

    #[test]
    fn test_small_talk_classification() {
        assert_eq!(
            classify_question("How are you doing today?"),
            QuestionCategory::SmallTalk
        );
    }

    #[test]
    fn test_unknown_when_no_regex_match() {
        // Regex pass returns Unknown; native NLTagger fallback handles these.
        assert_eq!(classify_question("Let's begin"), QuestionCategory::Unknown);
        assert_eq!(
            classify_question("Tell me about the database you built"),
            QuestionCategory::Unknown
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
