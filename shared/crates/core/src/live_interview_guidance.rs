//! Deterministic, low-cost guidance for the live interview surface.
//!
//! This module intentionally uses only transcript text. It never performs a
//! provider request, so checklist and recovery state stay available if the AI
//! transport is slow or temporarily unavailable.

use std::collections::HashSet;

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct QuestionChecklistItem {
    pub id: String,
    pub text: String,
    pub is_covered: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FollowUpRecoveryMode {
    FreshQuestion,
    ContinuePrevious,
    DirectFollowUp,
    CorrectPrevious,
    InterruptedFollowUp,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct FollowUpRecoverySuggestion {
    pub mode: FollowUpRecoveryMode,
    pub label: String,
    pub prompt_instruction: String,
    pub confidence: f64,
}

#[uniffi::export]
pub fn build_question_checklist(question: String) -> Vec<QuestionChecklistItem> {
    let focus = question_focus(&question);
    let trimmed = focus.trim().trim_end_matches(['?', '.', '!']).trim();
    let raw_clauses = split_compound_question(trimmed);
    let mut clauses: Vec<String> = raw_clauses
        .iter()
        .map(String::as_str)
        .map(clean_clause)
        .filter(|clause| !clause.is_empty())
        .collect();

    if clauses.len() < 2 {
        return Vec::new();
    }

    clauses
        .drain(..)
        .take(MAX_CHECKLIST_ITEMS)
        .enumerate()
        .map(|(index, text)| QuestionChecklistItem {
            id: format!("part-{}", index + 1),
            text: shortened(&text),
            is_covered: false,
        })
        .collect()
}

/// A checklist sits above the answer, so it has to stay glanceable.
const MAX_CHECKLIST_ITEMS: usize = 4;
const MAX_CHECKLIST_ITEM_WORDS: usize = 14;

fn shortened(text: &str) -> String {
    let words: Vec<&str> = text.split_whitespace().collect();
    if words.len() <= MAX_CHECKLIST_ITEM_WORDS {
        return text.to_string();
    }
    format!("{}…", words[..MAX_CHECKLIST_ITEM_WORDS].join(" ").trim_end_matches([',', ';']))
}

/// The part of a turn that is actually being asked.
///
/// A turn is often context followed by the question ("Let me give you some
/// background … So with all of that context, here is my question. How would you
/// approach …?"). Splitting the whole turn on commas produced a checklist of the
/// background — six long items that pushed the answer out of view. Only the
/// last run of question sentences is used; a turn with no question sentence
/// gets no checklist.
fn question_focus(text: &str) -> String {
    let sentences = split_sentences(text);
    let is_question = |sentence: &str| {
        crate::question_classifier::classify_intent(sentence, crate::models::QuestionCategory::Unknown)
            == crate::models::UtteranceIntent::Question
    };
    let Some(last) = sentences.iter().rposition(|s| is_question(s)) else {
        return String::new();
    };
    let mut first = last;
    while first > 0 && is_question(&sentences[first - 1]) {
        first -= 1;
    }
    sentences[first..=last].join(" ")
}

fn split_sentences(text: &str) -> Vec<String> {
    let mut sentences = Vec::new();
    let mut current = String::new();
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        current.push(c);
        if matches!(c, '.' | '?' | '!') && chars.peek().map_or(true, |n| n.is_whitespace()) {
            let sentence = current.trim().to_string();
            if !sentence.is_empty() {
                sentences.push(sentence);
            }
            current.clear();
        }
    }
    let tail = current.trim();
    if !tail.is_empty() {
        sentences.push(tail.to_string());
    }
    sentences
}

fn split_compound_question(question: &str) -> Vec<String> {
    let punctuation_parts: Vec<String> = question
        .split([',', ';', '?'])
        .map(str::trim)
        .filter(|part| !part.is_empty())
        .map(str::to_string)
        .collect();
    if punctuation_parts.len() > 1 {
        return punctuation_parts;
    }

    let lowered = question.to_lowercase();
    for cue in [
        " and how ",
        " and what ",
        " and why ",
        " and when ",
        " and where ",
        " and which ",
        " and explain ",
        " and describe ",
        " and compare ",
        " and discuss ",
        " and scale ",
        " and address ",
        " and handle ",
        " and measure ",
        " and test ",
        " and design ",
        " and give ",
    ] {
        if let Some(index) = lowered.find(cue) {
            let second_start = index + " and ".len();
            return vec![
                question[..index].trim().to_string(),
                question[second_start..].trim().to_string(),
            ];
        }
    }
    vec![question.to_string()]
}

fn clean_clause(raw: &str) -> String {
    // Spoken questions open with fillers ("Okay. So, next topic …"), and a
    // comma split turned "Okay. So" into a checklist item of its own. Drop the
    // opener, then drop what is left if it is too short to be a part of the
    // question ("Very quickly") — a lone WH-word still counts.
    let stripped = crate::question_classifier::DISCOURSE_OPENER.replace(raw.trim(), "");
    let stripped = stripped.trim();
    let words = stripped.split_whitespace().count();
    let starts_with_wh = stripped
        .split_whitespace()
        .next()
        .map(|w| matches!(w.to_lowercase().trim_matches(|c: char| !c.is_alphanumeric()), "what" | "why" | "how" | "when" | "where" | "who" | "which"))
        .unwrap_or(false);
    if words == 0 || (words <= 2 && !starts_with_wh) {
        return String::new();
    }
    let mut clause = stripped.to_string();
    let lowered = clause.to_lowercase();
    for prefix in [
        "how would you ",
        "how do you ",
        "could you ",
        "can you ",
        "would you ",
        "please ",
        "and ",
    ] {
        if lowered.starts_with(prefix) {
            clause = clause[prefix.len()..].trim().to_string();
            break;
        }
    }
    capitalize_first(clause)
}

fn capitalize_first(text: String) -> String {
    let mut chars = text.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().collect::<String>() + chars.as_str(),
        None => text,
    }
}

