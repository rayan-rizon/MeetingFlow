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

    /// Must match the Swift `SpeakerLabel` raw values (AppModels.swift) —
    /// embedded in context fingerprints and prompts.
    pub fn serialized_value(&self) -> &'static str {
        match self {
            SpeakerLabel::Interviewer => "interviewer",
            SpeakerLabel::Candidate => "candidate",
            SpeakerLabel::Ai => "ai",
            SpeakerLabel::Unknown => "unknown",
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
    /// `(display name, serialized value)` per variant. The serialized values
    /// must match the Swift `QuestionCategory` raw values exactly
    /// (AppModels.swift), since they are persisted and embedded in Gemini
    /// system prompts.
    fn names(self) -> (&'static str, &'static str) {
        match self {
            QuestionCategory::Behavioral => ("Behavioral", "behavioral"),
            QuestionCategory::Technical => ("Technical", "technical"),
            QuestionCategory::Situational => ("Situational", "situational"),
            QuestionCategory::Competency => ("Competency", "competency"),
            QuestionCategory::Roleplay => ("Role-play", "roleplay"),
            QuestionCategory::SmallTalk => ("Small Talk", "small_talk"),
            QuestionCategory::SystemDesign => ("System Design", "system_design"),
            QuestionCategory::CaseStudy => ("Case Study", "case_study"),
            QuestionCategory::CultureFit => ("Culture Fit", "culture_fit"),
            QuestionCategory::Unknown => ("General", "unknown"),
        }
    }

    pub fn display_name(&self) -> &'static str {
        self.names().0
    }

    pub fn serialized_value(&self) -> &'static str {
        self.names().1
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
// MARK: - Answer Model
// ─────────────────────────────────────────────

/// The models that generate answers. All are served through OpenRouter by the
/// `ai-proxy` Edge Function, which owns the price ceiling, provider routing and
/// plan gating for each (`answer-models.ts`). The type keeps its historical
/// `GeminiModel` name because every platform binding is generated from it;
/// there are no Gemini models any more (removed 2026-09-24).
///
/// New variants go at the end: the generated bindings encode variants by
/// position.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, uniffi::Enum)]
pub enum GeminiModel {
    /// Default: every text job and screen vision.
    Gpt6Luna,
    /// Fallback only — a different upstream provider, so one outage cannot
    /// take both lanes down.
    DeepSeekV4Flash,
    /// User-selectable, any plan.
    ClaudeHaiku55,
    /// User-selectable, any plan.
    DeepSeekV41Flash,
    /// User-selectable, any plan.
    Glm53Flash,
    /// User-selectable on Premium only: hard coding and reasoning questions.
    ClaudeSonnet55,
}

/// Static metadata for one `GeminiModel` variant — one row per model keeps
/// names and pricing in a single place.
struct GeminiModelMeta {
    api_name: &'static str,
    display_name: &'static str,
    /// Approximate USD per 1M input tokens.
    input_cost: f64,
    /// Approximate USD per 1M output tokens.
    output_cost: f64,
}

impl GeminiModel {
    fn meta(self) -> GeminiModelMeta {
        // OpenRouter list prices, USD per 1M tokens (2026-09-24 / 2026-10-27).
        // The open-weight models' price is the typical latency-routed endpoint;
        // the proxy settles on billed cost.
        let (api_name, display_name, input_cost, output_cost) = match self {
            GeminiModel::Gpt6Luna => ("openai/gpt-6-luna", "GPT-6 Luna", 0.10, 0.50),
            GeminiModel::DeepSeekV4Flash => (
                "deepseek/deepseek-v4-flash-0731",
                "DeepSeek V4 Flash",
                0.087,
                0.35,
            ),
            GeminiModel::ClaudeHaiku55 => ("anthropic/claude-haiku-5.5", "Claude Haiku 5.5", 0.10, 0.50),
            GeminiModel::DeepSeekV41Flash => (
                "deepseek/deepseek-v4.1-flash",
                "DeepSeek V4.1 Flash",
                0.14,
                0.42,
            ),
            GeminiModel::Glm53Flash => ("z-ai/glm-5.3-flash", "GLM 5.3 Flash", 0.15, 0.50),
            GeminiModel::ClaudeSonnet55 => ("anthropic/claude-sonnet-5.5", "Claude Sonnet 5.5", 2.00, 10.00),
        };
        GeminiModelMeta {
            api_name,
            display_name,
            input_cost,
            output_cost,
        }
    }

