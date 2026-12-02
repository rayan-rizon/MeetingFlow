use super::constants::{
    AUTO_FIX_PLACEHOLDER, FILLER_PHRASES, PLACEHOLDER_PATTERN, VERBATIM_BLOCKLIST,
};
use super::cutoff::check_truncation_artifact;
use super::text::{trim_ws_nl, word_count};
use super::{ResponseBand, ResponseQualityScore};
use crate::foundation_text;
use regex::Regex;
use std::collections::HashSet;

/// `checkLengthAdherence`
pub fn check_length_adherence(word_count: usize, min_words: i32, max_words: i32) -> f32 {
    let wc = word_count as i32;
    if wc < min_words {
        return short_length_penalty(word_count, min_words);
    }
    if wc > max_words {
        return long_length_penalty(word_count, max_words);
    }
    0.0
}

fn short_length_penalty(word_count: usize, min_words: i32) -> f32 {
    let ratio = word_count as f64 / (min_words.max(1) as f64);
    if ratio < 0.35 {
        return 0.45;
    }
    if ratio < 0.60 {
        return 0.30;
    }
    0.15
}

fn long_length_penalty(word_count: usize, max_words: i32) -> f32 {
    let ratio = word_count as f64 / (max_words.max(1) as f64);
    if ratio > 1.6 {
        return 0.20;
    }
    0.08
}

/// `checkVerbatimBlocklist`
pub fn check_verbatim_blocklist(text: &str) -> f32 {
    let lower = text.to_lowercase();
    for verbatim in VERBATIM_BLOCKLIST {
        if lower.contains(&verbatim.to_lowercase()) {
            return 0.25;
        }
    }
    0.0
}

/// `checkDuplicateSentences` — normalized-string equality set (see module docs).
pub fn check_duplicate_sentences(text: &str) -> f32 {
    let mut seen: HashSet<String> = HashSet::new();
    for raw in text.split(['.', '?', '!']) {
        // normalize: lowercase, keep only alphanumerics.
        let normalized: String = raw
            .to_lowercase()
            .chars()
            .filter(|c| c.is_alphanumeric())
            .collect();
        if normalized.chars().count() < 25 {
            continue;
        }
        if seen.contains(&normalized) {
            return 0.30;
        }
        seen.insert(normalized);
    }
    0.0
}

/// `checkFillerOpening`
pub fn check_filler_opening(text: &str) -> f32 {
    let lowered = text.to_lowercase();
    for filler in FILLER_PHRASES {
        if lowered.starts_with(&filler.to_lowercase()) {
            return 0.15;
        }
    }
    0.0
}

/// Removes the filler opening, blocklisted stock lines and unresolved
/// placeholder brackets that the checks above penalise.
pub fn auto_fix(response_text: &str) -> String {
    let text = strip_filler_opening(response_text);
    let text = strip_verbatim_blocklist(&text);
    let text = AUTO_FIX_PLACEHOLDER.replace_all(&text, "");
    foundation_text::trim_whitespace(&text).to_string()
}

fn strip_filler_opening(text: &str) -> String {
    let lowered = text.to_lowercase();
    let Some(filler) = FILLER_PHRASES
        .iter()
        .find(|filler| lowered.starts_with(&filler.to_lowercase()))
    else {
        return text.to_string();
    };
    let rest: String = text.chars().skip(filler.chars().count()).collect();
    let rest = foundation_text::trim_whitespace(&rest);
    let mut chars = rest.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().chain(chars).collect(),
        None => String::new(),
    }
}

fn strip_verbatim_blocklist(text: &str) -> String {
    let mut text = text.to_string();
    for verbatim in VERBATIM_BLOCKLIST {
        let pattern = format!("(?i){}", regex::escape(verbatim));
        if let Ok(regex) = Regex::new(&pattern) {
            text = regex.replace_all(&text, "").into_owned();
        }
        text = text.replace("  ", " ");
    }
    text
}

/// `checkPlaceholders`
pub fn check_placeholders(text: &str) -> f32 {
    if PLACEHOLDER_PATTERN.is_match(text) {
        0.25
    } else {
        0.0
    }
}

/// `checkQuestionEcho`
pub fn check_question_echo(response_text: &str, question: &str) -> f32 {
    if question.is_empty() {
        return 0.0;
    }

    let first_sentence: String = if let Some(pos) = response_text.find('.') {
        response_text[..=pos].to_lowercase()
    } else if let Some(pos) = response_text.find('?') {
        response_text[..=pos].to_lowercase()
    } else {
        response_text
            .chars()
            .take(100)
            .collect::<String>()
            .to_lowercase()
    };

    let question_lower = question.to_lowercase();
    let question_words: HashSet<&str> = question_lower
        .split(|c: char| c.is_whitespace())
        .filter(|s| !s.is_empty())
        .collect();
    let response_words: HashSet<&str> = first_sentence
        .split(|c: char| c.is_whitespace())
        .filter(|s| !s.is_empty())
        .collect();

    if question_words.is_empty() {
        return 0.0;
    }

    let overlap =
        question_words.intersection(&response_words).count() as f64 / question_words.len() as f64;
    if overlap > 0.70 {
        0.10
    } else {
        0.0
    }
}

