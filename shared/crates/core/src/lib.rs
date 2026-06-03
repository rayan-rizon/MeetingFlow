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

pub mod circuit_breaker;
pub mod config;
pub mod context_manager;
pub mod event_bus;
pub mod gemini_client;
pub mod models;
pub mod question_classifier;
pub mod rate_limiter;
pub mod vad;

// Re-export key types for convenience
pub use config::AppConfig;
pub use context_manager::ContextManager;
pub use gemini_client::{GeminiClient, StreamCallback};
pub use models::*;
pub use question_classifier::classify_question;

// UniFFI scaffolding — generates the FFI glue code
uniffi::setup_scaffolding!();
