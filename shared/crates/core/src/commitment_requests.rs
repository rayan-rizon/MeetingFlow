//! A request that the user commit, promise or guarantee something to the other
//! party in the meeting ("Can you commit to delivering this by Friday?").
//!
//! It is a decision the user makes while the other person waits, not a missing
//! fact about the user, so a fill-in cue is the wrong answer to it: «your
//! commitment to Friday» or "I can commit if «your confidence» is accurate" asks
//! the user to promise something on the spot. The prompt tells the model to say
//! it cannot confirm yet; this makes that hold whichever model answered, in the
//! same spirit as the unknown-facts backstop in `response_text_processor`.
//!
//! Interviews are left alone: there "Can you commit to two years?" is about the
//! candidate's own plans, which the personal-details policy answers with a cue.

use once_cell::sync::Lazy;
use regex::Regex;

/// "can/could/will/would you|your team|we|the team <commitment verb> …", plus
/// the same asked as "are you able to …".
static COMMITMENT_REQUEST: Lazy<Regex> = Lazy::new(|| {
    Regex::new(concat!(
        r"(?i)\b(?:can|could|will|would|are|is)\s+(?:you|your\s+(?:team|company|side)|the\s+team|we)\s+(?:be\s+able\s+to\s+|able\s+to\s+|going\s+to\s+)?",
        r"(?:commit|promise|guarantee|assure|deliver|ship|finish|complete|sign\s+off|agree\s+to|take\s+(?:this|that|it)\s+on|have\s+(?:it|this|that)\s+(?:ready|done|finished)|get\s+(?:it|this|that)\s+(?:done|ready|over)|hold\s+(?:the|that)\s+price|lock\s+in|match)\b",
    ))
    .expect("commitment request pattern")
});

static CUE: Lazy<Regex> = Lazy::new(|| Regex::new(r"«[^»\n]+»").expect("cue pattern"));

/// What the user says when no reliable answer exists yet. English only: another
/// language keeps the model's own words.
const CANNOT_CONFIRM_YET: &str = "I can't confirm that yet. I'll check and come back to you.";

pub(crate) fn asks_for_commitment(question: &str) -> bool {
    // "How would you complete the migration?" asks for an approach, not a promise.
    let lead = question.trim_start().to_lowercase();
    if ["how ", "what ", "why ", "which ", "where ", "who "].iter().any(|w| lead.starts_with(w)) {
        return false;
    }
    COMMITMENT_REQUEST.is_match(question)
}

/// The answer with every cue sentence removed; the safe line when nothing is left.
/// `None` when the answer holds no cue (nothing to repair) or the language is not English.
pub(crate) fn without_commitment_cues(output: &str, question: &str, english: bool) -> Option<String> {
    if !english || !asks_for_commitment(question) || !CUE.is_match(output) {
        return None;
    }
    let mut kept = String::new();
    let mut sentence = String::new();
    let mut flush = |sentence: &mut String, kept: &mut String| {
        if !sentence.trim().is_empty() && !CUE.is_match(sentence) {
            if !kept.is_empty() { kept.push(' '); }
            kept.push_str(sentence.trim());
        }
        sentence.clear();
    };
    let mut inside_mark = false;
    for c in output.chars() {
        sentence.push(c);
        match c {
            '«' => inside_mark = true,
            '»' => inside_mark = false,
            '.' | '!' | '?' | '\n' if !inside_mark => flush(&mut sentence, &mut kept),
            _ => {}
        }
    }
    flush(&mut sentence, &mut kept);
    // What is left must not still promise: only sentences that decline or defer stay.
    let defers = |s: &str| {
        let s = s.to_lowercase();
        ["can't", "cannot", "can’t", "don't", "don’t", "not yet", "confirm", "check", "?"].iter().any(|w| s.contains(w))
    };
    if kept.trim().is_empty() || !defers(&kept) {
        return Some(CANNOT_CONFIRM_YET.to_string());
    }
    Some(kept)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn commitment_requests_are_recognised_without_catching_ordinary_questions() {
        for q in [
            "Can you commit to delivering this by Friday?",
            "Could you guarantee the price for next year?",
            "Will your team be able to deliver by the 20th?",
            "Can you have it ready by Monday?",
            "Can your team take this on for us?",
            "Are you able to commit to that timeline?",
        ] {
            assert!(asks_for_commitment(q), "{q}");
        }
        for q in [
            "Can you tell me about the project?",
            "Can you start on Monday?",
            "Can you explain how the pricing works?",
            "What is your name?",
            "How would you complete the migration?",
        ] {
            assert!(!asks_for_commitment(q), "{q}");
        }
    }

    #[test]
    fn a_cue_in_the_answer_to_a_commitment_request_is_replaced_by_not_yet() {
        let q = "Can you commit to delivering this by Friday?";
        for bad in [
            "I can commit to Friday if «your confidence in meeting the deadline» is accurate.",
            "My delivery commitment is «your commitment to delivering this by Friday».",
            "I can commit to «your ability to deliver by Friday».",
        ] {
            assert_eq!(without_commitment_cues(bad, q, true).as_deref(), Some(CANNOT_CONFIRM_YET), "{bad}");
        }
    }

    #[test]
    fn a_deferring_sentence_survives_and_the_cue_sentence_goes() {
        let q = "Can your team take this on for us?";
        let out = without_commitment_cues("I can't confirm that yet. I'd need to check «your team's availability» first.", q, true);
        assert_eq!(out.as_deref(), Some("I can't confirm that yet."));
    }

    #[test]
    fn clean_answers_other_questions_and_other_languages_are_untouched() {
        let q = "Can you commit to delivering this by Friday?";
        assert!(without_commitment_cues("I can't confirm Friday yet. I'll check the plan first.", q, true).is_none());
        assert!(without_commitment_cues("I can start after «your notice period».", "Can you start on Monday?", true).is_none());
        assert!(without_commitment_cues("Puedo comprometerme si «su confianza».", q, false).is_none());
    }
}
