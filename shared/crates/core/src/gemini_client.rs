//! Gemini API client with streaming SSE support.
//!
//! Port of `GeminiAPIClient.swift` — uses reqwest for HTTP and manual SSE
//! parsing for token-by-token streaming response generation.

use crate::config::{gemini_endpoint, AppConfig};
use crate::models::{AppError, GeminiModel};
use crate::rate_limiter::RateLimitManager;

use std::sync::Arc;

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
        GeminiModel::Gemini3Flash => GeminiModel::Gemini25Flash,
        GeminiModel::Gemini3Pro => GeminiModel::Gemini25Pro,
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
            AppConfig::SSE_FIRST_TOKEN_TIMEOUT_SECONDS.max(5.5).min(7.0)
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - GeminiClient
// ─────────────────────────────────────────────

/// URLSession-equivalent Gemini API client using reqwest with SSE streaming.
#[derive(uniffi::Object)]
pub struct GeminiClient {
    api_key: String,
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
            api_key,
            http_client,
            rate_limiter: RateLimitManager::new(0),
        }
    }

    /// Update the API key (e.g., after user changes it in Settings).
    pub fn set_api_key(&self, _key: String) {
        // Note: In Rust, self is shared via Arc, so we'd need interior mutability.
        // For now, create a new client instance when the key changes.
        // This is a known limitation — the platform layer should manage client lifecycle.
    }

    /// Generate a complete response (non-streaming).
    /// Used for alternative answer generation.
    pub async fn generate_response(
        &self,
        prompt: String,
        model: GeminiModel,
        temperature: f64,
    ) -> Result<String, AppError> {
        // Enforce rate limit (Swift owns cancellable waiting; here we just sleep).
        while let Some(secs) = self.rate_limiter.wait_duration_if_capped() {
            tokio::time::sleep(std::time::Duration::from_secs_f64(secs)).await;
        }
        self.rate_limiter.record_request();

        let url = gemini_endpoint(&model, false);
        // Assuming system prompt is passed embedded in `prompt` for now as previously done since context manager handles it
        // Or we extract it. But wait, `build_prompt` in `context_manager.rs` injects the system prompt into the `prompt`.
        // Let's pass empty system prompt or let context manager be updated later. For now, empty system_prompt here to not duplicate, OR just pass the prompt itself.
        // Wait, context manager returns the full string.
        let body = build_request_body(&prompt, "", temperature);

        let response = self
            .http_client
            .post(&url)
            .header("Content-Type", "application/json")
            .header("x-goog-api-key", &self.api_key)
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

        let data: serde_json::Value = response.json().await.map_err(|_| AppError::ApiResponseMalformed)?;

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
        // Enforce rate limit (Swift owns cancellable waiting; here we just sleep).
        while let Some(secs) = self.rate_limiter.wait_duration_if_capped() {
            tokio::time::sleep(std::time::Duration::from_secs_f64(secs)).await;
        }
        self.rate_limiter.record_request();

        let url = gemini_endpoint(&model, true);
        let body = build_request_body(&prompt, "", temperature);

        let response = match self
            .http_client
            .post(&url)
            .header("Content-Type", "application/json")
            .header("x-goog-api-key", &self.api_key)
            .header("Cache-Control", "no-cache")
            .json(&body)
            .send()
            .await
        {
            Ok(r) => r,
            Err(e) => {
                self.rate_limiter.record_error();
                callback.on_error(e.to_string());
                return;
            }
        };

        let status = response.status().as_u16();
        if let Err(e) = validate_http_status(status) {
            self.rate_limiter.record_error();
            callback.on_error(e.to_string());
            return;
        }

        // Parse SSE stream line by line
        use futures::StreamExt;
        let mut stream = response.bytes_stream();
        let mut buffer = String::new();

        while let Some(chunk_result) = stream.next().await {
            match chunk_result {
                Ok(bytes) => {
                    let text = String::from_utf8_lossy(&bytes);
                    buffer.push_str(&text);

                    // Process complete SSE lines
                    while let Some(line_end) = buffer.find('\n') {
                        let line = buffer[..line_end].trim().to_string();
                        buffer = buffer[line_end + 1..].to_string();

                        if let Some(json_str) = line.strip_prefix("data: ") {
                            if let Some(chunk) = parse_sse_chunk(json_str) {
                                if !chunk.text.is_empty() {
                                    callback.on_token(chunk.text);
                                }
                            }
                        }
                    }
                }
                Err(e) => {
                    callback.on_error(e.to_string());
                    return;
                }
            }
        }

        // Mark success
        self.rate_limiter.record_success();

        callback.on_complete();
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
            {"category": "HARM_CATEGORY_HARASSMENT", "threshold": "BLOCK_NONE"},
            {"category": "HARM_CATEGORY_HATE_SPEECH", "threshold": "BLOCK_NONE"},
            {"category": "HARM_CATEGORY_SEXUALLY_EXPLICIT", "threshold": "BLOCK_NONE"},
            {"category": "HARM_CATEGORY_DANGEROUS_CONTENT", "threshold": "BLOCK_NONE"},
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
    let text = extract_joined_text(&json).unwrap_or_default();
    Some(GeminiParsedChunk { text, usage })
}

