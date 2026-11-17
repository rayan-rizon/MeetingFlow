//! Answer-model decisions and proxy-response parsing.
//!
//! The apps never call a model provider directly: every request goes through
//! the `ai-proxy` Edge Function, which answers in the Gemini-shaped JSON/SSE
//! contract the parsers below read (`candidates[].content.parts[].text` plus
//! `usageMetadata`) whatever model served it. The direct Google client that
//! used to live here had no callers and was removed with the Gemini models.

use crate::config::AppConfig;
use crate::models::{AppError, GeminiModel};

// ─────────────────────────────────────────────
// MARK: - Parsed Response Types
// ─────────────────────────────────────────────

/// Token usage accounting parsed from a Gemini response's `usageMetadata`.
/// Mirrors the Swift `GeminiTokenUsage` struct (GeminiAPIClient.swift).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct GeminiTokenUsage {
    pub prompt_token_count: i32,
    pub candidates_token_count: i32,
    pub total_token_count: i32,
}

/// A single parsed SSE chunk: the joined text fragment plus any usage metadata.
/// Mirrors the Swift `GeminiParsedChunk` struct (GeminiAPIClient.swift).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct GeminiParsedChunk {
    pub text: String,
    pub usage: Option<GeminiTokenUsage>,
    pub finish_reason: Option<String>,
}

// ─────────────────────────────────────────────
// MARK: - Fallback Decision Tables
// ─────────────────────────────────────────────
//
// Pure model→model / →Bool / →Double decisions ported byte-for-byte from the
// `nonisolated static` helpers in GeminiAPIClient.swift (~lines 673-732). The
// platform layer (Swift/C#) calls these to decide retry/fallback behavior; the
// live HTTP client stays native.

/// The model to retry on when `model` fails: always another provider, so a
/// provider outage costs one retry rather than the answer. GPT-6 Luna (OpenAI)
/// falls back to DeepSeek; Sonnet falls back to Haiku; every other model falls back to GPT-6 Luna.
#[uniffi::export]
pub fn compatibility_fallback_model(model: GeminiModel) -> GeminiModel {
    match model {
        GeminiModel::Gpt6Luna => GeminiModel::DeepSeekV4Flash,
        // Sonnet answers hard coding questions; Haiku is the closest model
        // that is still strong at code, so it comes before the general default.
        GeminiModel::ClaudeSonnet55 => GeminiModel::ClaudeHaiku55,
        GeminiModel::DeepSeekV4Flash
        | GeminiModel::ClaudeHaiku55
        | GeminiModel::DeepSeekV41Flash
        | GeminiModel::Glm53Flash => GeminiModel::Gpt6Luna,
    }
}

/// Every current model is sent as-is. Kept as the seam that maps a model id the
/// backend stops accepting onto a supported one.
#[uniffi::export]
pub fn request_compatible_model(model: GeminiModel) -> GeminiModel {
    model
}

/// A malformed reply from either provider is retried on the other one.
#[uniffi::export]
pub fn should_fallback_after_malformed(_model: GeminiModel) -> bool {
    true
}

/// Whether an HTTP error should retry on the fallback provider.
///
/// Non-`RequestFailed` errors never do. `404` (model withdrawn), a synthetic
/// `0` (stream stalled before a status), and the proxy's provider-failure
/// statuses `502`/`503`/`504` do: those are upstream-provider problems that
/// the other provider does not share. `429` and `4xx` are about the user's
/// plan or request and would fail the same way on either model.
#[uniffi::export]
pub fn should_fallback_after_http_error(error: AppError, model: GeminiModel) -> bool {
    let status_code = match error {
        AppError::RequestFailed { status_code, .. } => status_code,
        _ => return false,
    };
    if compatibility_fallback_model(model) == model {
        return false;
    }
    matches!(status_code, 0 | 404 | 502 | 503 | 504)
}

/// First-token (TTFT) budget before the stream is abandoned for the fallback.
///
/// Measured 2026-09-24, streamed through OpenRouter with a full profile:
/// GPT-6 Luna median 1.2 s / max 1.7 s, DeepSeek median 0.44 s / max 0.64 s.
/// Streamed 2026-10-27 (short prompts): Haiku 5.5 median 1.1 s / max 1.9 s,
/// DeepSeek V4.1 0.5 / 1.6 s, GLM 5.3 Flash 1.1 / 1.5 s (reasoning at `low`),
/// Sonnet 5.5 1.0 / 1.2 s.
#[uniffi::export]
pub fn first_token_timeout_seconds(model: GeminiModel) -> f64 {
    match model {
        GeminiModel::Gpt6Luna | GeminiModel::ClaudeHaiku55 => {
            AppConfig::SSE_FIRST_TOKEN_TIMEOUT_SECONDS.min(4.0)
        }
        GeminiModel::DeepSeekV4Flash | GeminiModel::DeepSeekV41Flash | GeminiModel::Glm53Flash => {
            AppConfig::SSE_FIRST_TOKEN_TIMEOUT_SECONDS.min(3.5)
        }
        // A larger model: abandoning it early would hand a hard question to
        // the cheaper fallback before Sonnet had a fair chance.
        GeminiModel::ClaudeSonnet55 => AppConfig::SSE_FIRST_TOKEN_TIMEOUT_SECONDS.min(6.0),
    }
}

