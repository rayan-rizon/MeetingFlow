//! Quality-retry decisions — model selection, token budget, temperature, and
//! prompt hints for the automated local recovery pipeline. Port of the pure
//! parts of `ResponseQualityRetryCoordinator.swift`; the API call, acceptance
//! flow, and logging stay platform-side (acceptance checks already delegate to
//! the shared quality validator).

use crate::adaptive_response_policy::AdaptiveResponsePolicy;
use crate::config::AppConfig;
use crate::models::{ConversationTurn, GeminiModel, QuestionCategory};
use crate::response_streaming_budget::live_token_budget;

/// Retry flags mirroring the Swift `ResponseQualityRetryRequest` toggles.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct QualityRetryFlags {
    pub force_relevance: bool,
    pub force_plain_language: bool,
    pub force_text_cleanup: bool,
    pub force_continuation: bool,
}

/// Model to use for the quality retry.
#[uniffi::export]
pub fn quality_retry_model(primary_model: GeminiModel) -> GeminiModel {
    match primary_model {
        GeminiModel::Gemini25FlashLite | GeminiModel::Gemini25Pro | GeminiModel::Gemini3Pro => {
            GeminiModel::Gemini25Flash
        }
        _ => AppConfig::FALLBACK_GEMINI_MODEL,
    }
}

/// Token budget for the retry: 70% of the live budget, floored at 96.
#[uniffi::export]
pub fn quality_retry_token_budget(
    primary_model: GeminiModel,
    policy: AdaptiveResponsePolicy,
    category: QuestionCategory,
) -> u32 {
    let live_budget = live_token_budget(primary_model, policy, category);
    ((f64::from(live_budget) * 0.7) as u32).max(96)
}

/// Slightly raised retry temperature, capped at 1.0.
#[uniffi::export]
pub fn quality_retry_temperature(base_temperature: f64) -> f64 {
    (base_temperature + 0.05).min(1.0)
}

/// Retry prompt: original prompt plus corrective hints for the failed checks.
#[uniffi::export]
pub fn build_quality_retry_prompt(
    prompt: String,
    turn: ConversationTurn,
    flags: QualityRetryFlags,
) -> String {
    format!(
        "{prompt}\n\n(Directly answer the question with a complete response and finish your final sentence. Avoid truncation or dangling endings.{}{}{}{}{})",
        language_hint(&turn),
        relevance_hint(flags),
        plain_language_hint(flags),
        text_cleanup_hint(flags),
        continuation_hint(flags),
    )
}

fn language_hint(turn: &ConversationTurn) -> String {
    if turn.detected_language == "en" {
        String::new()
    } else {
        format!(" Respond in the language with code: {}.", turn.detected_language)
    }
}

fn relevance_hint(flags: QualityRetryFlags) -> &'static str {
    if flags.force_relevance {
        " Include at least two concrete details from the question. Do not give generic encouragement or meta-commentary."
    } else {
        ""
    }
}

fn plain_language_hint(flags: QualityRetryFlags) -> &'static str {
    if flags.force_plain_language {
        " For this client-facing answer, use plain everyday language, keep the opening client-oriented, and avoid named infrastructure or unexplained technical jargon unless the client asked for it. Do not mention Kafka, Kubernetes, Redis, Cassandra, GraphQL, microservices, event-driven, latency, throughput, sharding, CQRS, saga, distributed tracing, gRPC, Terraform, Helm, or Istio unless the client used that exact word."
    } else {
        ""
    }
}

fn text_cleanup_hint(flags: QualityRetryFlags) -> &'static str {
    if flags.force_text_cleanup {
        " Ensure every sentence has clean readable spacing. Do not merge words together, and keep bullets or short lines properly spaced."
    } else {
        ""
    }
}

fn continuation_hint(flags: QualityRetryFlags) -> &'static str {
    if flags.force_continuation {
        " This is a short follow-up. Continue from the immediately prior answer and add one concrete missing detail rather than asking for clarification."
    } else {
        ""
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::adaptive_response_policy::resolve_adaptive_policy;
    use crate::models::{SpeakerLabel, UserProfile, UtteranceIntent};

    fn flags() -> QualityRetryFlags {
        QualityRetryFlags {
            force_relevance: false,
            force_plain_language: false,
            force_text_cleanup: false,
            force_continuation: false,
        }
    }

    fn turn(language: &str) -> ConversationTurn {
        let mut t = ConversationTurn::new(
            SpeakerLabel::Interviewer,
            "how would you design the caching layer for the search service".to_string(),
            0.9,
        );
        t.utterance_intent = UtteranceIntent::Question;
        t.detected_language = language.to_string();
        t
    }

    #[test]
    fn retry_model_selection() {
        assert_eq!(quality_retry_model(GeminiModel::Gemini25Pro), GeminiModel::Gemini25Flash);
        assert_eq!(quality_retry_model(GeminiModel::Gemini25FlashLite), GeminiModel::Gemini25Flash);
        assert_eq!(
            quality_retry_model(GeminiModel::Gemini25Flash),
            AppConfig::FALLBACK_GEMINI_MODEL
        );
    }

    #[test]
    fn retry_budget_is_seventy_percent_with_floor() {
        let policy = resolve_adaptive_policy(turn("en"), UserProfile::default(), "en".to_string());
        let live = live_token_budget(GeminiModel::Gemini25Flash, policy.clone(), QuestionCategory::Technical);
        let retry = quality_retry_token_budget(GeminiModel::Gemini25Flash, policy, QuestionCategory::Technical);
        assert_eq!(retry, ((f64::from(live) * 0.7) as u32).max(96));
    }

    #[test]
    fn retry_temperature_is_capped() {
        assert!((quality_retry_temperature(0.4) - 0.45).abs() < 1e-9);
        assert!((quality_retry_temperature(0.99) - 1.0).abs() < 1e-9);
    }

    #[test]
    fn prompt_includes_base_directive_and_selected_hints() {
        let prompt = build_quality_retry_prompt(
            "Original prompt".to_string(),
            turn("en"),
            QualityRetryFlags {
                force_relevance: true,
                force_text_cleanup: true,
                ..flags()
            },
        );
        assert!(prompt.starts_with("Original prompt"));
        assert!(prompt.contains("finish your final sentence"));
        assert!(prompt.contains("two concrete details"));
        assert!(prompt.contains("clean readable spacing"));
        assert!(!prompt.contains("client-facing"));
        assert!(!prompt.contains("Respond in the language"));
    }

    #[test]
    fn non_english_turn_adds_language_hint() {
        let prompt = build_quality_retry_prompt("P".to_string(), turn("ja"), flags());
        assert!(prompt.contains("Respond in the language with code: ja."));
    }
}
