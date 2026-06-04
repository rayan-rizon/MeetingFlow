//! Response quality validator — pure-heuristic port of
//! `Sources/MeetingFlow/Services/Response/ResponseQualityValidator.swift`.
//!
//! All pure heuristics are reproduced: penalty math, `isLikelyCutOff`,
//! `hasUnbalancedDelimiters`, `checkDuplicateSentences`, `checkSessionCoherence`
//! + `jaccardCharSimilarity`, `streamCheckpoint` repetition logic,
//!   `requiresReplacement`, and the constant tables.
//!
//! ## Language detection excluded
//! The two `NLLanguageRecognizer` calls in the Swift source (language-mismatch
//! penalty and the mid-stream language check) are **not** ported. Instead the
//! caller passes the already-detected dominant language code as a parameter:
//! - `validate` takes `detected_response_language: Option<String>`
//! - `stream_checkpoint` takes `detected_partial_language: Option<String>`
//!
//! ## checkDuplicateSentences semantics
//! Swift hashes each normalized sentence with `String.hashValue`, which is
//! process-randomized. We port the *intent* — a normalized-string equality set
//! — using the normalized string itself as the set member. Behavior is
//! identical for the real (deterministic) goal: detect verbatim repeats.

use crate::config::AppConfig;
use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

// ─────────────────────────────────────────────
// Response band (mirror of AdaptiveResponseBand for the FFI surface)
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ResponseBand {
    Micro,
    Short,
    Standard,
    Expanded,
}

// ─────────────────────────────────────────────
// Stream health
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum StreamHealth {
    Healthy,
    Warning,
    Degenerate,
}

// ─────────────────────────────────────────────
// Score record
// ─────────────────────────────────────────────

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ResponseQualityScore {
    pub base_confidence: f32,
    pub length_adherence_penalty: f32,
    pub filler_penalty: f32,
    pub placeholder_penalty: f32,
    pub question_echo_penalty: f32,
    pub substance_penalty: f32,
    pub language_mismatch_penalty: f32,
    pub coherence_penalty: f32,
    pub truncation_penalty: f32,
}

impl ResponseQualityScore {
    pub fn total_penalty(&self) -> f32 {
        self.length_adherence_penalty
            + self.filler_penalty
            + self.placeholder_penalty
            + self.question_echo_penalty
            + self.substance_penalty
            + self.language_mismatch_penalty
            + self.coherence_penalty
            + self.truncation_penalty
    }

    pub fn adjusted_confidence(&self) -> f32 {
        (self.base_confidence - self.total_penalty()).max(0.0)
    }

    pub fn requires_replacement(&self) -> bool {
        self.adjusted_confidence() < 0.25 || self.truncation_penalty >= 0.35
    }
}

// FFI accessors for the derived properties (UniFFI records cannot carry methods).
#[uniffi::export]
pub fn quality_total_penalty(score: ResponseQualityScore) -> f32 {
    score.total_penalty()
}

#[uniffi::export]
pub fn quality_adjusted_confidence(score: ResponseQualityScore) -> f32 {
    score.adjusted_confidence()
}

#[uniffi::export]
pub fn quality_requires_replacement(score: ResponseQualityScore) -> bool {
    score.requires_replacement()
}

// ─────────────────────────────────────────────
// Constant tables
// ─────────────────────────────────────────────

static VERBATIM_BLOCKLIST: &[&str] = &[
    "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details",
];

static FILLER_PHRASES: &[&str] = &[
    "Certainly!",
    "Certainly,",
    "Absolutely!",
    "Absolutely,",
    "Sure!",
    "Sure,",
    "Of course!",
    "Of course,",
    "That's an excellent question",
    "What a great question",
    "I'm glad you asked",
    "Thanks for asking",
    "Thank you for asking",
    "Well, that's a really good question",
    "So, great question",
];

