//! Response-analysis strategic signals — pure decision helpers used when
//! planning a response for a classified utterance.
//!
//! Port of the pure parts of the Windows-only `ResponseAnalyzer.cs` (macOS
//! gains these via the shared core). The envelope enrichment and turn-history
//! tracking stay platform-side; these functions are stateless.

use crate::config::AppConfig;
use crate::models::{QuestionCategory, UtteranceIntent};

/// Categories that naturally invite follow-up questions.
#[uniffi::export]
pub fn has_follow_up_potential(category: QuestionCategory) -> bool {
    matches!(
        category,
        QuestionCategory::Behavioral
            | QuestionCategory::Technical
            | QuestionCategory::Situational
            | QuestionCategory::CaseStudy
            | QuestionCategory::SystemDesign
    )
}

/// Whether the utterance needs a live AI response (vs. cache/template).
#[uniffi::export]
pub fn requires_live_ai(intent: UtteranceIntent) -> bool {
    match intent {
        UtteranceIntent::Question => true,
        UtteranceIntent::Statement
        | UtteranceIntent::Filler
        | UtteranceIntent::Acknowledgement => false,
        _ => true,
    }
}

/// Suggested generation temperature for a question category.
#[uniffi::export]
pub fn suggested_temperature(category: QuestionCategory) -> f64 {
    match category {
        QuestionCategory::Technical => 0.3, // lower for technical precision
        QuestionCategory::SystemDesign => 0.35,
        QuestionCategory::CaseStudy => 0.4,
        QuestionCategory::Behavioral => 0.45,
        QuestionCategory::Roleplay => 0.6, // higher for creative role plays
        QuestionCategory::SmallTalk => 0.5,
        _ => AppConfig::GENERATION_TEMPERATURE,
    }
}

/// Rough token estimate (~4 characters per token).
#[uniffi::export]
pub fn estimate_token_count(text: String) -> i32 {
    (text.len() as i32 / 4) + 1
}

/// Keyword-overlap relevance between a question and prior context: the share
/// of question words that also appear in the context (0.0–1.0).
#[uniffi::export]
pub fn context_relevance(question: String, context: Option<String>) -> f64 {
    let Some(context) = context else {
        return 0.0;
    };
    if context.trim().is_empty() {
        return 0.0;
    }

    let split = |s: &str| -> Vec<String> {
        s.to_lowercase()
            .split(|c: char| matches!(c, ' ' | '.' | ',' | '?' | '!'))
            .filter(|w| !w.is_empty())
            .map(|w| w.to_string())
            .collect()
    };

    let question_words = split(&question);
    if question_words.is_empty() {
        return 0.0;
    }
    let context_words = split(&context);

    let matches = question_words
        .iter()
        .filter(|word| context_words.contains(word))
        .count();

    matches as f64 / question_words.len() as f64
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn follow_up_potential_by_category() {
        assert!(has_follow_up_potential(QuestionCategory::Behavioral));
        assert!(has_follow_up_potential(QuestionCategory::SystemDesign));
        assert!(!has_follow_up_potential(QuestionCategory::SmallTalk));
        assert!(!has_follow_up_potential(QuestionCategory::Unknown));
    }

    #[test]
    fn live_ai_by_intent() {
        assert!(requires_live_ai(UtteranceIntent::Question));
        assert!(requires_live_ai(UtteranceIntent::CheckIn));
        assert!(!requires_live_ai(UtteranceIntent::Statement));
        assert!(!requires_live_ai(UtteranceIntent::Filler));
        assert!(!requires_live_ai(UtteranceIntent::Acknowledgement));
    }

    #[test]
    fn temperature_by_category() {
        assert_eq!(suggested_temperature(QuestionCategory::Technical), 0.3);
        assert_eq!(suggested_temperature(QuestionCategory::Roleplay), 0.6);
        assert_eq!(
            suggested_temperature(QuestionCategory::Unknown),
            AppConfig::GENERATION_TEMPERATURE
        );
    }

    #[test]
    fn token_estimate_is_quarter_length_plus_one() {
        assert_eq!(estimate_token_count("abcdefgh".to_string()), 3);
        assert_eq!(estimate_token_count(String::new()), 1);
    }

    #[test]
    fn context_relevance_overlap() {
        let relevance = context_relevance(
            "tell me about the migration".to_string(),
            Some("we discussed the migration plan yesterday".to_string()),
        );
        // "the" and "migration" overlap out of 5 question words.
        assert!((relevance - 0.4).abs() < 1e-9);

        assert_eq!(context_relevance("anything".to_string(), None), 0.0);
        assert_eq!(
            context_relevance("anything".to_string(), Some("  ".to_string())),
            0.0
        );
    }
}