    pub fn api_name(&self) -> &'static str {
        self.meta().api_name
    }

    pub fn display_name(&self) -> &'static str {
        self.meta().display_name
    }

    /// Only the Premium plan may use it; the proxy serves GPT-6 Luna otherwise.
    pub fn is_premium(&self) -> bool {
        matches!(self, GeminiModel::ClaudeSonnet55)
    }

    /// Approximate cost per 1M input tokens in USD.
    pub fn input_cost_per_million_tokens(&self) -> f64 {
        self.meta().input_cost
    }

    /// Approximate cost per 1M output tokens in USD.
    pub fn output_cost_per_million_tokens(&self) -> f64 {
        self.meta().output_cost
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
// MARK: - Transcription Envelope
// ─────────────────────────────────────────────

/// Canonical transcription-routing payload shared by both platforms.
///
/// The macOS `TranscriptionEnvelope` (routing adapter: engine / is_final /
/// failure_reason) and the Windows one (turn metadata: speaker / duration /
/// category / intent) drifted into different shapes; this record is the
/// superset and the single source of truth going forward. Fields one platform
/// doesn't populate default to neutral values.
#[derive(Debug, Clone, Serialize, Deserialize, uniffi::Record)]
pub struct TranscriptionEnvelope {
    pub text: String,
    pub confidence: f32,
    pub detected_language: String,
    /// STT engine identifier. Must match the Swift `TranscriptionEngine` raw
    /// values: "whisper", "apple_dictation", "nova_3" (Windows
    /// additionally uses free-form engine ids, e.g. "unknown").
    pub engine: String,
    pub is_final: bool,
    #[uniffi(default = None)]
    pub failure_reason: Option<String>,
    /// Speaker attribution; `Unknown` when the platform doesn't diarize.
    pub speaker: SpeakerLabel,
    #[uniffi(default = 0)]
    pub duration_ms: i32,
    /// Unix epoch milliseconds; 0 = unset.
    #[uniffi(default = 0)]
    pub timestamp_ms: i64,
    #[uniffi(default = 0)]
    pub turn_index: i32,
    #[uniffi(default = None)]
    pub category: Option<QuestionCategory>,
    #[uniffi(default = None)]
    pub intent: Option<UtteranceIntent>,
}

impl TranscriptionEnvelope {
    /// Build from a `TranscriptionResult` (mirrors the Swift convenience init).
    pub fn from_result(
        result: &TranscriptionResult,
        engine: String,
        failure_reason: Option<String>,
    ) -> Self {
        Self {
            text: result.text.clone(),
            confidence: result.confidence,
            detected_language: result.detected_language.clone(),
            engine,
            is_final: result.is_final,
            failure_reason,
            speaker: SpeakerLabel::Unknown,
            duration_ms: 0,
            timestamp_ms: 0,
            turn_index: 0,
            category: None,
            intent: None,
        }
    }

    /// Whitespace-trimmed text (mirrors Swift `normalizedText`).
    pub fn normalized_text(&self) -> String {
        self.text.trim().to_string()
    }

    /// True when the trimmed text is non-empty (mirrors Swift `isUsable`).
    pub fn is_usable(&self) -> bool {
        !self.text.trim().is_empty()
    }

    /// Project back down to a `TranscriptionResult` (mirrors Swift `asResult`).
    pub fn as_result(&self) -> TranscriptionResult {
        TranscriptionResult {
            text: self.text.clone(),
            confidence: self.confidence,
            detected_language: self.detected_language.clone(),
            is_final: self.is_final,
            latency_ms: 0,
        }
    }
}

/// FFI helper: whitespace-trimmed envelope text.
#[uniffi::export]
pub fn envelope_normalized_text(envelope: TranscriptionEnvelope) -> String {
    envelope.normalized_text()
}

/// FFI helper: true when the envelope carries usable (non-blank) text.
#[uniffi::export]
pub fn envelope_is_usable(envelope: TranscriptionEnvelope) -> bool {
    envelope.is_usable()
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
    /// Retired 2026-11-08 and ignored: bullets follow the answer format. Kept so
    /// stored and synced profiles keep their shape.
    pub use_bullet_points: bool,
    pub simple_language: bool,
    pub extra_context: String,
    pub resume_text: String,
    pub company_name: String,
    pub job_description: String,
    pub job_post_url: String,
    pub interview_language: String,
    #[serde(default)]
    pub answer_preferences: Option<crate::answer_preferences::AnswerPreferences>,
}

impl Default for UserProfile {
    fn default() -> Self {
        Self {
            id: Uuid::new_v4().to_string(),
            profile_name: "Default Profile".to_string(),
            answer_preferences: None,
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

#[cfg(test)]
mod transcription_envelope_tests {
    use super::*;

    fn result() -> TranscriptionResult {
        TranscriptionResult {
            text: "  hello world \n".to_string(),
            confidence: 0.9,
            detected_language: "en".to_string(),
            is_final: true,
            latency_ms: 42,
        }
    }

    #[test]
    fn from_result_copies_fields_and_defaults_metadata() {
        let envelope = TranscriptionEnvelope::from_result(
            &result(),
            "whisper".to_string(),
            Some("retry".to_string()),
        );
        assert_eq!(envelope.text, "  hello world \n");
        assert_eq!(envelope.confidence, 0.9);
        assert_eq!(envelope.detected_language, "en");
        assert_eq!(envelope.engine, "whisper");
        assert!(envelope.is_final);
        assert_eq!(envelope.failure_reason.as_deref(), Some("retry"));
        assert_eq!(envelope.speaker, SpeakerLabel::Unknown);
        assert_eq!(envelope.turn_index, 0);
        assert!(envelope.category.is_none());
        assert!(envelope.intent.is_none());
    }

    #[test]
    fn normalized_text_trims_whitespace_and_newlines() {
        let envelope =
            TranscriptionEnvelope::from_result(&result(), "whisper".to_string(), None);
        assert_eq!(envelope.normalized_text(), "hello world");
        assert!(envelope.is_usable());
    }

    #[test]
    fn blank_text_is_not_usable() {
        let mut envelope =
            TranscriptionEnvelope::from_result(&result(), "whisper".to_string(), None);
        envelope.text = " \n\t ".to_string();
        assert!(!envelope.is_usable());
        assert_eq!(envelope.normalized_text(), "");
    }

    #[test]
    fn as_result_round_trips_core_fields() {
        let envelope =
            TranscriptionEnvelope::from_result(&result(), "apple_dictation".to_string(), None);
        let back = envelope.as_result();
        assert_eq!(back.text, "  hello world \n");
        assert_eq!(back.confidence, 0.9);
        assert_eq!(back.detected_language, "en");
        assert!(back.is_final);
        // latency is a transport measurement, not envelope state — reset on projection.
        assert_eq!(back.latency_ms, 0);
    }
}