/// `checkMinimumSubstance`
pub fn check_minimum_substance(
    word_count: usize,
    band: ResponseBand,
    text: &str,
    is_role_play: bool,
) -> f32 {
    let trimmed = trim_ws_nl(text);
    let is_complete = crate::assumed_parts::strip_trailing_closers(trimmed)
        .chars()
        .next_back()
        .is_some_and(super::text::is_sentence_terminator);

    if accepts_role_play_minimum(word_count, is_role_play, is_complete) {
        return 0.0;
    }

    match band {
        ResponseBand::Standard | ResponseBand::Expanded => {
            standard_substance_penalty(word_count, is_complete)
        }
        ResponseBand::Short => short_substance_penalty(word_count),
        ResponseBand::Micro => 0.0,
    }
}

fn accepts_role_play_minimum(word_count: usize, is_role_play: bool, is_complete: bool) -> bool {
    is_role_play && word_count >= 3 && is_complete
}

fn standard_substance_penalty(word_count: usize, is_complete: bool) -> f32 {
    if word_count < 5 {
        return 0.40;
    }
    if word_count < 10 && !is_complete {
        return 0.30;
    }
    0.0
}

fn short_substance_penalty(word_count: usize) -> f32 {
    if word_count < 3 {
        return 0.20;
    }
    0.0
}

/// `checkLanguageMismatch` — takes pre-detected language code instead of running
/// `NLLanguageRecognizer`. `detected` is the dominant language of the response
/// (already computed by the native layer), or `None` if undetectable.
pub fn check_language_mismatch(detected: Option<&str>, expected_language: Option<&str>) -> f32 {
    let expected = match expected_language {
        Some(e) if !e.is_empty() && e != "auto" => e,
        _ => return 0.0,
    };
    let detected = match detected {
        Some(d) => d,
        None => return 0.0,
    };
    let detected_code = super::normalize_language_code(detected);
    let expected_code = super::normalize_language_code(expected);
    if detected_code != expected_code {
        0.20
    } else {
        0.0
    }
}

/// `validate(_:question:policy:expectedLanguage:baseConfidence:)`.
///
/// Policy is decomposed into the primitive fields the heuristics need:
/// `min_words`, `max_words`, `band`, `is_brief`. `is_role_play` mirrors
/// `AdaptiveResponsePolicy.isRolePlay(question)`. `detected_response_language`
/// is the pre-detected dominant language of the response (see module docs).
pub(super) struct ValidationRequest {
    pub response_text: String,
    pub question: String,
    pub min_words: i32,
    pub max_words: i32,
    pub band: ResponseBand,
    pub is_brief: bool,
    pub is_role_play: bool,
    pub expected_language: Option<String>,
    pub detected_response_language: Option<String>,
    pub base_confidence: f32,
}

pub(super) fn validate_response_quality_impl(request: ValidationRequest) -> ResponseQualityScore {
    let trimmed = trim_ws_nl(&request.response_text).to_string();
    let wc = word_count(&trimmed);

    let length_penalty = check_length_adherence(wc, request.min_words, request.max_words);
    let filler_penalty = check_filler_opening(&trimmed);
    let blocklist_penalty = check_verbatim_blocklist(&trimmed);
    let duplicate_penalty = check_duplicate_sentences(&trimmed);
    let placeholder_penalty = check_placeholders(&trimmed);
    let echo_penalty = check_question_echo(&trimmed, &request.question);
    let substance_penalty =
        check_minimum_substance(wc, request.band, &trimmed, request.is_role_play);
    let lang_penalty = check_language_mismatch(
        request.detected_response_language.as_deref(),
        request.expected_language.as_deref(),
    );
    let truncation_penalty = check_truncation_artifact(
        &trimmed,
        request.min_words,
        request.is_brief,
        request.is_role_play,
    );

    ResponseQualityScore {
        base_confidence: request.base_confidence,
        length_adherence_penalty: length_penalty,
        filler_penalty: filler_penalty + blocklist_penalty + duplicate_penalty,
        placeholder_penalty,
        question_echo_penalty: echo_penalty,
        substance_penalty,
        language_mismatch_penalty: lang_penalty,
        coherence_penalty: 0.0,
        truncation_penalty,
    }
}
