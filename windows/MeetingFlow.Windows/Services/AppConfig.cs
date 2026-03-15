namespace MeetingFlow.Windows.Services;

/// <summary>
/// Centralized application configuration.
/// Port of AppConfig.swift (macOS) for non-sensitive runtime values.
/// </summary>
public static class AppConfig
{
    // Audio
    public const int AudioSampleRate = 16_000;
    public const double AudioChunkDuration = 0.3;
    public const double SilenceDuration = 2.5;
    public const float VadThreshold = 0.015f;
    public const int VadSilenceHangoverMs = 1200;
    public const int VadSpeechOnsetMs = 100;
    public const double TurnCommitDelay = 1.5;
    public const double CloudTurnCommitDelay = 8.0;
    public const double PostTranscriptionCommitDelay = 0.8;
    public const double MaxPartialAudioSeconds = 15.0;
    public const double MinPartialAudioSeconds = 0.3;

    // STT
    /// <summary>Default Whisper model to use.</summary>
    public const string DefaultWhisperModel = "base.en";
    public const double MaxWhisperContextSeconds = 30.0;
    public const double StreamingInterval = 0.3;
    public const double OpenAITranscriptionTimeoutSeconds = 10.0;
    public const double CloudMinAudioDurationSeconds = 1.0;
    public const float CloudMinRmsThreshold = 0.005f;

    // AI / generation
    public const string PrimaryGeminiModel = "gemini-2.5-flash";
    public const string FallbackGeminiModel = "gemini-2.5-flash-lite";
    public const bool EnableModelFallback = true;
    public const int MaxOutputTokens = 2048;
    public const double GenerationTemperature = 0.4;
    public const int MaxContextTokens = 12_000;
    public const int MaxHistoryTurns = 20;
    public const double ApiTimeoutSeconds = 8.0;
    /// <summary>Max seconds to wait for first SSE data line after connection is established.</summary>
    public const double SseFirstTokenTimeoutSeconds = 6.0;
    /// <summary>Abort stream and deliver partial content after this many seconds.</summary>
    public const double StreamAbortTimeoutSeconds = 10.0;
    /// <summary>If no new token arrives for this duration mid-stream, treat as complete.</summary>
    public const double StreamIdleTimeoutSeconds = 3.0;
    public const int SummarizedHistoryRetentionTurns = 12;
    public const int HistorySummaryMaxItems = 6;
    public const int PromptCompanyNameMaxCharacters = 120;
    public const int PromptJobDescriptionMaxCharacters = 1_800;
    public const int PromptResumeMaxCharacters = 2_400;
    public const int PromptExtraContextMaxCharacters = 1_200;
    public const bool AutoGenerateAlternativesByDefault = false;
    /// <summary>Debounce window before refreshing subscription usage after a response.</summary>
    public const double UsageRefreshDebounceSeconds = 1.5;

    // Rate limiting
    public const int MaxRequestsPerMinute = 8;
    public const double InitialBackoffSeconds = 1.0;
    public const double MaxBackoffSeconds = 30.0;

    // Cache
    public const int CacheMaxBytes = 256 * 1024 * 1024;
    public const double CacheExpirySeconds = 7 * 24 * 3600;
    public const int CacheMaxItems = 500;

    // UI
    public const double OverlayAutoDismissSeconds = 12.0;
    public const double OverlayAlpha = 0.94;

    // Response timing
    public const double ResponseDelayMin = 0.2;
    public const double ResponseDelayMax = 0.7;

    // Performance
    /// <summary>Target memory budget in bytes (512 MB active working set).</summary>
    public const int TargetMemoryBudgetBytes = 512 * 1024 * 1024;
    /// <summary>Reduced memory budget under pressure (128 MB).</summary>
    public const int ReducedMemoryBudgetBytes = 128 * 1024 * 1024;
    public const int PrefetchMaxConcurrent = 3;
    public const int FollowUpContextTurns = 6;
    public const int FollowUpGenerationMaxOutputTokens = 480;
    public const string FollowUpGenerationModel = "gemini-2.5-flash-lite";
    /// <summary>TTL for cached follow-up suggestions keyed by conversation fingerprint.</summary>
    public const double FollowUpSuggestionCacheTTLSeconds = 180;
    /// <summary>Idle delay before generating follow-up suggestions.</summary>
    public const double FollowUpSuggestionIdleDelaySeconds = 2.0;
    /// <summary>How long the silence UI waits for AI follow-up suggestions before showing local fallback.</summary>
    public const double FollowUpSuggestionAITimeoutSeconds = 2.5;
    /// <summary>Number of most recent conversation turns to keep verbatim in prompts.</summary>
    public const int VerbatimHistoryTurns = 3;
    /// <summary>Maximum sentences to retain per compressed (non-verbatim) history turn.</summary>
    public const int CompressedHistoryMaxSentences = 2;
    /// <summary>Minimum words in partial transcription before speculative generation.</summary>
    public const int SpeculativeMinWords = 8;
    /// <summary>Jaccard word similarity threshold for reusing speculative responses.</summary>
    public const double SpeculativeSimilarityThreshold = 0.7;
    /// <summary>Rolling speculative hit rate threshold (%). Below this, speculation is disabled.</summary>
    public const double SpeculativeMinHitRatePercent = 30.0;
    /// <summary>Warm-up period: allow this many speculative attempts before gating on hit rate.</summary>
    public const int SpeculativeMinAttemptsBeforeGating = 5;
    /// <summary>Interval (in accumulated characters) between mid-stream health checks.</summary>
    public const int StreamHealthCheckIntervalChars = 200;
    /// <summary>Jaccard character similarity threshold for repetition detection in stream.</summary>
    public const double StreamRepetitionThreshold = 0.85;
    /// <summary>Multiplier for maxOutputTokens when retrying after quality failure.</summary>
    public const double QualityRetryMaxOutputTokensMultiplier = 0.5;
    public const int NetworkLatencyWarningMs = 200;
    public const int AdaptiveModelLatencyThresholdMs = 300;
    /// <summary>Dead letter queue entry expiry in seconds.</summary>
    public const double DeadLetterExpirySeconds = 60;
    /// <summary>Maximum retry attempts for dead letter queue items.</summary>
    public const int DeadLetterMaxRetries = 3;

    // System audio / speaker suppression
    public const float SystemAudioEnergyThreshold = 0.004f;
    public const int SystemAudioFlushGraceChunks = 2;

    // Metronome
    public const double MetronomeMaxWPM = 160.0;
    public const double MetronomeMinWPM = 80.0;
    public const float MetronomeMonotoneThreshold = 0.02f;
    public const double MetronomeAnalysisWindow = 4.0;

    // Teleprompter
    public const double TeleprompterScrollSpeed = 18.0;

    // Identifiers
    public const string AppName = "Meeting Flow";
    public const string AppDataFolderName = "MeetingFlow";

    // Paths
    public static string AppDataDirectory =>
        System.IO.Path.Combine(
            System.Environment.GetFolderPath(System.Environment.SpecialFolder.ApplicationData),
            AppDataFolderName);

    public static string ModelsDirectory =>
        System.IO.Path.Combine(AppDataDirectory, "models");

    public static string CacheDirectory =>
        System.IO.Path.Combine(AppDataDirectory, "cache");

    public static string SessionsDirectory =>
        System.IO.Path.Combine(AppDataDirectory, "sessions");

    public static string ProfilesFilePath =>
        System.IO.Path.Combine(AppDataDirectory, "profiles.json");

    public static string LogFilePath =>
        System.IO.Path.Combine(AppDataDirectory, "app.log");
}
