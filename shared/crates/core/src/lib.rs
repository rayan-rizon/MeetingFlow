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
//! - [`gemini_client`] — Gemini API client with SSE streaming
//! - [`context_manager`] — Conversation context and prompt building
//! - [`question_classifier`] — Regex-based question categorization
//! - [`rate_limiter`] — Token-bucket rate limiting
//! - [`vad`] — Voice activity detection (energy-based)
//! - [`event_bus`] — Typed pub/sub event system

pub mod adaptive_model_selector;
pub mod circuit_breaker;
pub mod config;
pub mod context_manager;
pub mod dead_letter_queue;
pub mod event_bus;
pub mod gemini_client;
pub mod models;
pub mod question_classifier;
pub mod rate_limiter;
pub mod response_cache;
pub mod response_quality;
pub mod response_sanitizer;
pub mod system_prompt_cache;
pub mod template_library;
pub mod vad;

// Re-export key types for convenience
pub use adaptive_model_selector::NetworkQualityTier;
pub use config::AppConfig;
pub use context_manager::ContextManager;
pub use dead_letter_queue::{DeadLetterEntry, DeadLetterQueue};
pub use gemini_client::{GeminiClient, GeminiParsedChunk, GeminiTokenUsage, StreamCallback};
pub use models::*;
pub use question_classifier::classify_question;
pub use system_prompt_cache::{select_cached_content_header, CacheHeaderEntry, SystemPromptCache};

// UniFFI scaffolding — generates the FFI glue code
uniffi::setup_scaffolding!();
