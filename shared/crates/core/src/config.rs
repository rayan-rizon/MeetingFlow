//! Centralized application configuration.
//!
//! Non-sensitive values only — secrets live in platform-specific credential stores.
//! This is the Rust equivalent of `AppConfig.swift`.

use crate::models::GeminiModel;

/// Centralized application configuration constants.
pub struct AppConfig;

impl AppConfig {
    // ── Audio ──────────────────────────────────────────────────
    /// Microphone sample rate for STT pipeline.
    pub const AUDIO_SAMPLE_RATE: f64 = 16_000.0;
    /// Audio chunk duration sent to VAD/STT (seconds).
    pub const AUDIO_CHUNK_DURATION: f64 = 0.3;
    /// Minimum silence duration to consider speech ended (seconds).
    pub const SILENCE_DURATION: f64 = 2.5;
    /// VAD energy threshold (0.0–1.0).
    pub const VAD_THRESHOLD: f32 = 0.015;
    /// VAD silence hangover in milliseconds.
    pub const VAD_SILENCE_HANGOVER_MS: i32 = 1200;
    /// Ceiling on the adaptive silence hangover, in milliseconds.
    ///
    /// The adaptive rule below stretches the hangover to 2x for long utterances.
    /// On the system-audio pipeline (1400ms base) that reached 3.0s of pure dead
    /// air after the speaker stopped, before the transcript was even sent for
    /// finalization — the single largest term in a live assistant's
    /// question-ends-to-answer-starts latency. Jitter gaps in conferencing audio
    /// are 200-500ms, so 1.8s still absorbs them with wide margin.
    pub const MAX_VAD_SILENCE_HANGOVER_MS: i32 = 1800;
    /// VAD speech onset in milliseconds.
    pub const VAD_SPEECH_ONSET_MS: i32 = 100;
    /// Turn commit delay for local engines (seconds).
    pub const TURN_COMMIT_DELAY: f64 = 1.5;
    /// Extended commit delay for cloud STT engines (seconds).
    pub const CLOUD_TURN_COMMIT_DELAY: f64 = 5.0;
    /// Shorter commit after confirmed transcription (seconds).
    pub const POST_TRANSCRIPTION_COMMIT_DELAY: f64 = 0.8;
    /// Maximum audio window for streaming partials (seconds).
    pub const MAX_PARTIAL_AUDIO_SECONDS: f64 = 15.0;
    /// Minimum accumulated audio before first partial (seconds).
    pub const MIN_PARTIAL_AUDIO_SECONDS: f64 = 0.3;

    // ── STT ───────────────────────────────────────────────────
    /// Maximum audio window fed to Whisper (seconds).
    pub const MAX_WHISPER_CONTEXT_SECONDS: f64 = 30.0;
    /// Interval for triggering partial transcriptions (seconds).
    pub const STREAMING_INTERVAL: f64 = 0.3;

    // ── AI answer models ──────────────────────────────────────
    /// Primary model for response generation. (AppConfig.swift / AppConfig.cs)
    pub const PRIMARY_GEMINI_MODEL: GeminiModel = GeminiModel::Gpt6Luna;
    /// Fallback when the primary fails or stalls — another provider on purpose.
    pub const FALLBACK_GEMINI_MODEL: GeminiModel = GeminiModel::DeepSeekV4Flash;
    /// Max output tokens per response.
    pub const MAX_OUTPUT_TOKENS: i32 = 1024;
    /// Admission limit enforced by ai-proxy/credit-pricing.ts for all models.
    pub const PROXY_MAX_OUTPUT_TOKENS: u32 = 2_048;
    /// Default generation temperature.
    pub const GENERATION_TEMPERATURE: f64 = 0.4;
    /// Maximum conversation history tokens sent to Gemini. (AppConfig.swift)
    pub const MAX_CONTEXT_TOKENS: i32 = 10_000;
    /// Number of conversation turns to keep before summarizing.
    pub const MAX_HISTORY_TURNS: usize = 20;
    /// Request timeout in seconds.
    pub const API_TIMEOUT_SECONDS: f64 = 12.0;
    /// Maximum time to wait for the first SSE token before timing out (seconds).
    /// Mirrors `AppConfig.sseFirstTokenTimeoutSeconds` (AppConfig.swift).
    pub const SSE_FIRST_TOKEN_TIMEOUT_SECONDS: f64 = 6.0;
    /// How many recent turns remain verbatim once older turns are summarized.
    pub const SUMMARIZED_HISTORY_RETENTION_TURNS: usize = 12;
    /// Maximum summary items retained for condensed earlier-history context.
    pub const HISTORY_SUMMARY_MAX_ITEMS: usize = 6;

