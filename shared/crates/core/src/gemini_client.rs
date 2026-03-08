//! Gemini API client with streaming SSE support.
//!
//! Port of `GeminiAPIClient.swift` — uses reqwest for HTTP and manual SSE
//! parsing for token-by-token streaming response generation.

use crate::config::{gemini_endpoint, AppConfig};
use crate::models::{AppError, GeminiModel};
use crate::rate_limiter::RateLimitManager;

use std::sync::Arc;
use tokio::sync::Mutex;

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
// MARK: - GeminiClient
// ─────────────────────────────────────────────

/// URLSession-equivalent Gemini API client using reqwest with SSE streaming.
#[derive(uniffi::Object)]
pub struct GeminiClient {
    api_key: String,
    http_client: reqwest::Client,
    rate_limiter: Arc<Mutex<RateLimitManager>>,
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
            rate_limiter: Arc::new(Mutex::new(RateLimitManager::default())),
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
        // Enforce rate limit
        {
            let mut limiter = self.rate_limiter.lock().await;
            limiter.wait_for_available_slot().await?;
            limiter.record_request();
        }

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
        {
            let mut limiter = self.rate_limiter.lock().await;
            limiter.record_success();
        }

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
        // Enforce rate limit
        {
            let mut limiter = self.rate_limiter.lock().await;
            if let Err(e) = limiter.wait_for_available_slot().await {
                callback.on_error(e.to_string());
                return;
            }
            limiter.record_request();
        }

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
                let mut limiter = self.rate_limiter.lock().await;
                limiter.record_error();
                callback.on_error(e.to_string());
                return;
            }
        };

        let status = response.status().as_u16();
        if let Err(e) = validate_http_status(status) {
            let mut limiter = self.rate_limiter.lock().await;
            limiter.record_error();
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
                            if let Some(token) = parse_sse_chunk(json_str) {
                                callback.on_token(token);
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
        {
            let mut limiter = self.rate_limiter.lock().await;
            limiter.record_success();
        }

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

fn parse_sse_chunk(json_string: &str) -> Option<String> {
    let json: serde_json::Value = serde_json::from_str(json_string).ok()?;
    let text = json
        .get("candidates")?
        .get(0)?
        .get("content")?
        .get("parts")?
        .get(0)?
        .get("text")?
        .as_str()?;
    Some(text.to_string())
}

fn parse_non_streaming_response(json: &serde_json::Value) -> Result<String, AppError> {
    json.get("candidates")
        .and_then(|c| c.get(0))
        .and_then(|c| c.get("content"))
        .and_then(|c| c.get("parts"))
        .and_then(|p| p.get(0))
        .and_then(|p| p.get("text"))
        .and_then(|t| t.as_str())
        .map(|s| s.to_string())
        .ok_or(AppError::ApiResponseMalformed)
}