/// Parse one SSE `data:` payload into text + usage metadata.
///
/// Byte-exact port of `GeminiAPIClient.parseSSEChunk(_:)`. Returns `None` only
/// when the payload is not valid JSON (Swift returns nil on JSON parse failure);
/// otherwise returns a chunk whose `text` is the joined candidate parts (empty
/// string when absent, matching Swift's `?? ""`) and `usage` parsed when present.
#[uniffi::export]
pub fn parse_sse_chunk(json_string: &str) -> Option<GeminiParsedChunk> {
    let json: serde_json::Value = serde_json::from_str(json_string).ok()?;
    let usage = extract_usage_metadata(&json);
    // Streaming parts are model *tokens*, which split words at arbitrary points.
    // They must be concatenated exactly as received.
    let text = extract_joined_text(&json, PartJoinMode::Verbatim).unwrap_or_default();
    let finish_reason = json.get("finishReason")
        .or_else(|| json.pointer("/choices/0/finish_reason"))
        .or_else(|| json.pointer("/candidates/0/finishReason"))
        .and_then(serde_json::Value::as_str)
        .map(str::to_owned);
    Some(GeminiParsedChunk { text, usage, finish_reason })
}

#[uniffi::export]
pub fn hit_output_limit(reason: Option<String>) -> bool {
    reason.is_some_and(|value| ["length", "max_tokens"].iter().any(|tag| value.eq_ignore_ascii_case(tag)))
}

#[uniffi::export]
pub fn needs_code_stream_recovery(text: String, interrupted: bool, finish_reason: Option<String>) -> bool {
    interrupted || hit_output_limit(finish_reason)
        || crate::response_quality::quality_is_likely_cut_off(text, 8, false, false, false)
}

/// Join ALL candidates[0].content.parts[*].text while repairing split words.
///
/// Port of `GeminiAPIClient.extractJoinedText(from:)` + `joinTextParts(_:)`
/// Returns `None` when the structure is absent or the joined text is empty
/// (mirrors `text.isEmpty ? nil : text`).
/// How to combine `parts[]`, which differs by entry point.
///
/// The two cases are indistinguishable at any single boundary — "The" + "most"
/// needs a space, "bigge" + "st" must not have one, and both are
/// letter-meets-letter. They are perfectly distinguishable by *where the parts
/// came from*, which is what this encodes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PartJoinMode {
    /// Concatenate exactly. For streamed token deltas.
    Verbatim,
    /// Insert a separator where one is clearly missing. For a completed
    /// response's `parts[]`.
    RepairWordBoundaries,
}

fn extract_joined_text(json: &serde_json::Value, mode: PartJoinMode) -> Option<String> {
    let parts = json
        .get("candidates")?
        .as_array()?
        .first()?
        .get("content")?
        .get("parts")?
        .as_array()?;

    let text = join_text_parts(
        parts
            .iter()
            .filter_map(|p| p.get("text").and_then(|t| t.as_str())),
        mode,
    );

    if text.is_empty() {
        None
    } else {
        Some(text)
    }
}

fn join_text_parts<'a>(
    fragments: impl IntoIterator<Item = &'a str>,
    mode: PartJoinMode,
) -> String {
    let mut text = String::new();

    for fragment in fragments {
        if mode == PartJoinMode::RepairWordBoundaries && should_insert_space(&text, fragment) {
            text.push(' ');
        }

        text.push_str(fragment);
    }

    text
}

fn should_insert_space(accumulated_text: &str, next_fragment: &str) -> bool {
    let Some(boundary) = FragmentBoundary::new(accumulated_text, next_fragment) else {
        return false;
    };

    boundary.should_insert_space()
}

fn is_standalone_bullet_marker(text: &str) -> bool {
    let trimmed_line = text
        .split('\n')
        .next_back()
        .unwrap_or(text)
        .trim_matches(char::is_whitespace);

    matches!(trimmed_line, "-" | "•" | "*")
}

struct FragmentBoundary<'a> {
    accumulated_text: &'a str,
    last: char,
    first: char,
    has_literal_spacing: bool,
}

impl<'a> FragmentBoundary<'a> {
    fn new(accumulated_text: &'a str, next_fragment: &'a str) -> Option<Self> {
        Some(Self {
            accumulated_text,
            last: accumulated_text
                .chars()
                .rev()
                .find(|c| !c.is_whitespace())?,
            first: next_fragment.chars().find(|c| !c.is_whitespace())?,
            has_literal_spacing: has_literal_boundary_spacing(accumulated_text, next_fragment),
        })
    }

