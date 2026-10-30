//! Answer-gate predicates that decide whether a generated answer is retried:
//! off-topic filler, unprompted jargon on a client call, a self-focused client
//! opening, and visibly broken text.
//!
//! Faithful port of macOS `ResponseQualityValidator+Relevance.swift`, which is
//! the reference behaviour.

use crate::foundation_text::{character_count, trim_punctuation};
use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

const CLIENT_CALL_JARGON_TERMS: [&str; 17] = [
    "kafka", "kubernetes", "redis", "cassandra", "graphql", "microservices", "event-driven",
    "latency", "throughput", "sharding", "cqrs", "saga", "distributed tracing", "grpc",
    "terraform", "helm", "istio",
];

const CLIENT_CALL_SELF_FOCUSED_PREFIXES: [&str; 14] = [
    "i have experience with",
    "i have a lot of experience",
    "my experience with",
    "my background in",
    "in my experience,",
    "i've spent years",
    "i've worked extensively",
    "i've been doing this",
    "i spent several years",
    "i led the",
    "i built the",
    "i managed the",
    "at my previous company",
    "at my last company",
];

const CLIENT_CALL_PREFERRED_OPENERS: [&str; 7] = [
    "absolutely",
    "happy to help",
    "it sounds like",
    "from your perspective",
    "for your situation",
    "the key thing for you",
    "that makes sense",
];

/// Words a stream glued together without the space between them.
const KNOWN_MERGED_FRAGMENTS: [&str; 26] = [
    "thekey", "themost", "focuson", "goingwell", "digginginto", "directlytranslates",
    "toreproduce", "confirmthe", "meantthat", "duringpeak", "wherethe", "increasedoperational",
    "latencyona", "stabledelivery", "criticalincidents", "apidesigns", "directlydrive",
    "thismeant", "thisallowed", "myapproach", "asituation", "irecall", "forthat", "andthe",
    "notesennett", "approacheshare",
];

const GENERIC_OPENINGS: [&str; 6] = [
    "that sounds like",
    "sounds like a great",
    "great plan",
    "that's a great",
    "good plan",
    "excellent plan",
];

const QUESTION_STOP_WORDS: [&str; 28] = [
    "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for", "of", "with", "it", "is",
    "are", "was", "were", "be", "been", "being", "this", "that", "these", "those", "you", "your",
    "i",
];

static BULLET_WITHOUT_SPACE: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(^|\n)[\-•\*][A-Za-z]").expect("bullet pattern"));
static GLUED_FUNCTION_WORD: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"\b(my|the|our|your|their|and|of)[A-Z][a-z]").expect("glued pattern"));

/// A short answer that never touches the question: no keyword of it, and no
/// finished sentence. Only judged in English.
#[uniffi::export]
pub fn is_likely_generic_off_topic(
    response_text: &str,
    question: &str,
    expected_language: Option<String>,
) -> bool {
    let response = response_text.trim();
    let question = question.trim();
    if response.is_empty() || question.is_empty() {
        return false;
    }
    if expected_language.is_some_and(|code| !code.is_empty() && code != "en") {
        return false;
    }

    let response_lower = response.to_lowercase();
    let response_words = response_lower.split_whitespace().count();
    let has_generic_opening = GENERIC_OPENINGS.iter().any(|opening| response_lower.contains(opening));
    let keywords = meaningful_question_keywords(question);
    if keywords.len() < 3 {
        return false;
    }
    let keyword_matches = keywords.iter().filter(|keyword| response_lower.contains(keyword.as_str())).count();
    let is_complete_sentence = response_lower.contains(['.', '!', '?']);

    if keyword_matches == 0 && response_words <= 14 && !is_complete_sentence {
        return true;
    }
    has_generic_opening && keyword_matches == 0 && response_words <= 24 && !is_complete_sentence
}

fn meaningful_question_keywords(question: &str) -> HashSet<String> {
    question
        .to_lowercase()
        .split_whitespace()
        .map(|word| trim_punctuation(word).to_string())
        .filter(|word| character_count(word) > 3 && !QUESTION_STOP_WORDS.contains(&word.as_str()))
        .collect()
}