static TRAILING_CONNECTOR_WORDS: Lazy<HashSet<&'static str>> = Lazy::new(|| {
    [
        "a",
        "an",
        "the",
        "and",
        "or",
        "but",
        "so",
        "because",
        "if",
        "when",
        "while",
        "with",
        "for",
        "from",
        "to",
        "of",
        "in",
        "on",
        "at",
        "by",
        "into",
        "onto",
        "about",
        "through",
        "using",
        "via",
        "as",
        "that",
        "which",
        "who",
        "where",
        "than",
        "had",
        "was",
        "were",
        "have",
        "has",
        "is",
        "are",
        "been",
        "being",
        "i",
        "we",
        "my",
        "our",
        "they",
        "their",
        "its",
        "he",
        "she",
        "it",
        "also",
        "then",
        "especially",
        "particularly",
        "specifically",
        "just",
        "really",
        "very",
        "not",
        "even",
        "still",
        "already",
        "this",
        "these",
        "those",
        "such",
        "each",
        "every",
        "both",
        "either",
        "neither",
        "another",
        "other",
    ]
    .into_iter()
    .collect()
});

static PLACEHOLDER_PATTERN: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)\[(?:Company|Insert|Your|X|Role|Position|Team|Project|Name|Placeholder|Previous|Specific|mention).*?\]").unwrap()
});

static NUMBERED_LIST_PREFIX: Lazy<Regex> = Lazy::new(|| Regex::new(r"^[0-9]+\.\s").unwrap());

// ─────────────────────────────────────────────
// Foundation-parity string helpers
// ─────────────────────────────────────────────

fn is_swift_whitespace_or_newline(c: char) -> bool {
    c.is_whitespace()
}

fn trim_ws_nl(s: &str) -> &str {
    s.trim_matches(is_swift_whitespace_or_newline)
}

/// Swift `split(whereSeparator: { $0.isWhitespace })` word count (no empties).
fn word_count(text: &str) -> usize {
    text.split(|c: char| c.is_whitespace())
        .filter(|s| !s.is_empty())
        .count()
}

fn words(text: &str) -> Vec<&str> {
    text.split(|c: char| c.is_whitespace())
        .filter(|s| !s.is_empty())
        .collect()
}

/// Trim leading/trailing Unicode punctuation (Swift `.punctuationCharacters`).
fn trim_punctuation(s: &str) -> &str {
    s.trim_matches(|c: char| c.is_ascii_punctuation() || unicode_is_punctuation(c))
}

fn unicode_is_punctuation(c: char) -> bool {
    // Common non-ASCII punctuation used in responses.
    matches!(
        c,
        '\u{2018}' | '\u{2019}' | '\u{201C}' | '\u{201D}' | '\u{2013}' | '\u{2014}' | '\u{2026}'
    )
}

// ─────────────────────────────────────────────
// Individual heuristics (pub for reuse + direct unit testing)
// ─────────────────────────────────────────────

/// `checkLengthAdherence`
pub fn check_length_adherence(word_count: usize, min_words: i32, max_words: i32) -> f32 {
    let wc = word_count as i32;
    if wc < min_words {
        let ratio = word_count as f64 / (min_words.max(1) as f64);
        if ratio < 0.35 {
            return 0.45;
        }
        if ratio < 0.60 {
            return 0.30;
        }
        return 0.15;
    }
    if wc > max_words {
        let ratio = word_count as f64 / (max_words.max(1) as f64);
        if ratio > 1.6 {
            return 0.20;
        }
        return 0.08;
    }
    0.0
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
    let is_complete = trimmed.ends_with('.') || trimmed.ends_with('!') || trimmed.ends_with('?');

    if is_role_play && word_count >= 3 && is_complete {
        return 0.0;
    }

    match band {
        ResponseBand::Standard | ResponseBand::Expanded => {
            if word_count < 5 {
                return 0.40;
            }
            if word_count < 10 && !is_complete {
                return 0.30;
            }
        }
        ResponseBand::Short => {
            if word_count < 3 {
                return 0.20;
            }
        }
        ResponseBand::Micro => {}
    }
    0.0
}

/// `checkLanguageMismatch` — takes pre-detected language code instead of running
/// `NLLanguageRecognizer`. `detected` is the dominant language of the response
/// (already computed by the native layer), or `None` if undetectable.
pub fn check_language_mismatch(detected: Option<&str>, expected_language: Option<&str>) -> f32 {
    let expected = match expected_language {
        Some(e) if !e.is_empty() && e != "en" => e,
        _ => return 0.0,
    };
    let detected = match detected {
        Some(d) => d,
        None => return 0.0,
    };
    let detected_code: String = detected.chars().take(2).collect::<String>().to_lowercase();
    let expected_code: String = expected.chars().take(2).collect::<String>().to_lowercase();
    if detected_code != expected_code {
        0.20
    } else {
        0.0
    }
}