    fn should_insert_space(&self) -> bool {
        self.can_insert_space()
            && (self.is_word_boundary()
                || self.is_sentence_boundary()
                || self.is_standalone_bullet_boundary())
    }

    fn can_insert_space(&self) -> bool {
        !self.has_literal_spacing
            && !attaches_to_previous(self.first)
            && !attaches_to_next(self.last)
    }

    /// Letter meets letter — two whole words that lost their separator.
    ///
    /// Only ever consulted under `PartJoinMode::RepairWordBoundaries`. Applying
    /// it to a token stream shipped "The bigge st risk is scope cr eep — if we
    /// kee p addi ng features" into the answer panel, because letter-meets-letter
    /// is the *normal* case at a tokenizer boundary ("bigge|st", "cr|eep",
    /// "addi|ng", "a|nd"). Each fragment looks fine on its own; the damage only
    /// appears in the assembled text.
    fn is_word_boundary(&self) -> bool {
        self.last.is_alphanumeric() && self.first.is_alphanumeric()
    }

    fn is_sentence_boundary(&self) -> bool {
        // A closing "»" ends a marked clause: the next word starts a new one.
        (is_sentence_punctuation(self.last) || self.last == '»') && self.first.is_alphanumeric()
    }

    fn is_standalone_bullet_boundary(&self) -> bool {
        is_standalone_bullet_marker(self.accumulated_text) && self.first.is_alphanumeric()
    }
}

fn has_literal_boundary_spacing(accumulated_text: &str, next_fragment: &str) -> bool {
    accumulated_text
        .chars()
        .next_back()
        .is_some_and(char::is_whitespace)
        || next_fragment
            .chars()
            .next()
            .is_some_and(char::is_whitespace)
}

fn attaches_to_previous(character: char) -> bool {
    matches!(
        character,
        '\'' | '’' | ',' | '.' | '!' | '?' | ';' | ':' | ')' | ']' | '}' | '"'
    )
}

fn attaches_to_next(character: char) -> bool {
    matches!(character, '(' | '[' | '{' | '"')
}

fn is_sentence_punctuation(character: char) -> bool {
    matches!(character, '.' | '!' | '?' | ';' | ':')
}

/// Extract `usageMetadata`, supporting BOTH snake_case and camelCase keys.
///
/// Port of `GeminiAPIClient.extractUsageMetadata(from:)`. Returns `None` unless
/// both prompt and output counts are present; total defaults to prompt+output
/// when absent (mirrors Swift's `?? (prompt + output)`).
fn extract_usage_metadata(json: &serde_json::Value) -> Option<GeminiTokenUsage> {
    let usage = json
        .get("usage_metadata")
        .or_else(|| json.get("usageMetadata"))?;

    let prompt = int_value(
        usage
            .get("prompt_token_count")
            .or_else(|| usage.get("promptTokenCount")),
    )?;
    let output = int_value(
        usage
            .get("candidates_token_count")
            .or_else(|| usage.get("candidatesTokenCount")),
    )?;
    let total = int_value(
        usage
            .get("total_token_count")
            .or_else(|| usage.get("totalTokenCount")),
    )
    .unwrap_or(prompt + output);

    Some(GeminiTokenUsage {
        prompt_token_count: prompt,
        candidates_token_count: output,
        total_token_count: total,
    })
}

/// Coerce a JSON value to an `i32`, accepting a number OR a numeric string.
///
/// Port of `GeminiAPIClient.intValue(_:)` (NSNumber → intValue; String → Int(_)).
fn int_value(value: Option<&serde_json::Value>) -> Option<i32> {
    match value {
        Some(serde_json::Value::Number(n)) => n.as_i64().map(|v| v as i32),
        Some(serde_json::Value::String(s)) => s.parse::<i32>().ok(),
        _ => None,
    }
}

#[cfg(test)]
fn parse_non_streaming_response(json: &serde_json::Value) -> Result<String, AppError> {
    // A completed response's `parts[]` are whole blocks, not token deltas, and
    // some providers omit the separator between them — so the repair applies here.
    extract_joined_text(json, PartJoinMode::RepairWordBoundaries).ok_or(AppError::ApiResponseMalformed)
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
#[path = "gemini_client_tests.rs"]
mod gemini_client_tests;

#[cfg(test)]
mod mark_boundary_tests {
    use super::should_insert_space;
    #[test]
    fn a_closing_mark_is_a_sentence_boundary_for_the_next_fragment() {
        assert!(should_insert_space("I compared them.»", "Later I shared it"));
        assert!(should_insert_space("I «compared them»", "and shared it"));
        assert!(!should_insert_space("I «compared them»", ", then shared it"));
    }
}