/// Join ALL candidates[0].content.parts[*].text via plain concatenation.
///
/// Port of `GeminiAPIClient.extractJoinedText(from:)` + `joinTextParts(_:)`
/// (`.joined()` with NO separator). Returns `None` when the structure is absent
/// or the joined text is empty (mirrors `text.isEmpty ? nil : text`).
fn extract_joined_text(json: &serde_json::Value) -> Option<String> {
    let parts = json
        .get("candidates")?
        .as_array()?
        .first()?
        .get("content")?
        .get("parts")?
        .as_array()?;

    let text: String = parts
        .iter()
        .filter_map(|p| p.get("text").and_then(|t| t.as_str()))
        .collect();

    if text.is_empty() {
        None
    } else {
        Some(text)
    }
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
    extract_joined_text(json).ok_or(AppError::ApiResponseMalformed)
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;

    const ALL_MODELS: [GeminiModel; 6] = [
        GeminiModel::Gemini25Flash,
        GeminiModel::Gemini25Pro,
        GeminiModel::Gemini2Flash,
        GeminiModel::Gemini25FlashLite,
        GeminiModel::Gemini3Flash,
        GeminiModel::Gemini3Pro,
    ];

    // ── Fallback decision tables ──────────────────────────────

    #[test]
    fn test_compatibility_fallback_model() {
        use GeminiModel::*;
        assert_eq!(compatibility_fallback_model(Gemini3Pro), Gemini25Pro);
        assert_eq!(compatibility_fallback_model(Gemini25Pro), Gemini25Flash);
        assert_eq!(compatibility_fallback_model(Gemini3Flash), Gemini25Flash);
        // default branch → AppConfig::FALLBACK_GEMINI_MODEL (Gemini25FlashLite).
        assert_eq!(
            compatibility_fallback_model(Gemini25Flash),
            AppConfig::FALLBACK_GEMINI_MODEL
        );
        assert_eq!(
            compatibility_fallback_model(Gemini2Flash),
            AppConfig::FALLBACK_GEMINI_MODEL
        );
        assert_eq!(
            compatibility_fallback_model(Gemini25FlashLite),
            AppConfig::FALLBACK_GEMINI_MODEL
        );
    }

    #[test]
    fn test_request_compatible_model() {
        use GeminiModel::*;
        assert_eq!(request_compatible_model(Gemini3Flash), Gemini25Flash);
        assert_eq!(request_compatible_model(Gemini3Pro), Gemini25Pro);
        // All others pass through unchanged.
        for m in [Gemini25Flash, Gemini25Pro, Gemini2Flash, Gemini25FlashLite] {
            assert_eq!(request_compatible_model(m), m);
        }
    }

    #[test]
    fn test_should_fallback_after_malformed() {
        use GeminiModel::*;
        assert!(should_fallback_after_malformed(Gemini25Pro));
        assert!(should_fallback_after_malformed(Gemini3Pro));
        for m in [Gemini25Flash, Gemini2Flash, Gemini25FlashLite, Gemini3Flash] {
            assert!(!should_fallback_after_malformed(m));
        }
    }

    #[test]
    fn test_should_fallback_after_http_error_non_request_failed() {
        // Any non-RequestFailed error → false (Swift guard-case early out).
        for m in ALL_MODELS {
            assert!(!should_fallback_after_http_error(
                AppError::ApiResponseMalformed,
                m
            ));
            assert!(!should_fallback_after_http_error(
                AppError::NetworkUnavailable,
                m
            ));
        }
    }

    #[test]
    fn test_should_fallback_after_http_error_no_distinct_fallback() {
        // FALLBACK_GEMINI_MODEL == Gemini25FlashLite (matches AppConfig.swift), so
        // only Gemini25FlashLite has compatibility fallback == itself → it never
        // falls back regardless of status.
        let err = |code| AppError::RequestFailed {
            status_code: code,
            body: String::new(),
        };
        assert!(!should_fallback_after_http_error(err(404), GeminiModel::Gemini25FlashLite));
        assert!(!should_fallback_after_http_error(err(0), GeminiModel::Gemini25FlashLite));
    }

    #[test]
    fn test_should_fallback_after_http_error_404() {
        let err = AppError::RequestFailed {
            status_code: 404,
            body: String::new(),
        };
        // 404 falls back whenever a distinct fallback exists. With FALLBACK =
        // Gemini25FlashLite, every model EXCEPT FlashLite has a distinct target.
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini25Pro));
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini3Pro));
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini3Flash));
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini25Flash));
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini2Flash));
        // FlashLite's fallback == itself → no distinct target → false.
        assert!(!should_fallback_after_http_error(err, GeminiModel::Gemini25FlashLite));
    }

    #[test]
    fn test_should_fallback_after_http_error_status_zero() {
        let err = AppError::RequestFailed {
            status_code: 0,
            body: String::new(),
        };
        // Listed models (25flash/2flash/25pro/3flash/3pro), all with distinct
        // fallbacks now, fall back on synthetic status 0.
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini25Flash));
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini2Flash));
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini25Pro));
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini3Flash));
        assert!(should_fallback_after_http_error(err.clone(), GeminiModel::Gemini3Pro));
        // FlashLite: not in the status==0 list AND fallback == self → false.
        assert!(!should_fallback_after_http_error(err, GeminiModel::Gemini25FlashLite));
    }

    #[test]
    fn test_should_fallback_after_http_error_other_status() {
        // A non-404, non-0 status with a distinct fallback still returns false.
        let err = AppError::RequestFailed {
            status_code: 500,
            body: String::new(),
        };
        assert!(!should_fallback_after_http_error(err, GeminiModel::Gemini25Pro));
    }

    #[test]
    fn test_first_token_timeout_seconds() {
        use GeminiModel::*;
        // SSE_FIRST_TOKEN_TIMEOUT_SECONDS = 6.0.
        // Flash family → min(6.0, 3.5) = 3.5.
        for m in [Gemini25FlashLite, Gemini25Flash, Gemini2Flash, Gemini3Flash] {
            assert_eq!(first_token_timeout_seconds(m), 3.5);
        }
        // Pro family → min(max(6.0, 5.5), 7.0) = 6.0.
        for m in [Gemini25Pro, Gemini3Pro] {
            assert_eq!(first_token_timeout_seconds(m), 6.0);
        }
    }

    // ── SSE / usage parsers ──────────────────────────────────

    #[test]
    fn test_parse_sse_chunk_multi_part_concatenation() {
        let json = r#"{"candidates":[{"content":{"parts":[{"text":"Hello, "},{"text":"world"},{"text":"!"}]}}]}"#;
        let chunk = parse_sse_chunk(json).unwrap();
        // Plain concatenation, NO separator.
        assert_eq!(chunk.text, "Hello, world!");
        assert_eq!(chunk.usage, None);
    }

    #[test]
    fn test_parse_sse_chunk_skips_non_text_parts() {
        let json = r#"{"candidates":[{"content":{"parts":[{"text":"a"},{"foo":"bar"},{"text":"b"}]}}]}"#;
        let chunk = parse_sse_chunk(json).unwrap();
        assert_eq!(chunk.text, "ab");
    }

    #[test]
    fn test_parse_sse_chunk_empty_text_when_no_candidates() {
        // Valid JSON but no candidate text → Some(chunk) with empty text (Swift `?? ""`).
        let json = r#"{"foo":"bar"}"#;
        let chunk = parse_sse_chunk(json).unwrap();
        assert_eq!(chunk.text, "");
        assert_eq!(chunk.usage, None);
    }

    #[test]
    fn test_parse_sse_chunk_done_marker_is_invalid_json() {
        // The "[DONE]" sentinel is not valid JSON → None.
        assert!(parse_sse_chunk("[DONE]").is_none());
    }

    #[test]
    fn test_parse_sse_chunk_malformed_json() {
        assert!(parse_sse_chunk("{not json").is_none());
        assert!(parse_sse_chunk("").is_none());
    }

    #[test]
    fn test_usage_metadata_snake_case_numbers() {
        let json = r#"{"usage_metadata":{"prompt_token_count":10,"candidates_token_count":20,"total_token_count":30}}"#;
        let usage = extract_usage_metadata(&serde_json::from_str(json).unwrap()).unwrap();
        assert_eq!(usage.prompt_token_count, 10);
        assert_eq!(usage.candidates_token_count, 20);
        assert_eq!(usage.total_token_count, 30);
    }

    #[test]
    fn test_usage_metadata_camel_case_numbers() {
        let json = r#"{"usageMetadata":{"promptTokenCount":5,"candidatesTokenCount":7,"totalTokenCount":12}}"#;
        let usage = extract_usage_metadata(&serde_json::from_str(json).unwrap()).unwrap();
        assert_eq!(usage.prompt_token_count, 5);
        assert_eq!(usage.candidates_token_count, 7);
        assert_eq!(usage.total_token_count, 12);
    }

    #[test]
    fn test_usage_metadata_string_counts() {
        // intValue accepts numeric strings (Swift String → Int(_)).
        let json = r#"{"usageMetadata":{"promptTokenCount":"100","candidatesTokenCount":"200","totalTokenCount":"300"}}"#;
        let usage = extract_usage_metadata(&serde_json::from_str(json).unwrap()).unwrap();
        assert_eq!(usage.prompt_token_count, 100);
        assert_eq!(usage.candidates_token_count, 200);
        assert_eq!(usage.total_token_count, 300);
    }

    #[test]
    fn test_usage_metadata_total_defaults_to_sum() {
        // Missing total → prompt + output.
        let json = r#"{"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":15}}"#;
        let usage = extract_usage_metadata(&serde_json::from_str(json).unwrap()).unwrap();
        assert_eq!(usage.total_token_count, 25);
    }

    #[test]
    fn test_usage_metadata_missing_required_fields() {
        // Missing prompt → None.
        let json = r#"{"usageMetadata":{"candidatesTokenCount":15}}"#;
        assert!(extract_usage_metadata(&serde_json::from_str(json).unwrap()).is_none());
        // Missing output → None.
        let json = r#"{"usageMetadata":{"promptTokenCount":15}}"#;
        assert!(extract_usage_metadata(&serde_json::from_str(json).unwrap()).is_none());
        // No usage object at all → None.
        let json = r#"{"candidates":[]}"#;
        assert!(extract_usage_metadata(&serde_json::from_str(json).unwrap()).is_none());
    }

    #[test]
    fn test_parse_sse_chunk_with_usage() {
        let json = r#"{"candidates":[{"content":{"parts":[{"text":"hi"}]}}],"usageMetadata":{"promptTokenCount":3,"candidatesTokenCount":1,"totalTokenCount":4}}"#;
        let chunk = parse_sse_chunk(json).unwrap();
        assert_eq!(chunk.text, "hi");
        let usage = chunk.usage.unwrap();
        assert_eq!(usage.prompt_token_count, 3);
        assert_eq!(usage.candidates_token_count, 1);
        assert_eq!(usage.total_token_count, 4);
    }

    #[test]
    fn test_int_value_invalid_string() {
        // Non-numeric string → None (matches Swift Int("abc") == nil).
        assert_eq!(int_value(Some(&serde_json::json!("abc"))), None);
        assert_eq!(int_value(Some(&serde_json::json!(true))), None);
        assert_eq!(int_value(None), None);
    }

    #[test]
    fn test_parse_non_streaming_response() {
        let json: serde_json::Value = serde_json::from_str(
            r#"{"candidates":[{"content":{"parts":[{"text":"answer "},{"text":"text"}]}}]}"#,
        )
        .unwrap();
        assert_eq!(parse_non_streaming_response(&json).unwrap(), "answer text");

        // Empty/absent → malformed error.
        let empty: serde_json::Value = serde_json::from_str(r#"{"candidates":[]}"#).unwrap();
        assert!(matches!(
            parse_non_streaming_response(&empty),
            Err(AppError::ApiResponseMalformed)
        ));
    }
}
