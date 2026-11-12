//! Meeting Flow — Shared Core Library
//!
//! This crate contains all platform-agnostic business logic for the
//! Meeting Flow application, shared between macOS (Swift) and Windows (C#)
//! via UniFFI-generated bindings.
//!
//! # Modules
//!
//! - [`models`] — Core data types (enums, structs, errors)
//! - [`config`] — Application configuration constants
//! - [`gemini_client`] — answer-model fallback decisions and proxy SSE parsing
//! - [`context_manager`] — Conversation context and prompt building
//! - [`question_classifier`] — Regex-based question categorization
//! - [`rate_limiter`] — Token-bucket rate limiting
//! - [`vad`] — Voice activity detection (energy-based)
//! - [`event_bus`] — Typed pub/sub event system

pub mod acoustic_echo;
pub mod adaptive_model_selector;
pub mod adaptive_response_policy;
mod answer_format;
pub mod answer_preferences;
mod assumed_parts;
mod commitment_requests;
pub mod answer_diagram;
pub mod billing_catalogue;
pub mod capture_follow_up;
pub mod capture_signature;
pub mod circuit_breaker;
pub mod code_analysis;
pub mod code_verification;
pub mod config;
pub mod context_manager;
pub mod conversation_evidence;
pub mod dead_letter_queue;
pub mod event_bus;
pub mod follow_up_context;
pub mod foundation_text;
pub mod focused_answer;
pub mod answer_visual;
mod focused_answer_tasks;
mod focused_answer_validation;
pub mod output_contract;
pub mod follow_up_email;
pub mod follow_up_predictor;
pub mod gemini_client;
pub mod glance_mode;
pub mod input_device_choice;
pub mod language_detection;
pub mod level_meter;
pub mod live_facts;
pub mod live_interview_guidance;
pub mod live_answer_coaching;
pub mod meeting_detection;
pub mod meeting_export;
pub mod meeting_recap;
pub mod meeting_search;
pub mod meeting_type_normalizer;
pub mod mic_mute_policy;
pub mod models;
pub mod prefetch_prompts;
pub mod question_classifier;
pub mod reference_documents;
pub mod reply_mode;
pub mod rate_limiter;
pub mod response_alternatives;
pub mod response_analyzer;
pub mod response_cache;
pub mod response_quality;
pub mod response_refinement;
pub mod response_relevance;
pub mod response_retry;
pub mod response_sanitizer;
pub mod response_streaming_budget;
pub mod response_text_processor;
pub mod resume_parsing;
pub mod screen_insight;
pub mod speech_confidence;
pub mod speech_pace;
pub mod streaming_gap;
pub mod streaming_resampler;
pub mod stt_vocabulary;
pub mod system_prompt_cache;
pub mod transcript_draft;
pub mod transcript_post_processing;
pub mod transcript_language_policy;
pub mod turn_addressing;
pub mod turn_admission;
pub mod turn_assembly;
pub mod vad;

// Re-export key types for convenience
pub use adaptive_model_selector::NetworkQualityTier;
pub use adaptive_response_policy::{
    is_reflective_follow_up, resolve_adaptive_policy, AdaptiveResponsePolicy,
};
pub use config::AppConfig;
pub use context_manager::ContextManager;
pub use dead_letter_queue::{DeadLetterEntry, DeadLetterQueue};
pub use gemini_client::{GeminiParsedChunk, GeminiTokenUsage};
pub use glance_mode::glance_bullets;
pub use live_facts::{extract_live_facts, LiveFact, LiveFactKind};
pub use live_interview_guidance::{
    build_question_checklist, update_question_checklist, FollowUpRecoveryMode,
    FollowUpRecoverySuggestion, QuestionChecklistItem, classify_follow_up_recovery,
};
pub use models::*;
pub use question_classifier::classify_question;
pub use screen_insight::{parse_screen_insight_response, ScreenAnalysis, ScreenKind};
pub use system_prompt_cache::{select_cached_content_header, CacheHeaderEntry, SystemPromptCache};

// UniFFI scaffolding — generates the FFI glue code
uniffi::setup_scaffolding!();

#[cfg(test)]
mod live_interview_guidance_tests;

#[cfg(test)]
mod conversation_evidence_tests;

#[cfg(test)]
mod answer_contract_tests;

#[cfg(test)]
mod answer_preferences_tests;

#[cfg(test)]
mod prompt_rules_tests;

#[cfg(test)]
mod assumed_parts_tests;