#[uniffi::export]
pub fn update_question_checklist(
    items: Vec<QuestionChecklistItem>,
    candidate_speech: String,
) -> Vec<QuestionChecklistItem> {
    let speech_tokens = meaningful_tokens(&candidate_speech);
    items
        .into_iter()
        .map(|mut item| {
            if !item.is_covered {
                let item_tokens = meaningful_tokens(&item.text);
                let matches = item_tokens.intersection(&speech_tokens).count();
                let required = item_tokens.len().div_ceil(2).max(1);
                item.is_covered = !item_tokens.is_empty() && matches >= required;
            }
            item
        })
        .collect()
}

fn meaningful_tokens(text: &str) -> HashSet<String> {
    const STOP_WORDS: &[&str] = &[
        "a", "an", "and", "are", "as", "at", "be", "do", "for", "how", "i", "in", "is", "it", "of",
        "on", "or", "that", "the", "then", "to", "we", "what", "which", "with", "would", "you",
        "your",
    ];

    text.to_lowercase()
        .split(|character: char| !crate::response_quality::is_word_char(character))
        .filter(|token| token.len() > 1 && !STOP_WORDS.contains(token))
        .map(stem_token)
        .collect()
}

fn stem_token(token: &str) -> String {
    for suffix in ["ingly", "edly", "ing", "ed", "ly", "es", "s"] {
        if token.len() > suffix.len() + 3 && token.ends_with(suffix) {
            return token[..token.len() - suffix.len()].to_string();
        }
    }
    token.to_string()
}

#[uniffi::export]
pub fn classify_follow_up_recovery(
    previous_question: String,
    candidate_answer: String,
    current_question: String,
) -> FollowUpRecoverySuggestion {
    let current = current_question.to_lowercase();
    let has_prior_exchange =
        !previous_question.trim().is_empty() && !candidate_answer.trim().is_empty();
    let is_interruption = [
        "let me stop you",
        "stop you there",
        "hold on",
        "before you continue",
        "before we move on",
        "quick question",
        "just to clarify",
        "sorry to interrupt",
    ]
    .iter()
    .any(|pattern| current.contains(pattern));

    let challenges_prior_answer = [
        "that assumes",
        "your assumption",
        "but what if",
        "what if instead",
        "that's not",
        "that is not",
        "not quite",
        "why wouldn't",
        "why didn't",
        "but that",
    ]
    .iter()
    .any(|pattern| current.contains(pattern));

    if has_prior_exchange && challenges_prior_answer {
        return FollowUpRecoverySuggestion {
            mode: FollowUpRecoveryMode::CorrectPrevious,
            label: "Correct the assumption".into(),
            prompt_instruction: "The interviewer challenged a premise in the prior answer. Briefly acknowledge the valid correction or state the revised assumption, then answer the new scenario directly. Do not defend the old premise or restart the whole response.".into(),
            confidence: 0.9,
        };
    }

    if has_prior_exchange && is_interruption {
        return FollowUpRecoverySuggestion {
            mode: FollowUpRecoveryMode::InterruptedFollowUp,
            label: "Bridge to follow-up".into(),
            prompt_instruction: "The interviewer interrupted the prior answer. Acknowledge the new focus with one short bridge, then answer only the follow-up. Do not restart the earlier story or repeat its setup.".into(),
            confidence: 0.95,
        };
    }

    let requests_continuation = [
        "elaborate",
        "tell me more",
        "expand on",
        "go deeper",
        "more detail",
        "can you continue",
        "could you continue",
    ]
    .iter()
    .any(|pattern| current.contains(pattern));

    if has_prior_exchange && requests_continuation {
        return FollowUpRecoverySuggestion {
            mode: FollowUpRecoveryMode::ContinuePrevious,
            label: "Continue previous answer".into(),
            prompt_instruction: "Continue the same example and answer thread. Add only the missing depth requested by the interviewer; do not switch stories, repeat the opening, or invent new evidence.".into(),
            confidence: 0.95,
        };
    }

    let word_count = current.split_whitespace().count();
    let asks_for_missing_detail = [
        "result",
        "outcome",
        "measurable",
        "metric",
        "how many",
        "how much",
        "which database",
        "which technology",
        "what happened next",
        "what was your role",
        "who was involved",
        "how long",
        "why did you",
    ]
    .iter()
    .any(|pattern| current.contains(pattern));

    if has_prior_exchange && word_count <= 16 && asks_for_missing_detail {
        return FollowUpRecoverySuggestion {
            mode: FollowUpRecoveryMode::DirectFollowUp,
            label: "Answer the follow-up".into(),
            prompt_instruction: "Answer only the specific missing detail the interviewer requested. Ground it in the prior exchange, but do not retell the setup or restart the full answer.".into(),
            confidence: 0.9,
        };
    }

    FollowUpRecoverySuggestion {
        mode: FollowUpRecoveryMode::FreshQuestion,
        label: String::new(),
        prompt_instruction: String::new(),
        confidence: 0.0,
    }
}
