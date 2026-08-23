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
    let trimmed = question.trim().trim_end_matches(['?', '.', '!']).trim();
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
        .enumerate()
        .map(|(index, text)| QuestionChecklistItem {
            id: format!("part-{}", index + 1),
            text,
            is_covered: false,
        })
        .collect()
}

fn split_compound_question(question: &str) -> Vec<String> {
    let punctuation_parts: Vec<String> = question
        .split([',', ';'])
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
    let mut clause = raw.trim().to_string();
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
        .split(|character: char| !character.is_alphanumeric())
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
