//! Gemini API client with streaming SSE support.
//!
//! Port of `GeminiAPIClient.swift` — uses reqwest for HTTP and manual SSE
//! parsing for token-by-token streaming response generation.

use crate::config::{gemini_endpoint, AppConfig};
use crate::models::{AppError, GeminiModel};
use crate::rate_limiter::RateLimitManager;

use std::sync::{Arc, RwLock};

// ─────────────────────────────────────────────
// MARK: - Stream Callback
// ─────────────────────────────────────────────

/// Callback interface for streaming response tokens.
/// Platform layers implement this to receive tokens as they arrive.
#[uniffi::export(callback_interface)]
pub trait StreamCallback: Send + Sync {
    fn on_token(&self, token: String);
    fn on_complete(&self);
    fn on_error(&self, message: String);
}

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
}

// ─────────────────────────────────────────────
// MARK: - Fallback Decision Tables
// ─────────────────────────────────────────────
//
// Pure model→model / →Bool / →Double decisions ported byte-for-byte from the
// `nonisolated static` helpers in GeminiAPIClient.swift (~lines 673-732). The
// platform layer (Swift/C#) calls these to decide retry/fallback behavior; the
// live HTTP client stays native.

/// Compatibility fallback target when a model is unsupported by the backend.
/// Port of `GeminiAPIClient.compatibilityFallbackModel(for:)`.
#[uniffi::export]
pub fn compatibility_fallback_model(model: GeminiModel) -> GeminiModel {
    match model {
        GeminiModel::Gemini3Pro => GeminiModel::Gemini25Pro,
        GeminiModel::Gemini25Pro => GeminiModel::Gemini25Flash,
        GeminiModel::Gemini3Flash => GeminiModel::Gemini25Flash,
        _ => AppConfig::FALLBACK_GEMINI_MODEL,
    }
}

/// Map preview model IDs that the live endpoint may not yet accept to a
/// request-compatible equivalent. Port of `GeminiAPIClient.requestCompatibleModel(for:)`.
#[uniffi::export]
pub fn request_compatible_model(model: GeminiModel) -> GeminiModel {
    match model {
        // Gemini Pro is deliberately no longer a product model. Old local
        // preferences and queued retries resolve to a supported Flash request.
        GeminiModel::Gemini25Pro | GeminiModel::Gemini3Pro => GeminiModel::Gemini25Flash,
        GeminiModel::Gemini3Flash => GeminiModel::Gemini25Flash,
        _ => model,
    }
}

/// Whether a malformed-response error should trigger a compatibility fallback.
/// Port of `GeminiAPIClient.shouldFallbackAfterMalformed(for:)`.
#[uniffi::export]
pub fn should_fallback_after_malformed(model: GeminiModel) -> bool {
    matches!(model, GeminiModel::Gemini25Pro | GeminiModel::Gemini3Pro)
}

/// Whether an HTTP error should trigger a compatibility fallback.
/// Port of `GeminiAPIClient.shouldFallbackAfterHTTPError(_:model:)`.
///
/// Returns `false` for any non-`RequestFailed` error (mirrors the Swift `guard
/// case .requestFailed` early-out), and `false` when no distinct fallback model
/// exists. `404` always falls back; a synthetic `0` (stream timeout before a
/// real status) falls back only for the listed model IDs.
#[uniffi::export]
pub fn should_fallback_after_http_error(error: AppError, model: GeminiModel) -> bool {
    let status_code = match error {
        AppError::RequestFailed { status_code, .. } => status_code,
        _ => return false,
    };

    if compatibility_fallback_model(model) == model {
        return false;
    }

    if status_code == 404 {
        return true;
    }

    if status_code == 0 {
        return matches!(
            model,
            GeminiModel::Gemini25Flash
                | GeminiModel::Gemini2Flash
                | GeminiModel::Gemini25Pro
                | GeminiModel::Gemini3Flash
                | GeminiModel::Gemini3Pro
        );
    }

    false
}

