//! Core data models for Meeting Flow.
//!
//! These types are shared across macOS (Swift) and Windows (C#) via UniFFI bindings.
//! Every type here must derive `uniffi::*` traits for cross-language FFI.

use chrono::Utc;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

// ─────────────────────────────────────────────
// MARK: - Speaker Label
// ─────────────────────────────────────────────

/// Identifies which participant in the conversation is speaking.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, uniffi::Enum)]
pub enum SpeakerLabel {
    Interviewer,
    Candidate,
    Ai,
    Unknown,
}

impl SpeakerLabel {
    pub fn prompt_role(&self) -> &'static str {
        match self {
            SpeakerLabel::Interviewer => "Interviewer",
            SpeakerLabel::Candidate => "You",
            SpeakerLabel::Ai => "AI Assistant",
            SpeakerLabel::Unknown => "Unknown",
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - Question Category
// ─────────────────────────────────────────────

/// Categorization of interview question types for tailored prompt engineering.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, uniffi::Enum)]
pub enum QuestionCategory {
    Behavioral,
    Technical,
    Situational,
    Competency,
    Roleplay,
    SmallTalk,
    SystemDesign,
    CaseStudy,
    CultureFit,
    Unknown,
}

impl QuestionCategory {
    pub fn display_name(&self) -> &'static str {
        match self {
            QuestionCategory::Behavioral => "Behavioral",
            QuestionCategory::Technical => "Technical",
            QuestionCategory::Situational => "Situational",
            QuestionCategory::Competency => "Competency",
            QuestionCategory::Roleplay => "Role-play",
            QuestionCategory::SmallTalk => "Small Talk",
            QuestionCategory::SystemDesign => "System Design",
            QuestionCategory::CaseStudy => "Case Study",
            QuestionCategory::CultureFit => "Culture Fit",
            QuestionCategory::Unknown => "General",
        }
    }

    /// Must match the Swift `QuestionCategory` raw values exactly (AppModels.swift),
    /// since these strings are persisted and embedded in Gemini system prompts.
    pub fn serialized_value(&self) -> &'static str {
        match self {
            QuestionCategory::Behavioral => "behavioral",
            QuestionCategory::Technical => "technical",
            QuestionCategory::Situational => "situational",
            QuestionCategory::Competency => "competency",
            QuestionCategory::Roleplay => "roleplay",
            QuestionCategory::SmallTalk => "small_talk",
            QuestionCategory::SystemDesign => "system_design",
            QuestionCategory::CaseStudy => "case_study",
            QuestionCategory::CultureFit => "culture_fit",
            QuestionCategory::Unknown => "unknown",
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - Utterance Intent
// ─────────────────────────────────────────────

/// Conversational intent of a transcribed turn — mirrors the Swift
/// `UtteranceIntent` enum (AppModels.swift). Drives turn handling in STTService.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, uniffi::Enum)]
pub enum UtteranceIntent {
    Question,
    CheckIn,
    Acknowledgement,
    Instruction,
    Scheduling,
    Statement,
    Filler,
    Unknown,
}

impl UtteranceIntent {
    pub fn serialized_value(&self) -> &'static str {
        match self {
            UtteranceIntent::Question => "question",
            UtteranceIntent::CheckIn => "checkIn",
            UtteranceIntent::Acknowledgement => "acknowledgement",
            UtteranceIntent::Instruction => "instruction",
            UtteranceIntent::Scheduling => "scheduling",
            UtteranceIntent::Statement => "statement",
            UtteranceIntent::Filler => "filler",
            UtteranceIntent::Unknown => "unknown",
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - Gemini Model
// ─────────────────────────────────────────────

/// Gemini model variants for response generation.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, uniffi::Enum)]
pub enum GeminiModel {
    Gemini25Flash,
    Gemini25Pro,
    Gemini2Flash,
    Gemini25FlashLite,
    Gemini3Flash,
    Gemini3Pro,
}

impl GeminiModel {
    pub fn api_name(&self) -> &'static str {
        match self {
            GeminiModel::Gemini25Flash => "gemini-2.5-flash",
            GeminiModel::Gemini25Pro => "gemini-2.5-pro",
            GeminiModel::Gemini2Flash => "gemini-2.0-flash",
            GeminiModel::Gemini25FlashLite => "gemini-2.5-flash-lite",
            GeminiModel::Gemini3Flash => "gemini-3.0-flash",
            GeminiModel::Gemini3Pro => "gemini-3.0-pro",
        }
    }

    pub fn display_name(&self) -> &'static str {
        match self {
            GeminiModel::Gemini25Flash => "Gemini 2.5 Flash",
            GeminiModel::Gemini25Pro => "Gemini 2.5 Pro",
            GeminiModel::Gemini2Flash => "Gemini 2 Flash",
            GeminiModel::Gemini25FlashLite => "Gemini 2.5 Flash Lite",
            GeminiModel::Gemini3Flash => "Gemini 3 Flash",
            GeminiModel::Gemini3Pro => "Gemini 3 Pro",
        }
    }

    /// Approximate cost per 1M input tokens in USD.
    pub fn input_cost_per_million_tokens(&self) -> f64 {
        match self {
            GeminiModel::Gemini25Flash => 0.075,
            GeminiModel::Gemini25Pro => 1.25,
            GeminiModel::Gemini2Flash => 0.10,
            GeminiModel::Gemini25FlashLite => 0.075,
            GeminiModel::Gemini3Flash => 0.10,
            GeminiModel::Gemini3Pro => 1.25,
        }
    }

    /// Approximate cost per 1M output tokens in USD.
    pub fn output_cost_per_million_tokens(&self) -> f64 {
        match self {
            GeminiModel::Gemini25Flash => 0.30,
            GeminiModel::Gemini25Pro => 5.00,
            GeminiModel::Gemini2Flash => 0.40,
            GeminiModel::Gemini25FlashLite => 0.30,
            GeminiModel::Gemini3Flash => 0.40,
            GeminiModel::Gemini3Pro => 5.00,
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - Meeting Type
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, uniffi::Enum)]
pub enum MeetingType {
    Interview,
    BusinessMeeting,
    Casual,
    Presentation,
    Networking,
    SalesCall,
    TeamSync,
    OneOnOne,
    Brainstorming,
    ProjectPlanning,
    Training,
    CustomerSupport,
    Unknown,
}

impl MeetingType {
    pub fn display_name(&self) -> &'static str {
        match self {
            MeetingType::Interview => "Interview",
            MeetingType::BusinessMeeting => "Business Meeting",
            MeetingType::Casual => "Casual Conversation",
            MeetingType::Presentation => "Presentation/Speech",
            MeetingType::Networking => "Networking Event",
            MeetingType::SalesCall => "Sales / Client Meeting",
            MeetingType::TeamSync => "Team Sync / Standup",
            MeetingType::OneOnOne => "1:1 Meeting",
            MeetingType::Brainstorming => "Brainstorming / Ideation",
            MeetingType::ProjectPlanning => "Project Planning",
            MeetingType::Training => "Training / Workshop",
            MeetingType::CustomerSupport => "Customer Support / Success",
            MeetingType::Unknown => "General",
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - Response Preferences
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, uniffi::Enum)]
pub enum ResponseTone {
    Formal,
    Casual,
    Technical,
    Executive,
    Balanced,
}

impl ResponseTone {
    pub fn display_name(&self) -> &'static str {
        match self {
            ResponseTone::Formal => "Formal & Professional",
            ResponseTone::Casual => "Friendly & Casual",
            ResponseTone::Technical => "Highly Technical",
            ResponseTone::Executive => "Executive/Strategic",
            ResponseTone::Balanced => "Balanced",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, uniffi::Enum)]
pub enum ResponseLength {
    Concise,
    Detailed,
    Comprehensive,
}

impl ResponseLength {
    pub fn display_name(&self) -> &'static str {
        match self {
            ResponseLength::Concise => "Concise & Direct",
            ResponseLength::Detailed => "Detailed & Thorough",
            ResponseLength::Comprehensive => "Comprehensive",
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - App Error
// ─────────────────────────────────────────────

/// Typed error hierarchy for the entire application.
#[derive(Debug, Clone, uniffi::Error, thiserror::Error)]
pub enum AppError {
    // API
    #[error("Rate limit exceeded. Retry in {retry_after_secs}s.")]
    RateLimitExceeded {
        retry_after_secs: f64,
        message: Option<String>,
    },
    #[error("Invalid API key. Please update in Settings.")]
    InvalidApiKey,
    #[error("AI model is busy. Falling back to template.")]
    ModelOverloaded,
    #[error("Conversation too long. Summarizing history.")]
    ContextWindowExceeded,
    #[error("Response filtered: {reason}")]
    SafetyFiltered { reason: String },
    #[error("Unexpected API response format.")]
    ApiResponseMalformed,

    // Network
    #[error("No internet connection. Using offline mode.")]
    NetworkUnavailable,
    #[error("Request timed out after {after_secs}s.")]
    Timeout { after_secs: f64 },
    #[error("API request failed (HTTP {status_code}).")]
    RequestFailed { status_code: i32, body: String },

    // STT
    #[error("Microphone unavailable.")]
    AudioInputUnavailable,
    #[error("Microphone access denied.")]
    AudioPermissionDenied,
    #[error("Transcription failed: {reason}")]
    TranscriptionFailed { reason: String },
    #[error("Model not found: {name}")]
    ModelNotFound { name: String },

    // Storage
    #[error("Credential storage error.")]
    CredentialStoreFailed,
    #[error("Database error: {message}")]
    DatabaseError { message: String },
    #[error("Response cache corrupted. Clearing and rebuilding.")]
    CacheCorrupted,

    // General
    #[error("{message}")]
    General { message: String },
}

impl AppError {
    /// Whether this error should trigger offline fallback mode.
    pub fn requires_offline_fallback(&self) -> bool {
        matches!(
            self,
            AppError::NetworkUnavailable
                | AppError::Timeout { .. }
                | AppError::RateLimitExceeded { .. }
                | AppError::ModelOverloaded
        )
    }
}

// ─────────────────────────────────────────────
// MARK: - Conversation Turn
// ─────────────────────────────────────────────

/// A single speaker utterance in the interview conversation.
#[derive(Debug, Clone, Serialize, Deserialize, uniffi::Record)]
pub struct ConversationTurn {
    pub id: String,
    pub speaker: SpeakerLabel,
    pub text: String,
    pub timestamp_ms: i64,
    pub confidence: f32,
    pub detected_language: String,
    pub question_category: QuestionCategory,
    pub utterance_intent: UtteranceIntent,
}

impl ConversationTurn {
    pub fn new(speaker: SpeakerLabel, text: String, confidence: f32) -> Self {
        Self {
            id: Uuid::new_v4().to_string(),
            speaker,
            text,
            timestamp_ms: Utc::now().timestamp_millis(),
            confidence,
            detected_language: "en".to_string(),
            question_category: QuestionCategory::Unknown,
            utterance_intent: UtteranceIntent::Statement,
        }
    }

    /// Formatted representation for inclusion in a Gemini prompt.
    pub fn prompt_representation(&self) -> String {
        format!("{}: {}", self.speaker.prompt_role(), self.text)
    }

    fn token_estimation_divisor(&self) -> usize {
        match self.detected_language.to_lowercase().as_str() {
            "zh" | "ja" | "ko" => 2,
            "ar" | "bn" | "hi" | "ru" => 3,
            _ => 4,
        }
    }

    /// Rough language-aware token estimate.
    pub fn estimated_tokens(&self) -> usize {
        let divisor = self.token_estimation_divisor();
        self.text.len().div_ceil(divisor).max(1)
    }

    /// Whether the turn is worth processing (non-empty).
    pub fn is_usable(&self) -> bool {
        !self.text.trim().is_empty()
    }
}

// ─────────────────────────────────────────────
// MARK: - AI Response
// ─────────────────────────────────────────────

/// An AI-generated interview response returned by Gemini.
#[derive(Debug, Clone, Serialize, Deserialize, uniffi::Record)]
pub struct AiResponse {
    pub id: String,
    pub text: String,
    pub question_text: Option<String>,
    pub model: GeminiModel,
    pub confidence: f32,
    pub question_category: QuestionCategory,
    pub is_template: bool,
    pub is_streaming: bool,
    pub input_tokens: i32,
    pub output_tokens: i32,
    pub latency_ms: i32,
    pub timestamp_ms: i64,
    pub alternative_texts: Vec<String>,
    pub reasoning_hints: Vec<String>,
}

impl AiResponse {
    /// Estimated API cost for this response in USD.
    pub fn estimated_cost(&self) -> f64 {
        let input_cost =
            (self.input_tokens as f64) / 1_000_000.0 * self.model.input_cost_per_million_tokens();
        let output_cost =
            (self.output_tokens as f64) / 1_000_000.0 * self.model.output_cost_per_million_tokens();
        input_cost + output_cost
    }

    /// High-confidence threshold.
    pub fn is_high_confidence(&self) -> bool {
        self.confidence >= 0.75
    }
}

// ─────────────────────────────────────────────
// MARK: - Transcription Result
// ─────────────────────────────────────────────

/// Result from the speech-to-text engine (platform-specific, but shared type).
#[derive(Debug, Clone, Serialize, Deserialize, uniffi::Record)]
pub struct TranscriptionResult {
    pub text: String,
    pub confidence: f32,
    pub detected_language: String,
    pub is_final: bool,
    pub latency_ms: i32,
}

impl TranscriptionResult {
    /// Normalized text with hallucination artifacts removed.
    pub fn normalized(&self) -> String {
        let hallucinations = [
            "[BLANK_AUDIO]",
            "[Silence]",
            "(silence)",
            "[No audio]",
            "[no audio]",
        ];
        let mut clean = self.text.clone();
        for term in &hallucinations {
            clean = clean.replace(term, "");
        }
        clean.trim().to_string()
    }

    pub fn is_usable(&self) -> bool {
        !self.normalized().is_empty()
    }
}

// ─────────────────────────────────────────────
// MARK: - Audio Chunk
// ─────────────────────────────────────────────

/// A chunk of raw audio samples ready for STT processing.
#[derive(Debug, Clone, uniffi::Record)]
pub struct AudioChunk {
    pub samples: Vec<f32>,
    pub sample_rate: i32,
    pub timestamp_ms: i64,
}

impl AudioChunk {
    pub fn duration_seconds(&self) -> f64 {
        self.samples.len() as f64 / self.sample_rate as f64
    }
}

// ─────────────────────────────────────────────
// MARK: - Cache Entry
// ─────────────────────────────────────────────

/// A cached AI response stored in the LRU response cache.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CacheEntry {
    pub key: String,
    pub answer: String,
    pub model: String,
    pub confidence: f32,
    pub question_category: String,
    pub hit_count: i32,
    pub created_at_ms: i64,
    pub last_accessed_at_ms: i64,
    pub token_count: i32,
}

impl CacheEntry {
    pub fn is_expired(&self, expiry_seconds: f64) -> bool {
        let age_ms = Utc::now().timestamp_millis() - self.created_at_ms;
        (age_ms as f64 / 1000.0) > expiry_seconds
    }
}

// ─────────────────────────────────────────────
// MARK: - User Profile
// ─────────────────────────────────────────────

/// Defines a comprehensive user profile for tailoring AI responses.
#[derive(Debug, Clone, Serialize, Deserialize, uniffi::Record)]
pub struct UserProfile {
    pub id: String,
    pub profile_name: String,
    pub industry: String,
    pub role: String,
    pub experience_level: String,
    pub meeting_type: MeetingType,
    pub tone: ResponseTone,
    pub length: ResponseLength,
    pub use_bullet_points: bool,
    pub simple_language: bool,
    pub extra_context: String,
    pub resume_text: String,
    pub company_name: String,
    pub job_description: String,
    pub job_post_url: String,
    pub interview_language: String,
}

impl Default for UserProfile {
    fn default() -> Self {
        Self {
            id: Uuid::new_v4().to_string(),
            profile_name: "Default Profile".to_string(),
            industry: "Tech".to_string(),
            role: "Software Engineer".to_string(),
            experience_level: "Mid-Level".to_string(),
            meeting_type: MeetingType::Interview,
            tone: ResponseTone::Balanced,
            length: ResponseLength::Detailed,
            use_bullet_points: true,
            simple_language: false,
            extra_context: String::new(),
            resume_text: String::new(),
            company_name: String::new(),
            job_description: String::new(),
            job_post_url: String::new(),
            interview_language: "en".to_string(),
        }
    }
}