/// Engineering jargon in a client-call answer that the client never used.
#[uniffi::export]
pub fn has_unprompted_client_call_jargon(response_text: &str, question: &str) -> bool {
    let response = response_text.to_lowercase();
    let prompt = question.to_lowercase();
    CLIENT_CALL_JARGON_TERMS.iter().any(|jargon| response.contains(jargon) && !prompt.contains(jargon))
}

/// A client-call answer that opens with the speaker's own résumé instead of
/// the client's situation.
#[uniffi::export]
pub fn has_self_focused_client_call_opening(response_text: &str) -> bool {
    let opening = response_text
        .split(['.', '!', '?'])
        .find(|piece| !piece.is_empty())
        .unwrap_or("")
        .trim()
        .to_lowercase();
    if opening.is_empty() || CLIENT_CALL_PREFERRED_OPENERS.iter().any(|opener| opening.starts_with(opener)) {
        return false;
    }
    CLIENT_CALL_SELF_FOCUSED_PREFIXES.iter().any(|prefix| opening.starts_with(prefix))
}

/// Text a reader would see as broken: words glued together, a dangling
/// quote, or a bullet with no space after its marker.
#[uniffi::export]
pub fn has_text_integrity_issues(response_text: &str) -> bool {
    let lowered = response_text.to_lowercase();
    if KNOWN_MERGED_FRAGMENTS.iter().any(|fragment| lowered.contains(fragment)) {
        return true;
    }
    // A streamed answer can end with a dangling quote when the model resumes
    // after a sentence boundary: visibly clipped even when it ends in a period.
    if response_text.matches('"').count() % 2 != 0 {
        return true;
    }
    if response_text.matches('\u{201C}').count() != response_text.matches('\u{201D}').count() {
        return true;
    }
    BULLET_WITHOUT_SPACE.is_match(response_text) || GLUED_FUNCTION_WORD.is_match(response_text)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn off_topic_short_answer_is_flagged() {
        let question = "How would you migrate the billing database without downtime?";
        assert!(is_likely_generic_off_topic("Sounds good to me", question, None));
        assert!(!is_likely_generic_off_topic("Run both databases and migrate the billing writes.", question, None));
        assert!(!is_likely_generic_off_topic("Sounds good to me", question, Some("fr".into())));
        assert!(!is_likely_generic_off_topic("Sounds good to me", "Why?", None));
    }

    #[test]
    fn generic_opening_widens_the_window() {
        let question = "How would you migrate the billing database without downtime?";
        let answer = "That sounds like a great plan overall and I am very happy to get started on it soon with you all";
        assert!(is_likely_generic_off_topic(answer, question, Some("en".into())));
    }

    #[test]
    fn keyword_punctuation_is_trimmed_before_matching() {
        // "database?" must match "database" in the answer.
        let question = "Which database, which region, which backup?";
        assert!(!is_likely_generic_off_topic("the database thing", question, None));
    }

    #[test]
    fn client_call_jargon_counts_only_when_unprompted() {
        assert!(has_unprompted_client_call_jargon("We would use Kafka for that.", "How do you move data?"));
        assert!(!has_unprompted_client_call_jargon("We would use Kafka for that.", "Do you use Kafka?"));
    }

    #[test]
    fn self_focused_opening_is_flagged_unless_it_starts_with_the_client() {
        assert!(has_self_focused_client_call_opening("I have experience with this. It works."));
        assert!(!has_self_focused_client_call_opening("Absolutely, I have experience with this."));
        assert!(!has_self_focused_client_call_opening("It sounds like your team needs speed."));
        assert!(!has_self_focused_client_call_opening("...   "));
    }

    #[test]
    fn broken_text_is_flagged() {
        assert!(has_text_integrity_issues("The key is to focuson delivery."));
        assert!(has_text_integrity_issues("He said \"ship it. Then we did."));
        assert!(has_text_integrity_issues("He said \u{201C}ship it. Then we did."));
        assert!(has_text_integrity_issues("Plan:\n-First step"));
        assert!(has_text_integrity_issues("It was theProject that mattered."));
        assert!(!has_text_integrity_issues("He said \"ship it\" and we did."));
        assert!(!has_text_integrity_issues("Plan:\n- First step"));
    }
}