/// First-token (TTFT) timeout budget for a given model, in seconds.
/// Port of `GeminiAPIClient.firstTokenTimeoutSeconds(for:)`.
#[uniffi::export]
pub fn first_token_timeout_seconds(model: GeminiModel) -> f64 {
    match model {
        GeminiModel::Gemini25FlashLite
        | GeminiModel::Gemini25Flash
        | GeminiModel::Gemini2Flash
        | GeminiModel::Gemini3Flash => AppConfig::SSE_FIRST_TOKEN_TIMEOUT_SECONDS.min(3.5),
        GeminiModel::Gemini25Pro | GeminiModel::Gemini3Pro => {
            AppConfig::SSE_FIRST_TOKEN_TIMEOUT_SECONDS.clamp(5.5, 7.0)
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - GeminiClient
// ─────────────────────────────────────────────

/// URLSession-equivalent Gemini API client using reqwest with SSE streaming.
#[derive(uniffi::Object)]
pub struct GeminiClient {
    // Settings can rotate a key while an FFI-owned client remains alive. Keep
    // the credential behind a short-lived lock and copy it before each await;
    // this makes rotation effective without holding a lock across network I/O.
    api_key: RwLock<String>,
    http_client: reqwest::Client,
    rate_limiter: Arc<RateLimitManager>,
}

#[uniffi::export]
impl GeminiClient {
    /// Create a new Gemini client with the given API key.
    #[uniffi::constructor]
    pub fn new(api_key: String) -> Self {
        let http_client = reqwest::Client::builder()
            .timeout(std::time::Duration::from_secs_f64(
                AppConfig::API_TIMEOUT_SECONDS,
            ))
            .build()
            .expect("Failed to create HTTP client");

        Self {
            api_key: RwLock::new(api_key),
            http_client,
            rate_limiter: RateLimitManager::new(0),
        }
    }

    /// Update the API key (e.g., after user changes it in Settings).
    pub fn set_api_key(&self, key: String) {
        *self
            .api_key
            .write()
            .unwrap_or_else(|poisoned| poisoned.into_inner()) = key;
    }

    /// Generate a complete response (non-streaming).
    /// Used for alternative answer generation.
    pub async fn generate_response(
        &self,
        prompt: String,
        model: GeminiModel,
        temperature: f64,
    ) -> Result<String, AppError> {
        // Check and record under one limiter lock so concurrent requests cannot
        // all observe the same free slot and then exceed the cap.
        while !self.rate_limiter.try_reserve_request() {
            let secs = self
                .rate_limiter
                .wait_duration_if_capped()
                .unwrap_or(0.05);
            tokio::time::sleep(std::time::Duration::from_secs_f64(secs)).await;
        }

        let url = gemini_endpoint(&model, false);
        // Assuming system prompt is passed embedded in `prompt` for now as previously done since context manager handles it
        // Or we extract it. But wait, `build_prompt` in `context_manager.rs` injects the system prompt into the `prompt`.
        // Let's pass empty system prompt or let context manager be updated later. For now, empty system_prompt here to not duplicate, OR just pass the prompt itself.
        // Wait, context manager returns the full string.
        let body = build_request_body(&prompt, "", temperature);

        let api_key = self.current_api_key();
        let response = self
            .http_client
            .post(&url)
            .header("Content-Type", "application/json")
            .header("x-goog-api-key", api_key)
            .json(&body)
            .send()
            .await
            .map_err(|e| {
                if e.is_timeout() {
                    AppError::Timeout {
                        after_secs: AppConfig::API_TIMEOUT_SECONDS,
                    }
                } else if e.is_connect() {
                    AppError::NetworkUnavailable
                } else {
                    AppError::RequestFailed {
                        status_code: 0,
                        body: e.to_string(),
                    }
                }
            })?;

        let status = response.status().as_u16();
        validate_http_status(status)?;

        let data: serde_json::Value = response
            .json()
            .await
            .map_err(|_| AppError::ApiResponseMalformed)?;

        // Record success
        self.rate_limiter.record_success();

        parse_non_streaming_response(&data)
    }

    /// Stream response tokens via SSE.
    /// Calls the callback's `on_token` for each token, `on_complete` when done,
    /// or `on_error` if something fails.
    pub async fn stream_response(
        &self,
        prompt: String,
        model: GeminiModel,
        temperature: f64,
        callback: Box<dyn StreamCallback>,
    ) {
        // Check and record under one limiter lock so concurrent requests cannot
        // all observe the same free slot and then exceed the cap.
        while !self.rate_limiter.try_reserve_request() {
            let secs = self
                .rate_limiter
                .wait_duration_if_capped()
                .unwrap_or(0.05);
            tokio::time::sleep(std::time::Duration::from_secs_f64(secs)).await;
        }

        let response = match self.send_stream_request(&prompt, model, temperature).await {
            Ok(response) => response,
            Err(e) => {
                self.rate_limiter.record_error();
                callback.on_error(e);
                return;
            }
        };

        let status = response.status().as_u16();
        if let Err(e) = validate_http_status(status) {
            self.rate_limiter.record_error();
            callback.on_error(e.to_string());
            return;
        }

        if let Err(message) = consume_sse_stream(response, callback.as_ref()).await {
            callback.on_error(message);
            return;
        }

        // Mark success
        self.rate_limiter.record_success();

        callback.on_complete();
    }
}

impl GeminiClient {
    fn current_api_key(&self) -> String {
        self.api_key
            .read()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .clone()
    }

    async fn send_stream_request(
        &self,
        prompt: &str,
        model: GeminiModel,
        temperature: f64,
    ) -> Result<reqwest::Response, String> {
        let url = gemini_endpoint(&model, true);
        let body = build_request_body(prompt, "", temperature);

        let api_key = self.current_api_key();
        self.http_client
            .post(&url)
            .header("Content-Type", "application/json")
            .header("x-goog-api-key", api_key)
            .header("Cache-Control", "no-cache")
            .json(&body)
            .send()
            .await
            .map_err(|e| e.to_string())
    }
}

async fn consume_sse_stream(
    response: reqwest::Response,
    callback: &dyn StreamCallback,
) -> Result<(), String> {
    use futures::StreamExt;
    let mut stream = response.bytes_stream();
    let mut buffer = String::new();

    while let Some(chunk_result) = stream.next().await {
        let bytes = chunk_result.map_err(|e| e.to_string())?;
        buffer.push_str(&String::from_utf8_lossy(&bytes));
        drain_complete_sse_lines(&mut buffer, callback);
    }

    Ok(())
}

fn drain_complete_sse_lines(buffer: &mut String, callback: &dyn StreamCallback) {
    while let Some(line_end) = buffer.find('\n') {
        let line = buffer[..line_end].trim().to_string();
        *buffer = buffer[line_end + 1..].to_string();
        emit_sse_line(&line, callback);
    }
}

fn emit_sse_line(line: &str, callback: &dyn StreamCallback) {
    let Some(json_str) = line.strip_prefix("data: ") else {
        return;
    };
    let Some(chunk) = parse_sse_chunk(json_str) else {
        return;
    };
    if !chunk.text.is_empty() {
        callback.on_token(chunk.text);
    }
}

// ─────────────────────────────────────────────
// MARK: - Request/Response Helpers
// ─────────────────────────────────────────────

fn build_request_body(prompt: &str, system_prompt: &str, temperature: f64) -> serde_json::Value {
    serde_json::json!({
        "cachedInputs": 1000,
        "systemInstruction": {
            "parts": [
                {
                    "text": system_prompt
                }
            ]
        },
        "contents": [{
            "role": "user",
            "parts": [{"text": prompt}]
        }],
        "generationConfig": {
            "maxOutputTokens": AppConfig::MAX_OUTPUT_TOKENS,
            "temperature": temperature
        },
        "safetySettings": [
            {"category": "HARM_CATEGORY_HARASSMENT", "threshold": "BLOCK_MEDIUM_AND_ABOVE"},
            {"category": "HARM_CATEGORY_HATE_SPEECH", "threshold": "BLOCK_MEDIUM_AND_ABOVE"},
            {"category": "HARM_CATEGORY_SEXUALLY_EXPLICIT", "threshold": "BLOCK_MEDIUM_AND_ABOVE"},
            {"category": "HARM_CATEGORY_DANGEROUS_CONTENT", "threshold": "BLOCK_MEDIUM_AND_ABOVE"},
        ]
    })
}

fn validate_http_status(status: u16) -> Result<(), AppError> {
    match status {
        200..=299 => Ok(()),
        400 => Err(AppError::ApiResponseMalformed),
        401 | 403 => Err(AppError::InvalidApiKey),
        429 => Err(AppError::RateLimitExceeded {
            retry_after_secs: 60.0,
            message: None,
        }),
        500..=503 => Err(AppError::ModelOverloaded),
        _ => Err(AppError::RequestFailed {
            status_code: status as i32,
            body: String::new(),
        }),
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
    Some(GeminiParsedChunk { text, usage })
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
        is_sentence_punctuation(self.last) && self.first.is_alphanumeric()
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