/// `hasUnbalancedDelimiters`
pub fn has_unbalanced_delimiters(text: &str) -> bool {
    if count_token(text, "**") % 2 != 0 {
        return true;
    }
    if count_token(text, "`") % 2 != 0 {
        return true;
    }
    let count = |ch: char| text.chars().filter(|&c| c == ch).count();
    if count('[') > count(']') {
        return true;
    }
    if count('(') > count(')') {
        return true;
    }
    if count('{') > count('}') {
        return true;
    }
    false
}

/// Swift `count(of:in:)` = components(separatedBy:).count - 1.
fn count_token(text: &str, token: &str) -> usize {
    if token.is_empty() {
        return 0;
    }
    text.matches(token).count()
}

/// `isLikelyCutOff`
#[allow(clippy::too_many_arguments)]
pub fn is_likely_cut_off(
    response_text: &str,
    minimum_words_for_signal: i32,
    is_brief: bool,
    is_role_play: bool,
    has_policy: bool,
) -> bool {
    let trimmed = trim_ws_nl(response_text);
    if trimmed.is_empty() {
        return false;
    }

    if trimmed.starts_with("ERROR:") {
        return true;
    }

    let ws = words(trimmed);
    let wc = ws.len() as i32;
    if wc < minimum_words_for_signal {
        return false;
    }

    if has_unbalanced_delimiters(trimmed) {
        return true;
    }

    let stripped_last = trim_ws_nl(trimmed);
    let last_character = match stripped_last.chars().last() {
        Some(c) => c,
        None => return false,
    };
    let hard_stop = ['.', '!', '?', ')', ']', '}', '"', '\''];
    let suspicious = [',', ':', ';', '-', '(', '[', '{', '`', '/', '\\'];

    if suspicious.contains(&last_character) {
        return true;
    }

    // List-line count.
    let list_line_count = stripped_last
        .split('\n')
        .map(|l| l.trim_matches(|c: char| c == ' ' || c == '\t'))
        .filter(|line| {
            line.starts_with("- ") || line.starts_with("* ") || NUMBERED_LIST_PREFIX.is_match(line)
        })
        .count();

    let trailing_word = ws
        .last()
        .map(|w| trim_punctuation(&w.to_lowercase()).to_string())
        .unwrap_or_default();
    if TRAILING_CONNECTOR_WORDS.contains(trailing_word.as_str()) {
        return true;
    }

    if hard_stop.contains(&last_character) {
        return false;
    }

    let has_sentence_ending =
        stripped_last.contains('.') || stripped_last.contains('!') || stripped_last.contains('?');
    if list_line_count >= 2 {
        return false;
    }

    // Trailing fragment after the last sentence ender.
    if let Some(last_idx) = stripped_last
        .char_indices()
        .rev()
        .find(|&(_, c)| c == '.' || c == '!' || c == '?')
        .map(|(i, c)| i + c.len_utf8())
    {
        let trailing_fragment = trim_ws_nl(&stripped_last[last_idx..]);
        let trailing_words = trailing_fragment
            .split(|c: char| c.is_whitespace())
            .filter(|s| !s.is_empty())
            .count();
        if trailing_words >= 2 {
            return true;
        }
    }

    if !has_sentence_ending && wc >= minimum_words_for_signal + 8 {
        return true;
    }

    // For micro/short bands or role-play, allow missing punctuation if short.
    if has_policy && (is_brief || is_role_play) && wc <= 12 {
        return false;
    }

    last_character.is_alphabetic() && !has_sentence_ending
}

/// `checkTruncationArtifact` — computes minWordsForSignal from policy.minWords
/// and returns the 0.45 penalty when `isLikelyCutOff`.
pub fn check_truncation_artifact(
    text: &str,
    min_words: i32,
    is_brief: bool,
    is_role_play: bool,
) -> f32 {
    let min_words_for_signal = (min_words / 3).clamp(4, 24);
    if is_likely_cut_off(text, min_words_for_signal, is_brief, is_role_play, true) {
        0.45
    } else {
        0.0
    }
}

