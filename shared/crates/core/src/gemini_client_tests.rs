use super::*;

const ALL_MODELS: [GeminiModel; 6] = [
    GeminiModel::Gemini25Flash,
    GeminiModel::Gemini25Pro,
    GeminiModel::Gemini2Flash,
    GeminiModel::Gemini25FlashLite,
    GeminiModel::Gemini3Flash,
    GeminiModel::Gemini3Pro,
];

#[test]
fn test_set_api_key_rotates_the_live_client_credential() {
    let client = GeminiClient::new("old-key".to_string());
    assert_eq!(client.current_api_key(), "old-key");

    client.set_api_key("new-key".to_string());
    assert_eq!(client.current_api_key(), "new-key");
}

#[test]
fn test_request_body_uses_enforced_safety_thresholds() {
    let body = build_request_body("prompt", "system", 0.4);
    let settings = body["safetySettings"].as_array().unwrap();
    assert_eq!(settings.len(), 4);
    assert!(settings
        .iter()
        .all(|setting| { setting["threshold"] == "BLOCK_MEDIUM_AND_ABOVE" }));
}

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
    assert_eq!(request_compatible_model(Gemini3Pro), Gemini25Flash);
    // Flash-tier models pass through unchanged.
    for m in [Gemini25Flash, Gemini2Flash, Gemini25FlashLite] {
        assert_eq!(request_compatible_model(m), m);
    }
    assert_eq!(request_compatible_model(Gemini25Pro), Gemini25Flash);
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
    assert!(!should_fallback_after_http_error(
        err(404),
        GeminiModel::Gemini25FlashLite
    ));
    assert!(!should_fallback_after_http_error(
        err(0),
        GeminiModel::Gemini25FlashLite
    ));
}

#[test]
fn test_should_fallback_after_http_error_404() {
    let err = AppError::RequestFailed {
        status_code: 404,
        body: String::new(),
    };
    // 404 falls back whenever a distinct fallback exists. With FALLBACK =
    // Gemini25FlashLite, every model EXCEPT FlashLite has a distinct target.
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini25Pro
    ));
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini3Pro
    ));
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini3Flash
    ));
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini25Flash
    ));
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini2Flash
    ));
    // FlashLite's fallback == itself → no distinct target → false.
    assert!(!should_fallback_after_http_error(
        err,
        GeminiModel::Gemini25FlashLite
    ));
}

#[test]
fn test_should_fallback_after_http_error_status_zero() {
    let err = AppError::RequestFailed {
        status_code: 0,
        body: String::new(),
    };
    // Listed models (25flash/2flash/25pro/3flash/3pro), all with distinct
    // fallbacks now, fall back on synthetic status 0.
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini25Flash
    ));
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini2Flash
    ));
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini25Pro
    ));
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini3Flash
    ));
    assert!(should_fallback_after_http_error(
        err.clone(),
        GeminiModel::Gemini3Pro
    ));
    // FlashLite: not in the status==0 list AND fallback == self → false.
    assert!(!should_fallback_after_http_error(
        err,
        GeminiModel::Gemini25FlashLite
    ));
}

#[test]
fn test_should_fallback_after_http_error_other_status() {
    // A non-404, non-0 status with a distinct fallback still returns false.
    let err = AppError::RequestFailed {
        status_code: 500,
        body: String::new(),
    };
    assert!(!should_fallback_after_http_error(
        err,
        GeminiModel::Gemini25Pro
    ));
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
    assert_eq!(chunk.text, "Hello, world!");
    assert_eq!(chunk.usage, None);
}

/// Streamed parts are model tokens and must be concatenated exactly.
///
/// These three tests previously asserted the opposite — that `parse_sse_chunk`
/// inserts a separator between letter-adjacent parts. That rule cannot tell
/// "The" + "most" (two words) from "bigge" + "st" (one word split by the
/// tokenizer), and in a live session it chose wrong constantly, delivering
///
///     "The bigge st risk is scope cr eep — if we kee p addi ng features"
///
/// to the answer panel. Word-boundary repair now applies only to a completed
/// response's `parts[]`, where the fragments really are whole blocks — see
/// `PartJoinMode` and `test_non_streaming_response_repairs_word_boundary`.
#[test]
fn test_parse_sse_chunk_never_splits_a_word() {
    let json = r#"{"candidates":[{"content":{"parts":[{"text":"bigge"},{"text":"st"},{"text":" risk"}]}}]}"#;
    let chunk = parse_sse_chunk(json).unwrap();
    assert_eq!(chunk.text, "biggest risk");
}

#[test]
fn test_parse_sse_chunk_concatenates_verbatim() {
    let json = r#"{"candidates":[{"content":{"parts":[{"text":"The"},{"text":"most important thing is reliability."}]}}]}"#;
    let chunk = parse_sse_chunk(json).unwrap();
    assert_eq!(chunk.text, "Themost important thing is reliability.");
}

#[test]
fn test_parse_sse_chunk_preserves_provider_spacing() {
    let json = r#"{"candidates":[{"content":{"parts":[{"text":"-"},{"text":" First point"}]}}]}"#;
    let chunk = parse_sse_chunk(json).unwrap();
    assert_eq!(chunk.text, "- First point");
}

#[test]
fn test_parse_sse_chunk_skips_non_text_parts() {
    let json =
        r#"{"candidates":[{"content":{"parts":[{"text":"a"},{"foo":"bar"},{"text":"b"}]}}]}"#;
    let chunk = parse_sse_chunk(json).unwrap();
    assert_eq!(chunk.text, "ab");
}

/// The repair still applies where the fragments are genuinely whole blocks.
#[test]
fn test_non_streaming_response_repairs_word_boundary() {
    let json: serde_json::Value = serde_json::from_str(
        r#"{"candidates":[{"content":{"parts":[{"text":"The"},{"text":"most important thing is reliability."}]}}]}"#,
    )
    .unwrap();
    assert_eq!(
        parse_non_streaming_response(&json).unwrap(),
        "The most important thing is reliability."
    );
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
    let json =
        r#"{"usageMetadata":{"promptTokenCount":5,"candidatesTokenCount":7,"totalTokenCount":12}}"#;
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
