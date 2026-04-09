namespace MeetingFlow.WinUI.Services;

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
    public const double TurnCommitDelay = 2.5;                // raised from 1.5 — wider window before first Whisper result
    public const double CloudTurnCommitDelay = 8.0;
    public const double PostTranscriptionCommitDelay = 2.0;  // raised from 0.8 — 2s inter-sentence pause without committing
    public const double MaxPartialAudioSeconds = 15.0;
    public const double MinPartialAudioSeconds = 0.3;

    // STT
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
    public const double SseFirstTokenTimeoutSeconds = 6.0;
    public const double StreamAbortTimeoutSeconds = 10.0;
    public const double StreamIdleTimeoutSeconds = 3.0;
    public const int SummarizedHistoryRetentionTurns = 12;
    public const int HistorySummaryMaxItems = 6;
    public const int PromptCompanyNameMaxCharacters = 120;
    public const int PromptJobDescriptionMaxCharacters = 1_800;
    public const int PromptResumeMaxCharacters = 2_400;
    public const int PromptExtraContextMaxCharacters = 1_200;
    public const bool AutoGenerateAlternativesByDefault = false;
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
    public const int TargetMemoryBudgetBytes = 512 * 1024 * 1024;
    public const int ReducedMemoryBudgetBytes = 128 * 1024 * 1024;
    public const int PrefetchMaxConcurrent = 3;
    public const int FollowUpContextTurns = 6;
    public const int FollowUpGenerationMaxOutputTokens = 480;
    public const string FollowUpGenerationModel = "gemini-2.5-flash-lite";
    public const double FollowUpSuggestionCacheTTLSeconds = 180;
    public const double FollowUpSuggestionIdleDelaySeconds = 2.0;
    public const double FollowUpSuggestionAITimeoutSeconds = 2.5;
    public const int VerbatimHistoryTurns = 3;
    public const int CompressedHistoryMaxSentences = 2;
    public const int SpeculativeMinWords = 8;
    public const double SpeculativeSimilarityThreshold = 0.7;
    public const double SpeculativeMinHitRatePercent = 30.0;
    public const int SpeculativeMinAttemptsBeforeGating = 5;
    public const int StreamHealthCheckIntervalChars = 200;
    public const double StreamRepetitionThreshold = 0.85;
    public const double QualityRetryMaxOutputTokensMultiplier = 0.5;
    public const int NetworkLatencyWarningMs = 200;
    public const int AdaptiveModelLatencyThresholdMs = 300;
    public const double DeadLetterExpirySeconds = 60;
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
