//! Question classification using regex pattern matching.
//!
//! Port of `QuestionClassifier.swift` — classifies interview questions by type
//! (behavioral, technical, situational, etc.) to tailor Gemini's system prompt.

use once_cell::sync::Lazy;
use regex::RegexSet;

use crate::models::QuestionCategory;

// ─────────────────────────────────────────────
// MARK: - Pattern Sets (compiled once, reused)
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
        r"(?i)design a (system|service|api|database)",
        r"(?i)what (is|are) .*(complexity|big.?o)",
        r"(?i)debug",
        r"(?i)optimize",
        r"(?i)what (happens|would happen) (when|if)",
        r"(?i)time complexity",
    ])
    .expect("technical patterns should compile")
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

/// Technical nouns for fallback classification.
static TECHNICAL_NOUNS: Lazy<std::collections::HashSet<&str>> = Lazy::new(|| {
    [
        "api",
        "database",
        "algorithm",
        "function",
        "class",
        "method",
        "server",
        "network",
        "system",
        "code",
        "data",
        "performance",
        "complexity",
        "memory",
    ]
    .into_iter()
    .collect()
});

// ─────────────────────────────────────────────
// MARK: - Public API
// ─────────────────────────────────────────────

/// Classify the given text into a `QuestionCategory`.
/// Uses regex matching first, with keyword fallback for unmatched inputs.
#[uniffi::export]
pub fn classify_question(text: &str) -> QuestionCategory {
    let normalized = text.to_lowercase();

    // Check each category's pattern set (order matters — first match wins)
    if BEHAVIORAL_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Behavioral;
    }
    if TECHNICAL_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Technical;
    }
    if SITUATIONAL_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Situational;
    }
    if COMPETENCY_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Competency;
    }
    if SMALL_TALK_PATTERNS.is_match(&normalized) {
        return QuestionCategory::SmallTalk;
    }
    if ROLEPLAY_PATTERNS.is_match(&normalized) {
        return QuestionCategory::Roleplay;
    }

    // Fallback: check for technical noun presence
    fallback_classify(&normalized)
}

/// Keyword-based fallback classification when regex patterns don't match.
fn fallback_classify(text: &str) -> QuestionCategory {
    let words: Vec<&str> = text.split_whitespace().collect();
    for word in &words {
        if TECHNICAL_NOUNS.contains(word) {
            return QuestionCategory::Technical;
        }
    }
    QuestionCategory::Unknown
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
    fn test_unknown_fallback() {
        assert_eq!(
            classify_question("Let's begin"),
            QuestionCategory::Unknown
        );
    }

    #[test]
    fn test_technical_noun_fallback() {
        assert_eq!(
            classify_question("Tell me about the database you built"),
            QuestionCategory::Technical
        );
    }
}
