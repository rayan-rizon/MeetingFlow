use super::*;

const ALL_MODELS: [GeminiModel; 6] = [
    GeminiModel::Gpt6Luna,
    GeminiModel::DeepSeekV4Flash,
    GeminiModel::ClaudeHaiku55,
    GeminiModel::DeepSeekV41Flash,
    GeminiModel::Glm53Flash,
    GeminiModel::ClaudeSonnet55,
];

fn http(code: i32) -> AppError {
    AppError::RequestFailed {
        status_code: code,
        body: String::new(),
    }
}

// ── Fallback decision tables ──────────────────────────────

#[test]
fn test_each_model_falls_back_to_the_other_provider() {
    assert_eq!(
        compatibility_fallback_model(GeminiModel::Gpt6Luna),
        GeminiModel::DeepSeekV4Flash
    );
    assert_eq!(
        compatibility_fallback_model(GeminiModel::DeepSeekV4Flash),
        GeminiModel::Gpt6Luna
    );
    assert_eq!(AppConfig::PRIMARY_GEMINI_MODEL, GeminiModel::Gpt6Luna);
    assert_eq!(
        compatibility_fallback_model(AppConfig::PRIMARY_GEMINI_MODEL),
        AppConfig::FALLBACK_GEMINI_MODEL
    );
}

#[test]
fn test_selectable_models_fall_back_to_gpt6_luna() {
    for model in [
        GeminiModel::ClaudeHaiku55,
        GeminiModel::DeepSeekV41Flash,
        GeminiModel::Glm53Flash,
    ] {
        assert_eq!(compatibility_fallback_model(model), GeminiModel::Gpt6Luna);
        assert!(should_fallback_after_http_error(http(503), model));
    }
}

#[test]
fn test_sonnet_falls_back_to_haiku_which_is_strong_at_code() {
    assert_eq!(
        compatibility_fallback_model(GeminiModel::ClaudeSonnet55),
        GeminiModel::ClaudeHaiku55
    );
    assert!(should_fallback_after_http_error(http(503), GeminiModel::ClaudeSonnet55));
}

#[test]
fn test_only_sonnet_is_premium() {
    assert!(GeminiModel::ClaudeSonnet55.is_premium());
    for model in [
        GeminiModel::Gpt6Luna,
        GeminiModel::DeepSeekV4Flash,
        GeminiModel::ClaudeHaiku55,
        GeminiModel::DeepSeekV41Flash,
        GeminiModel::Glm53Flash,
    ] {
        assert!(!model.is_premium());
    }
    assert_eq!(GeminiModel::ClaudeSonnet55.api_name(), "anthropic/claude-sonnet-5.5");
    assert_eq!(GeminiModel::ClaudeHaiku55.api_name(), "anthropic/claude-haiku-5.5");
    assert_eq!(GeminiModel::DeepSeekV41Flash.api_name(), "deepseek/deepseek-v4.1-flash");
    assert_eq!(GeminiModel::Glm53Flash.api_name(), "z-ai/glm-5.3-flash");
}

#[test]
fn test_request_compatible_model_is_identity() {
    for m in ALL_MODELS {
        assert_eq!(request_compatible_model(m), m);
    }
}

#[test]
fn test_malformed_replies_always_retry_on_the_other_provider() {
    for m in ALL_MODELS {
        assert!(should_fallback_after_malformed(m));
    }
}

#[test]
fn test_should_fallback_after_http_error_non_request_failed() {
    for m in ALL_MODELS {
        assert!(!should_fallback_after_http_error(AppError::ApiResponseMalformed, m));
        assert!(!should_fallback_after_http_error(AppError::NetworkUnavailable, m));
    }
}

#[test]
fn test_provider_failures_fall_back_but_plan_errors_do_not() {
    for m in ALL_MODELS {
        for code in [0, 404, 502, 503, 504] {
            assert!(should_fallback_after_http_error(http(code), m), "{code} {m:?}");
        }
        // The user's plan, credits, rate limit or request — the other model
        // would refuse it identically.
        for code in [400, 401, 402, 403, 413, 429, 500] {
            assert!(!should_fallback_after_http_error(http(code), m), "{code} {m:?}");
        }
    }
}

#[test]
fn test_first_token_timeout_seconds() {
    // SSE_FIRST_TOKEN_TIMEOUT_SECONDS = 6.0.
    assert_eq!(first_token_timeout_seconds(GeminiModel::Gpt6Luna), 4.0);
    assert_eq!(first_token_timeout_seconds(GeminiModel::DeepSeekV4Flash), 3.5);
    assert_eq!(first_token_timeout_seconds(GeminiModel::ClaudeSonnet55), 6.0);
}

#[test]
fn test_model_metadata_names_the_openrouter_slugs() {
    assert_eq!(GeminiModel::Gpt6Luna.api_name(), "openai/gpt-6-luna");
    assert_eq!(
        GeminiModel::DeepSeekV4Flash.api_name(),
        "deepseek/deepseek-v4-flash-0731"
    );
}

// ── SSE parsing ───────────────────────────────────────────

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
