namespace MeetingFlow.Windows.Services;

/// <summary>
/// Centralized application configuration.
/// Port of AppConfig.swift (macOS) — all non-sensitive values.
/// Secrets live in Windows Credential Manager via CredentialService.
/// </summary>
public static class AppConfig
{
    // ── Audio ─────────────────────────────────────────────────
    /// Microphone sample rate for STT pipeline.
    public const int AudioSampleRate = 16_000;
    /// Audio chunk duration sent to VAD/STT (seconds).
    public const double AudioChunkDuration = 0.3;
    /// Minimum silence duration to consider speech ended (seconds).
    public const double SilenceDuration = 2.5;
    /// VAD energy threshold (0.0–1.0). Measured as signal standard deviation.
    /// 0.015 catches quiet-to-normal mic speech while staying 3× above noise floor.
    public const float VadThreshold = 0.015f;
    /// VAD silence hangover in milliseconds.
    /// 1200ms covers natural breathing pauses while staying responsive.
    public const int VadSilenceHangoverMs = 1200;
    /// VAD speech onset in milliseconds — consecutive energetic chunks before starting.
    public const int VadSpeechOnsetMs = 100;
    /// How long to wait after last speech before committing the turn (seconds).
    public const double TurnCommitDelay = 1.5;
    /// Extended commit delay for cloud STT engines (covers API round-trip).
    public const double CloudTurnCommitDelay = 5.0;
    /// Shorter commit window after confirmed final transcription.
    public const double PostTranscriptionCommitDelay = 0.8;
    /// Maximum audio window for streaming partial transcriptions (seconds).
    public const double MaxPartialAudioSeconds = 15.0;
    /// Minimum accumulated audio before firing the first streaming partial.
    public const double MinPartialAudioSeconds = 0.3;

    // ── STT ───────────────────────────────────────────────────
    /// Maximum audio window fed to Whisper (seconds).
    public const double MaxWhisperContextSeconds = 30.0;
    /// Interval for triggering partial transcriptions (seconds).
    public const double StreamingInterval = 0.3;

    // ── AI / Gemini ───────────────────────────────────────────
    /// Max output tokens per response.
    public const int MaxOutputTokens = 1024;
    /// Default generation temperature.
    public const double GenerationTemperature = 0.4;
    /// Maximum conversation history tokens sent to Gemini.
    public const int MaxContextTokens = 6_000;
    /// Number of conversation turns to keep before summarizing.
    public const int MaxHistoryTurns = 20;
    /// Request timeout in seconds.
    public const double ApiTimeoutSeconds = 12.0;

    // ── Rate Limiting ─────────────────────────────────────────
    /// Requests per minute ceiling (free tier safe default).
    public const int MaxRequestsPerMinute = 14;
    /// Initial backoff delay in seconds.
    public const double InitialBackoffSeconds = 1.0;
    /// Maximum backoff ceiling.
    public const double MaxBackoffSeconds = 30.0;

    // ── Cache ─────────────────────────────────────────────────
    /// Cache maximum size in bytes (256 MB).
    public const int CacheMaxBytes = 256 * 1024 * 1024;
    /// Cache entry time-to-live in seconds (7 days).
    public const double CacheExpirySeconds = 7 * 24 * 3600;
    /// Maximum in-memory cache item count.
    public const int CacheMaxItems = 500;

    // ── UI ─────────────────────────────────────────────────────
    /// Overlay auto-dismiss delay in seconds.
    public const double OverlayAutoDismissSeconds = 12.0;
    /// Overlay window opacity (0.0–1.0).
    public const double OverlayAlpha = 0.94;

    // ── Response Timing ───────────────────────────────────────
    /// Minimum response delivery delay (human-like reading time).
    public const double ResponseDelayMin = 0.2;
    /// Maximum response delivery delay.
    public const double ResponseDelayMax = 0.7;

    // ── Performance ───────────────────────────────────────────
    /// Maximum concurrent background prefetch requests.
    public const int PrefetchMaxConcurrent = 3;
    /// Network latency threshold (ms) before warning the user.
    public const int NetworkLatencyWarningMs = 200;
    /// API latency threshold (ms) beyond which we auto-downgrade the model.
    public const int AdaptiveModelLatencyThresholdMs = 300;

    // ── System Audio / Speaker Suppression ────────────────────
    /// RMS energy threshold to consider system audio "active" (interviewer speaking).
    public const float SystemAudioEnergyThreshold = 0.004f;
    /// Consecutive system audio chunks above threshold before mic flush.
    public const int SystemAudioFlushGraceChunks = 2;

    // ── Metronome (Pacing & Tone) ─────────────────────────────
    /// Target max Words Per Minute threshold.
    public const double MetronomeMaxWPM = 160.0;
    /// Minimum WPM to consider pacing "active".
    public const double MetronomeMinWPM = 80.0;
    /// Threshold for pitch standard deviation to detect monotone voice.
    public const float MetronomeMonotoneThreshold = 0.02f;
    /// Window size for rolling WPM and pitch variance (seconds).
    public const double MetronomeAnalysisWindow = 4.0;

    // ── Teleprompter ──────────────────────────────────────────
    /// Default scrolling speed in pixels per second.
    public const double TeleprompterScrollSpeed = 18.0;

    // ── Identifiers ───────────────────────────────────────────
    public const string AppName = "Meeting Flow";
    public const string AppDataFolderName = "MeetingFlow";

    // ── Paths ─────────────────────────────────────────────────
    /// Application data directory (roaming profile).
    public static string AppDataDirectory =>
        System.IO.Path.Combine(
            System.Environment.GetFolderPath(System.Environment.SpecialFolder.ApplicationData),
            AppDataFolderName);

    /// Models directory for Whisper weight files.
    public static string ModelsDirectory =>
        System.IO.Path.Combine(AppDataDirectory, "models");

    /// Cache directory for response cache.
    public static string CacheDirectory =>
        System.IO.Path.Combine(AppDataDirectory, "cache");

    /// Sessions directory for interview history.
    public static string SessionsDirectory =>
        System.IO.Path.Combine(AppDataDirectory, "sessions");

    /// Profiles file path.
    public static string ProfilesFilePath =>
        System.IO.Path.Combine(AppDataDirectory, "profiles.json");

    /// Log file path.
    public static string LogFilePath =>
        System.IO.Path.Combine(AppDataDirectory, "app.log");
}