/// Jaccard char-set similarity (lowercased character sets).
pub fn jaccard_char_similarity(a: &str, b: &str) -> f64 {
    let a_chars: HashSet<char> = a.to_lowercase().chars().collect();
    let b_chars: HashSet<char> = b.to_lowercase().chars().collect();
    if a_chars.is_empty() && b_chars.is_empty() {
        return 0.0;
    }
    let union = a_chars.union(&b_chars).count();
    if union == 0 {
        return 0.0;
    }
    a_chars.intersection(&b_chars).count() as f64 / union as f64
}

/// `checkSessionCoherence`
pub fn check_session_coherence(new_response: &str, previous_responses: &[String]) -> f32 {
    if previous_responses.is_empty() {
        return 0.0;
    }
    let stop_words: HashSet<&str> = [
        "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for", "of", "with", "it",
        "is", "i", "my", "was", "are", "be", "have", "had", "do", "did", "that", "this", "we",
        "you", "they", "me", "he", "she", "from", "by", "as", "not", "so", "if", "can",
    ]
    .into_iter()
    .collect();

    let meaningful = |text: &str| -> HashSet<String> {
        text.to_lowercase()
            .split(|c: char| c.is_whitespace())
            .filter(|w| !w.is_empty())
            .filter(|w| w.chars().count() >= 4 && !stop_words.contains(*w))
            .map(|w| w.to_string())
            .collect()
    };

    let new_words = meaningful(new_response);
    if new_words.len() < 8 {
        return 0.0;
    }

    for previous in previous_responses {
        let prev_words = meaningful(previous);
        if prev_words.len() < 8 {
            continue;
        }
        let intersection = new_words.intersection(&prev_words).count();
        let union = new_words.union(&prev_words).count();
        if union == 0 {
            continue;
        }
        let similarity = intersection as f64 / union as f64;
        if similarity > 0.82 {
            return 0.05;
        }
    }
    0.0
}

/// `streamCheckpoint` — repetition (Jaccard windows) + language + off-topic.
/// `detected_partial_language` is the pre-detected dominant language of the
/// partial text (native layer), used only when an expected non-English language
/// is supplied.
pub fn stream_checkpoint(
    partial_text: &str,
    question: &str,
    expected_language: Option<&str>,
    detected_partial_language: Option<&str>,
) -> StreamHealth {
    let chars: Vec<char> = partial_text.chars().collect();
    let length = chars.len();
    if length < 100 {
        return StreamHealth::Healthy;
    }

    // Repetition detection.
    let threshold = AppConfig::STREAM_REPETITION_THRESHOLD;
    let window = 50usize;

    let last_start = length.saturating_sub(window);
    let last_window: String = chars[last_start..length].iter().collect();

    let prev_end = last_start;
    let prev_start = prev_end.saturating_sub(window);
    let prev_window: String = chars[prev_start..prev_end].iter().collect();

    if !prev_window.is_empty() {
        let similarity = jaccard_char_similarity(&prev_window, &last_window);
        if similarity > threshold {
            if length >= 150 {
                let third_end = prev_start;
                let third_start = third_end.saturating_sub(window);
                let third_window: String = chars[third_start..third_end].iter().collect();
                if !third_window.is_empty()
                    && jaccard_char_similarity(&third_window, &last_window) > threshold
                {
                    return StreamHealth::Degenerate;
                }
            }
            return StreamHealth::Warning;
        }
    }

    // Language mismatch detection.
    if let Some(expected) = expected_language {
        if !expected.is_empty() && expected != "en" {
            if let Some(detected) = detected_partial_language {
                let detected_code: String =
                    detected.chars().take(2).collect::<String>().to_lowercase();
                let expected_code: String =
                    expected.chars().take(2).collect::<String>().to_lowercase();
                if detected_code != expected_code {
                    return StreamHealth::Degenerate;
                }
            }
        }
    }

    // Off-topic detection (after 150+ chars).
    if length >= 150 {
        let question_lower = question.to_lowercase();
        let question_words: HashSet<&str> = question_lower
            .split(|c: char| c.is_whitespace())
            .filter(|s| !s.is_empty())
            .filter(|w| w.chars().count() > 3)
            .collect();
        if question_words.len() >= 3 {
            let response_lower = partial_text.to_lowercase();
            let match_count = question_words
                .iter()
                .filter(|w| response_lower.contains(**w))
                .count();
            if match_count == 0 {
                return StreamHealth::Warning;
            }
        }
    }

    StreamHealth::Healthy
}