    /// Recall-worthy items (figures, dates, names, terms) carried in the rolled-up
    /// summary. These are what a meeting question actually asks about once the
    /// turn that contained them has scrolled out of verbatim history, so they are
    /// kept even though the surrounding sentences are not. Bounded: the whole
    /// facts line costs a few hundred characters no matter how long the meeting.
    pub const HISTORY_SUMMARY_MAX_FACTS: usize = 24;
    /// Fact-bearing sentences kept verbatim in the summary (≤180 chars each), so
    /// a figure keeps what it referred to after its turn scrolls out.
    pub const HISTORY_SUMMARY_MAX_STATEMENTS: usize = 8;
    /// Most recent turns kept verbatim in the history section before compression.
    pub const VERBATIM_HISTORY_TURNS: usize = 3;
    /// Max sentences retained per compressed (older) candidate turn.
    pub const COMPRESSED_HISTORY_MAX_SENTENCES: usize = 2;
    /// Prompt profile-section budgets (must match AppConfig.swift exactly).
    pub const PROMPT_COMPANY_NAME_MAX_CHARACTERS: usize = 80;
    /// Sized for a real two-page CV. At 1,600 the education and certification
    /// sections of a typical CV were cut off and the model told interviewers the
    /// user held no certifications they actually had (qa-eval `pc-01`/`pc-02`).
    pub const PROMPT_JOB_DESCRIPTION_MAX_CHARACTERS: usize = 2_500;
    pub const PROMPT_RESUME_MAX_CHARACTERS: usize = 6_000;
    pub const PROMPT_EXTRA_CONTEXT_MAX_CHARACTERS: usize = 4_000;

    // ── Rate Limiting ─────────────────────────────────────────
    /// Per-minute burst caps indexed by plan sort_order [free, starter, pro, premium].
    /// Must match AppConfig.burstLimitsPerMinute (Swift).
    pub const BURST_LIMITS_PER_MINUTE: [i32; 4] = [10, 20, 40, 60];
    /// Hourly soft caps indexed by plan sort_order [free, starter, pro, premium].
    /// Must match AppConfig.hourlyCaps (Swift).
    pub const HOURLY_CAPS: [i32; 4] = [40, 100, 200, 400];
    /// Initial backoff delay in seconds.
    pub const INITIAL_BACKOFF_SECONDS: f64 = 1.0;
    /// Maximum backoff ceiling.
    pub const MAX_BACKOFF_SECONDS: f64 = 30.0;

    // ── Cache ─────────────────────────────────────────────────
    /// Cache maximum size in bytes (256 MB).
    pub const CACHE_MAX_BYTES: usize = 256 * 1024 * 1024;
    /// Cache entry TTL in seconds (7 days).
    pub const CACHE_EXPIRY_SECONDS: f64 = 7.0 * 24.0 * 3600.0;
    /// Maximum in-memory cache item count.
    pub const CACHE_MAX_ITEMS: usize = 500;
    /// Jaccard char-similarity threshold for mid-stream repetition detection.
    pub const STREAM_REPETITION_THRESHOLD: f64 = 0.85;

    // ── Response Timing ───────────────────────────────────────
    /// Minimum response delivery delay (human-like reading time).
    pub const RESPONSE_DELAY_MIN: f64 = 0.2;
    /// Maximum response delivery delay.
    pub const RESPONSE_DELAY_MAX: f64 = 0.7;

    // ── Performance ───────────────────────────────────────────
    /// Maximum concurrent background prefetch requests.
    pub const PREFETCH_MAX_CONCURRENT: usize = 3;
    /// Network latency threshold (ms) before warning the user.
    pub const NETWORK_LATENCY_WARNING_MS: i32 = 200;
    /// API latency threshold (ms) beyond which we auto-downgrade the model.
    pub const ADAPTIVE_MODEL_LATENCY_THRESHOLD_MS: i32 = 300;
    /// Dead letter queue entry expiry in seconds.
    pub const DEAD_LETTER_EXPIRY_SECONDS: f64 = 60.0;
    /// Maximum retry attempts for dead letter queue items.
    pub const DEAD_LETTER_MAX_RETRIES: i32 = 3;

    // ── Identifiers ───────────────────────────────────────────
    pub const BUNDLE_IDENTIFIER: &'static str = "com.meetingflow.app";
    pub const KEYCHAIN_SERVICE: &'static str = "com.meetingflow.app.keys";

    // ── System Audio ──────────────────────────────────────────
    /// RMS energy threshold to consider system audio "active".
    pub const SYSTEM_AUDIO_ENERGY_THRESHOLD: f32 = 0.004;
    /// Consecutive system audio chunks above threshold before mic flush.
    pub const SYSTEM_AUDIO_FLUSH_GRACE_CHUNKS: i32 = 2;
    /// Minimum audio duration before sending to cloud STT (seconds).
    pub const CLOUD_MIN_AUDIO_DURATION_SECONDS: f64 = 1.0;
    /// Minimum RMS energy for cloud STT.
    pub const CLOUD_MIN_RMS_THRESHOLD: f32 = 0.005;
}

/// Build the OpenAI transcription API endpoint URL.
pub fn openai_transcription_endpoint() -> &'static str {
    "https://api.openai.com/v1/audio/transcriptions"
}
