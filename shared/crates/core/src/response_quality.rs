//! Response quality validator — pure-heuristic port of
//! `Sources/MeetingFlow/Services/Response/ResponseQualityValidator.swift`.
//!
//! Language detection remains native. The caller passes already-detected
//! dominant language codes into the Rust heuristics.

mod currency_calculation;
pub use currency_calculation::grounded_currency_calculations;
mod answer_facts;
mod fact_numbers;
pub use answer_facts::{answer_has_fact_conflict, AnswerFactInput};
mod coherence;
mod constants;
mod cutoff;
mod grounding;
mod profile_facts;
mod stream;
mod text;
pub(crate) use text::{is_sentence_terminator, is_word_char};
mod validation;

pub use coherence::check_session_coherence;
pub use cutoff::{
    check_truncation_artifact, has_unbalanced_delimiters, is_likely_cut_off, CutOffPolicy,
};
pub use grounding::{grounding_penalty, ungrounded_figures};
pub use profile_facts::{has_profile_fact_conflict, has_profile_fact_conflict_in_meeting};
pub use stream::{jaccard_char_similarity, stream_checkpoint};
pub use validation::{
    auto_fix, check_duplicate_sentences, check_filler_opening, check_language_mismatch,
    check_length_adherence, check_minimum_substance, check_placeholders, check_question_echo,
    check_verbatim_blocklist,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ResponseBand {
    Micro,
    Short,
    Standard,
    Expanded,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum StreamHealth {
    Healthy,
    Warning,
    Degenerate,
}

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
    validation::validate_response_quality_impl(validation::ValidationRequest {
        response_text: crate::answer_diagram::split_prose(&response_text).0,
        question,
        min_words,
        max_words,
        band,
        is_brief,
        is_role_play,
        expected_language,
        detected_response_language,
        base_confidence,
    })
}

#[uniffi::export]
pub fn is_role_play(text: String) -> bool {
    let lowered = text.to_lowercase();
    lowered.contains("pretend") || lowered.contains("role-play") || lowered.contains("act as")
}

#[uniffi::export]
pub fn quality_is_likely_cut_off(
    response_text: String,
    minimum_words_for_signal: i32,
    is_brief: bool,
    is_role_play: bool,
    has_policy: bool,
) -> bool {
    // A diagram the budget cut off is dropped, not a reason to retry the answer.
    is_likely_cut_off(
        &crate::answer_diagram::split_prose(&response_text).0,
        CutOffPolicy {
            minimum_words_for_signal,
            is_brief,
            is_role_play,
            has_policy,
        },
    )
}

#[uniffi::export]
pub fn quality_has_unbalanced_delimiters(text: String) -> bool {
    has_unbalanced_delimiters(&text)
}

#[uniffi::export]
pub fn quality_auto_fix(response_text: String) -> String {
    auto_fix(&response_text)
}

#[uniffi::export]
pub fn quality_stream_checkpoint(
    partial_text: String,
    question: String,
    expected_language: Option<String>,
    detected_partial_language: Option<String>,
) -> StreamHealth {
    stream_checkpoint(
        &crate::answer_diagram::split_prose(&partial_text).0,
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

/// Normalize provider/OS language tags consistently for both native clients.
fn normalize_language_code(code: &str) -> String {
    let lower = code.trim().to_ascii_lowercase();
    let base = lower.split(['-', '_']).next().unwrap_or("");
    match base {
        "nb" | "nn" => "no".into(),
        _ => base.into(),
    }
}

#[cfg(test)]
#[path = "response_quality_tests.rs"]
mod response_quality_tests;