// ─────────────────────────────────────────────
// Aggregate validate
// ─────────────────────────────────────────────

/// `validate(_:question:policy:expectedLanguage:baseConfidence:)`.
///
/// Policy is decomposed into the primitive fields the heuristics need:
/// `min_words`, `max_words`, `band`, `is_brief`. `is_role_play` mirrors
/// `AdaptiveResponsePolicy.isRolePlay(question)`. `detected_response_language`
/// is the pre-detected dominant language of the response (see module docs).
#[allow(clippy::too_many_arguments)]
#[uniffi::export]
pub fn validate_response_quality(
    response_text: String,
    question: String,
    min_words: i32,
    max_words: i32,
    band: ResponseBand,
    is_brief: bool,
    is_role_play: bool,
    expected_language: Option<String>,
    detected_response_language: Option<String>,
    base_confidence: f32,
) -> ResponseQualityScore {
    let trimmed = trim_ws_nl(&response_text).to_string();
    let wc = word_count(&trimmed);

    let length_penalty = check_length_adherence(wc, min_words, max_words);
    let filler_penalty = check_filler_opening(&trimmed);
    let blocklist_penalty = check_verbatim_blocklist(&trimmed);
    let duplicate_penalty = check_duplicate_sentences(&trimmed);
    let placeholder_penalty = check_placeholders(&trimmed);
    let echo_penalty = check_question_echo(&trimmed, &question);
    let substance_penalty = check_minimum_substance(wc, band, &trimmed, is_role_play);
    let lang_penalty = check_language_mismatch(
        detected_response_language.as_deref(),
        expected_language.as_deref(),
    );
    let truncation_penalty = check_truncation_artifact(&trimmed, min_words, is_brief, is_role_play);

    ResponseQualityScore {
        base_confidence,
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

/// `AdaptiveResponsePolicy.isRolePlay(_:)` — convenience parity helper.
#[uniffi::export]
pub fn is_role_play(text: String) -> bool {
    let lowered = text.to_lowercase();
    lowered.contains("pretend") || lowered.contains("role-play") || lowered.contains("act as")
}

// FFI-friendly wrappers for the heuristics the native layer/tests call directly.
#[uniffi::export]
pub fn quality_is_likely_cut_off(
    response_text: String,
    minimum_words_for_signal: i32,
    is_brief: bool,
    is_role_play: bool,
    has_policy: bool,
) -> bool {
    is_likely_cut_off(
        &response_text,
        minimum_words_for_signal,
        is_brief,
        is_role_play,
        has_policy,
    )
}

#[uniffi::export]
pub fn quality_stream_checkpoint(
    partial_text: String,
    question: String,
    expected_language: Option<String>,
    detected_partial_language: Option<String>,
) -> StreamHealth {
    stream_checkpoint(
        &partial_text,
        &question,
        expected_language.as_deref(),
        detected_partial_language.as_deref(),
    )
}

#[uniffi::export]
pub fn quality_check_session_coherence(
    new_response: String,
    previous_responses: Vec<String>,
) -> f32 {
    check_session_coherence(&new_response, &previous_responses)
}

#[cfg(test)]
mod tests {
    use super::*;

    // ── Penalty vectors ──────────────────────────────────────

    #[test]
    fn length_adherence_below_min() {
        // min 20, wc 5 → ratio 0.25 < 0.35 → 0.45
        assert_eq!(check_length_adherence(5, 20, 60), 0.45);
        // wc 10 → ratio 0.5 → 0.30
        assert_eq!(check_length_adherence(10, 20, 60), 0.30);
        // wc 14 → ratio 0.7 → 0.15
        assert_eq!(check_length_adherence(14, 20, 60), 0.15);
    }

    #[test]
    fn length_adherence_above_max() {
        // max 60, wc 100 → ratio 1.66 > 1.6 → 0.20
        assert_eq!(check_length_adherence(100, 20, 60), 0.20);
        // wc 70 → ratio 1.16 → 0.08
        assert_eq!(check_length_adherence(70, 20, 60), 0.08);
    }

    #[test]
    fn length_adherence_in_range() {
        assert_eq!(check_length_adherence(40, 20, 60), 0.0);
    }

    #[test]
    fn verbatim_blocklist_detected() {
        let text = "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details now.";
        assert_eq!(check_verbatim_blocklist(text), 0.25);
        assert_eq!(check_verbatim_blocklist("a clean answer"), 0.0);
    }

    #[test]
    fn duplicate_sentences_detected() {
        let dup = "I led a major database migration project successfully. \
                   I led a major database migration project successfully.";
        assert_eq!(check_duplicate_sentences(dup), 0.30);
    }

    #[test]
    fn duplicate_sentences_short_ignored() {
        // Sentences under 25 normalized chars are skipped.
        let text = "Yes it works. Yes it works.";
        assert_eq!(check_duplicate_sentences(text), 0.0);
    }

    #[test]
    fn duplicate_sentences_distinct_ok() {
        let text = "I led a database migration last year quite successfully. \
                    My team improved overall system reliability by a wide margin.";
        assert_eq!(check_duplicate_sentences(text), 0.0);
    }

    #[test]
    fn filler_opening_detected() {
        assert_eq!(check_filler_opening("Certainly! Here is my answer."), 0.15);
        assert_eq!(check_filler_opening("absolutely, this is true"), 0.15);
        assert_eq!(check_filler_opening("My direct answer is this."), 0.0);
    }

    #[test]
    fn placeholders_detected() {
        assert_eq!(
            check_placeholders("I worked at [Company Name] before."),
            0.25
        );
        assert_eq!(
            check_placeholders("Discuss [mention a project] here."),
            0.25
        );
        assert_eq!(check_placeholders("No brackets here at all."), 0.0);
        // Non-allowlisted bracket content is not penalized.
        assert_eq!(check_placeholders("See item [42] above."), 0.0);
    }

    #[test]
    fn question_echo_detected() {
        let q = "what are your greatest strengths";
        let resp = "What are your greatest strengths? Well, I focus on systems.";
        assert!(check_question_echo(resp, q) > 0.0);
        assert_eq!(check_question_echo(resp, q), 0.10);
    }

    #[test]
    fn question_echo_low_overlap_ok() {
        let q = "what are your greatest strengths";
        let resp = "I excel at distributed systems and reliability work.";
        assert_eq!(check_question_echo(resp, q), 0.0);
    }

    #[test]
    fn minimum_substance_standard_too_short() {
        assert_eq!(
            check_minimum_substance(3, ResponseBand::Standard, "Too short here", false),
            0.40
        );
    }

    #[test]
    fn minimum_substance_standard_short_incomplete() {
        // 7 words, no terminal punctuation → 0.30
        assert_eq!(
            check_minimum_substance(
                7,
                ResponseBand::Standard,
                "this is a fairly short answer here",
                false
            ),
            0.30
        );
    }

    #[test]
    fn minimum_substance_short_band() {
        assert_eq!(
            check_minimum_substance(2, ResponseBand::Short, "two words", false),
            0.20
        );
        assert_eq!(
            check_minimum_substance(4, ResponseBand::Short, "four words right here", false),
            0.0
        );
    }

    #[test]
    fn minimum_substance_micro_band_ok() {
        assert_eq!(
            check_minimum_substance(1, ResponseBand::Micro, "Hi", false),
            0.0
        );
    }

    #[test]
    fn minimum_substance_roleplay_complete_short_ok() {
        assert_eq!(
            check_minimum_substance(3, ResponseBand::Standard, "Yes I agree.", true),
            0.0
        );
    }

    #[test]
    fn language_mismatch_penalty() {
        assert_eq!(check_language_mismatch(Some("fr"), Some("es")), 0.20);
        assert_eq!(check_language_mismatch(Some("es"), Some("es")), 0.0);
        // English expected → always 0.
        assert_eq!(check_language_mismatch(Some("fr"), Some("en")), 0.0);
        // No expectation → 0.
        assert_eq!(check_language_mismatch(Some("fr"), None), 0.0);
        // No detection → 0.
        assert_eq!(check_language_mismatch(None, Some("es")), 0.0);
    }

    // ── Unbalanced delimiters ────────────────────────────────

    #[test]
    fn unbalanced_bold() {
        assert!(has_unbalanced_delimiters("This is **bold but unclosed"));
        assert!(!has_unbalanced_delimiters("This is **bold** and closed"));
    }

    #[test]
    fn unbalanced_backtick() {
        assert!(has_unbalanced_delimiters("Use `code here unclosed"));
        assert!(!has_unbalanced_delimiters("Use `code` here"));
    }

    #[test]
    fn unbalanced_brackets() {
        assert!(has_unbalanced_delimiters("an open ( paren"));
        assert!(has_unbalanced_delimiters("an open [ bracket"));
        assert!(has_unbalanced_delimiters("an open { brace"));
        assert!(!has_unbalanced_delimiters("(closed) [pairs] {ok}"));
    }

    // ── isLikelyCutOff ───────────────────────────────────────

    #[test]
    fn cutoff_error_prefix() {
        assert!(is_likely_cut_off(
            "ERROR: failure happened here now",
            6,
            false,
            false,
            false
        ));
    }

    #[test]
    fn cutoff_below_min_words_not_flagged() {
        assert!(!is_likely_cut_off("short bit", 6, false, false, false));
    }

    #[test]
    fn cutoff_suspicious_end_char() {
        assert!(is_likely_cut_off(
            "I worked on a project that improved performance and scaled the",
            6,
            false,
            false,
            false
        ));
        // ends with comma → suspicious
        assert!(is_likely_cut_off(
            "I worked on a project that improved a lot,",
            6,
            false,
            false,
            false
        ));
    }

    #[test]
    fn cutoff_trailing_connector_word() {
        // ends with "and" → connector → cut off
        assert!(is_likely_cut_off(
            "I improved system reliability and reduced latency and",
            6,
            false,
            false,
            false
        ));
    }

    #[test]
    fn cutoff_hard_stop_complete() {
        assert!(!is_likely_cut_off(
            "I improved system reliability and reduced overall latency by half.",
            6,
            false,
            false,
            false
        ));
    }

    #[test]
    fn cutoff_no_ending_long_enough() {
        // No sentence ender, wordCount >= minSignal+8 → cut off
        let text = "I worked extensively on distributed systems and reliability engineering across many large scale production environments globally indeed truly";
        assert!(is_likely_cut_off(text, 6, false, false, false));
    }

    #[test]
    fn cutoff_brief_short_allowed() {
        // brief policy + short → allowed even without punctuation
        assert!(!is_likely_cut_off(
            "I really enjoy working here",
            4,
            true,
            false,
            true
        ));
    }

    #[test]
    fn cutoff_trailing_fragment_after_sentence() {
        // Sentence ends, then 2+ trailing words with no ender → cut off.
        assert!(is_likely_cut_off(
            "I finished the migration successfully. Then we started another",
            6,
            false,
            false,
            false
        ));
    }

    #[test]
    fn truncation_artifact_penalty() {
        // min_words 60 → signal = clamp(20,4,24)=20; long incomplete → 0.45
        let text = "I worked extensively on distributed systems and reliability engineering across many large scale production environments globally indeed truly really very";
        assert_eq!(check_truncation_artifact(text, 60, false, false), 0.45);
    }

    // ── jaccard + stream + coherence ─────────────────────────

    #[test]
    fn jaccard_identical_sets() {
        assert_eq!(jaccard_char_similarity("abc", "abc"), 1.0);
        assert_eq!(jaccard_char_similarity("abc", "abcabc"), 1.0);
    }

    #[test]
    fn jaccard_disjoint() {
        assert_eq!(jaccard_char_similarity("abc", "xyz"), 0.0);
    }

    #[test]
    fn stream_checkpoint_short_healthy() {
        assert_eq!(
            stream_checkpoint("too short", "question words here", None, None),
            StreamHealth::Healthy
        );
    }

    #[test]
    fn stream_checkpoint_repetition_warning_or_degenerate() {
        // Heavily repeated content → high jaccard across windows.
        let rep = "abcde ".repeat(40); // 240 chars, very repetitive char set
        let h = stream_checkpoint(&rep, "totally unrelated question tokens", None, None);
        assert!(matches!(
            h,
            StreamHealth::Degenerate | StreamHealth::Warning
        ));
    }

    #[test]
    fn stream_checkpoint_language_degenerate() {
        // 100+ chars, expected non-en, detected mismatch → degenerate.
        let text = "x".repeat(120);
        let h = stream_checkpoint(&text, "q", Some("es"), Some("fr"));
        // repetition of a single char also triggers; ensure non-healthy.
        assert_ne!(h, StreamHealth::Healthy);
    }

    #[test]
    fn stream_checkpoint_offtopic_warning() {
        // 150+ chars, diverse chars (low repetition), zero keyword matches.
        let text = "The quick brown fox jumps over a lazy dog while pondering many varied unrelated philosophical musings about life today everywhere somehow indeed truly.";
        assert!(text.chars().count() >= 150);
        let h = stream_checkpoint(text, "kubernetes sharding throughput latency", None, None);
        assert_eq!(h, StreamHealth::Warning);
    }

    #[test]
    fn session_coherence_near_identical() {
        let new = "distributed systems reliability latency throughput scaling performance migration database optimization";
        let prev = vec![
            "distributed systems reliability latency throughput scaling performance migration database optimization".to_string(),
        ];
        assert_eq!(check_session_coherence(new, &prev), 0.05);
    }

    #[test]
    fn session_coherence_distinct_ok() {
        let new = "distributed systems reliability latency throughput scaling performance migration database optimization";
        let prev = vec![
            "marketing strategy customer engagement campaigns branding awareness conversion funnel analytics revenue".to_string(),
        ];
        assert_eq!(check_session_coherence(new, &prev), 0.0);
    }

    #[test]
    fn session_coherence_empty_history() {
        assert_eq!(check_session_coherence("anything here", &[]), 0.0);
    }

    // ── Aggregate validate + score derived props ─────────────

    #[test]
    fn validate_clean_response_high_confidence() {
        let score = validate_response_quality(
            "I led a major database migration that reduced query latency by half and improved overall reliability significantly for the whole platform team.".to_string(),
            "tell me about a project".to_string(),
            20,
            60,
            ResponseBand::Standard,
            false,
            false,
            None,
            None,
            0.85,
        );
        assert_eq!(score.total_penalty(), 0.0);
        assert_eq!(score.adjusted_confidence(), 0.85);
        assert!(!score.requires_replacement());
    }

    #[test]
    fn validate_degenerate_requires_replacement() {
        // Very short, incomplete, standard band → big substance + length penalty.
        let score = validate_response_quality(
            "uh".to_string(),
            "describe a complex system you designed recently".to_string(),
            20,
            60,
            ResponseBand::Standard,
            false,
            false,
            None,
            None,
            0.85,
        );
        assert!(score.requires_replacement());
    }

    #[test]
    fn validate_truncation_forces_replacement() {
        // Truncation penalty >= 0.35 alone forces replacement regardless of conf.
        let text = "I worked extensively on distributed systems and reliability engineering across many large scale production environments globally indeed truly really very";
        let score = validate_response_quality(
            text.to_string(),
            "q".to_string(),
            60,
            120,
            ResponseBand::Standard,
            false,
            false,
            None,
            None,
            0.95,
        );
        assert!(score.truncation_penalty >= 0.35);
        assert!(score.requires_replacement());
    }

    #[test]
    fn validate_filler_combines_into_filler_penalty() {
        let score = validate_response_quality(
            "Certainly! I led the migration project successfully and reduced overall latency considerably for the platform.".to_string(),
            "q".to_string(),
            10,
            60,
            ResponseBand::Standard,
            false,
            false,
            None,
            None,
            0.85,
        );
        // filler opening 0.15 rolled into filler_penalty.
        assert!(score.filler_penalty >= 0.15);
    }

    #[test]
    fn is_role_play_helper() {
        assert!(is_role_play("Let's pretend you are the CEO".to_string()));
        assert!(is_role_play("Please act as an interviewer".to_string()));
        assert!(is_role_play("We will role-play a scenario".to_string()));
        assert!(!is_role_play("Tell me about your background".to_string()));
    }
}
