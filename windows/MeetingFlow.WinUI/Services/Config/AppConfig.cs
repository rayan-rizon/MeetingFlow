using System;
namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Centralized application configuration.
/// Port of AppConfig.swift (macOS) for non-sensitive runtime values.
/// </summary>
public static class AppConfig
{
    public const double TeleprompterScrollSpeed = 18.0;
    /// <summary>
    /// Credits per assisted meeting minute on the default Smart Saver setup
    /// (one live interviewer lane, microphone on-device, plus AI work). Must match
    /// plan_minutes_estimate() in SQL and AppConfig.swift. Two Flux lanes cost ~21.
    /// </summary>
    public const double EstimatedMixedCreditsPerMinute = 4.5;
    public const double CreditCostSttPerMinute = 2.11;

    // Local estimates of what the server meters (macOS `AppConfig.swift`).
    // AI answers, vision and reports have no local rate: the proxy settles each
    // one on what OpenRouter billed. The server is always authoritative.

    /// <summary>Buffered credits per 60 s of one Nova-3 lane pinned to a single language.</summary>
    public const double CreditCostNovaStreamingPerLaneMinute = 9.24;
    /// <summary>Nova-3 in <c>multi</c> mode, billed by Deepgram at its Multilingual rate.</summary>
    public const double CreditCostNovaMultilingualStreamingPerLaneMinute = 11.04;
    /// <summary>Languages the relay pins Nova-3 to instead of <c>multi</c>
    /// (<c>NOVA_PINNED_LANGUAGES</c> in flux-relay/nova-language.ts).</summary>
    public static readonly IReadOnlySet<string> NovaMonolingualLanguages = new HashSet<string>
    {
        "zh", "ar", "ko", "tr", "pl", "sv", "da", "no", "fi", "bn",
    };
    /// <summary>Buffered credits per 60 s of one live Flux lane (English model).</summary>
    public const double CreditCostFluxPerLaneMinute = 9.24;
    /// <summary>The multilingual Flux model ($0.0078/min) is about 1.01x the English rate.</summary>
    public const double CreditCostFluxMultilingualPerLaneMinute = 9.36;
    /// <summary>
    /// One live Soniox stt-rt-v6 lane: $0.12 per audio HOUR through the 1.20
    /// buffer at $0.001 per credit. Must match start_deepgram_stream_usage_lease.
    /// </summary>
    public const double CreditCostSonioxPerLaneMinute = 0.12 / 60 * 1.20 / 0.001;
    /// <summary>
    /// One live AssemblyAI Universal-3.6 Pro Realtime lane: $0.45 per session HOUR through the
    /// 1.20 buffer at $0.001 per credit (9.0). Must match start_deepgram_stream_usage_lease.
    /// </summary>
    public const double CreditCostAssemblyAIPerLaneMinute = 0.45 / 60 * 1.20 / 0.001;
    /// <summary>
    /// One live AssemblyAI Universal-Streaming English lane: $0.15 per session HOUR through the
    /// same lease (3.0). Must match start_deepgram_stream_usage_lease.
    /// </summary>
    public const double CreditCostAssemblyAIEnglishPerLaneMinute = 0.15 / 60 * 1.20 / 0.001;

    // Idle lane suspension.
    //
    // Deepgram bills *connected stream-minutes*, not spoken minutes, and live
    // STT is roughly 88% of what an assisted minute costs. In a two-party
    // conversation each lane is silent for most of the call, and every second
    // of that silence was billed at the full lane rate.
    //
    // A lane whose local VAD has heard nothing for FluxIdleSuspendSeconds closes
    // its socket, which ends its lease and stops the meter. The next speech
    // onset reopens it and replays a short pre-roll so the first syllable is not
    // clipped. Mirrors macOS AppConfig.fluxIdleSuspendSeconds and friends.
    //
    // The threshold is deliberately far longer than any conversational pause —
    // Flux finalizes a turn after 1.8s of silence, so 15s cannot interrupt one.

    /// <summary>Local-VAD silence after which a Flux lane closes its socket.</summary>
    public const double FluxIdleSuspendSeconds = 15.0;
    /// <summary>Audio retained while suspended and replayed on resume, in seconds.</summary>
    public const double FluxResumePreRollSeconds = 1.5;
    /// <summary>Audio a live lane keeps since its last committed turn, handed to the
    /// batch transcriber if the socket dies. Mirrors macOS streamingGapRecoverySeconds.</summary>
    public const double StreamingGapRecoverySeconds = 45;
    /// <summary>Speech sent with no frame back for this long means the socket is open
    /// but dead (Soniox lanes get a relay keepalive every 5s). Mirrors macOS
    /// streamingReplyStallSpeechSeconds.</summary>
    public const double StreamingReplyStallSpeechSeconds = 10;
    /// <summary>Retries when a resume races its own lease finalization (relay 409).
    /// With the linear backoff below the attempts span ~10s, the relay's one-stream
    /// guard window. Mirrors macOS AppConfig.fluxResumeMaxAttempts.</summary>
    public const int FluxResumeMaxAttempts = 5;
    public const double FluxResumeRetryDelaySeconds = 1.0;
    /// <summary>A live lane's socket is reopened after this long, in a gap in speech.
    /// Mirrors macOS AppConfig.fluxLaneRecycleSeconds.</summary>
    public const double FluxLaneRecycleSeconds = 90.0;
    /// <summary>Past this, the lane is reopened even mid-speech: the relay ends every
    /// socket at 110 seconds, and a relay-side close is a hard failure that drops the
    /// meeting to batch transcription. Mirrors macOS AppConfig.fluxLaneRecycleDeadlineSeconds.</summary>
    public const double FluxLaneRecycleDeadlineSeconds = 104.0;
    /// <summary>Longest wait for the relay to admit a resumed socket (auth, free-tier
    /// check, lease). Admission was measured at 5-20s while the database stalled.</summary>
    public const double FluxResumeHandshakeTimeoutSeconds = 25.0;
    /// <summary>Longest wait, once the relay admitted a new lane, for the provider to
    /// say it is ready. A lane that never does would sit on batch with nothing
    /// retrying it. macOS parity: <c>STTService.streamingHandshakeTimeout</c> (12s),
    /// counted here from admission so a slow admission is not cut short.</summary>
    public const double FluxReadinessTimeoutSeconds = 12.0;
    /// <summary>How often the idle sweep runs. Coarse on purpose: decisions are
    /// made against a 15s threshold, so polling faster only burns wakeups.</summary>
    public const double FluxIdleAuditIntervalSeconds = 2.0;

    // Audio
    public const int AudioSampleRate = 16_000;
    public const double AudioChunkDuration = 0.3;
    public const double SilenceDuration = 2.5;
    public const double ProlongedSilenceSeconds = 30.0;
    public const float VadThreshold = 0.010f;
    /// <summary>
    /// Audio kept from before the detector opened, prepended to each segment.
    /// Standard segmenters pad speech by 0.2–0.5s; one 0.3s chunk was ours, and a
    /// short reply in a noisy room ("Monday.") decoded to nothing as a tight clip.
    /// Mirrors macOS <c>AppConfig.speechPreRollSeconds</c>.
    /// </summary>
    public const double SpeechPreRollSeconds = 0.6;
    public const int VadSilenceHangoverMs = 800;              // macOS parity: 800ms
    public const int MaxVadSilenceHangoverMs = 1_800;
    public const int VadSpeechOnsetMs = 100;
    public const double TurnCommitDelay = 2.0;                // macOS parity: 2.0s
    public const double CloudTurnCommitDelay = 5.0;           // macOS parity: 5.0s
    public const double PostTranscriptionCommitDelay = 1.2; // macOS parity: 1.2s
    public const double CompletedQuestionCommitDelay = 0.35;
    public const double SpeakerAttributionResolutionWindow = 1.5;
    public const double SpeakerAttributionPendingFinalWindow = 4.0;
    public const double SpeakerAttributionPollInterval = 0.15;
    /// <summary>Cap on waiting for the speaker's final when the candidate's words
    /// overlapped an open speaker turn. Measured on macOS 2026-10-28: a lane resuming
    /// from idle delivered its final 4.0s after the mic commit was due.</summary>
    public const double SpeakerAttributionOverlapWindow = 6.0;
    /// <summary>Silence (beyond the VAD hangover) that separates two bursts of speech,
    /// so a new question is not mistaken for speech that overlapped the last reply.</summary>
    public const double SpeakerBurstGapSeconds = 0.6;
    // Partial decoding uses only a recent suffix so recognition latency stays
    // bounded during long, uninterrupted turns. The final keeps the full 30s
    // context below and restores text omitted from the live suffix.
    public const double MaxPartialAudioSeconds = 8.0;
    public const double MinPartialAudioSeconds = 0.3;

    // STT
    public const string DefaultWhisperModel = "base.en";
    public const double MaxWhisperContextSeconds = 30.0;
    /// <summary>A batch speech segment this long is cut at the next pause and its head
    /// transcribed while the person keeps talking. Under the live caption window.</summary>
    public const double LongSegmentCutMinSeconds = 5.0;
    /// <summary>With no pause by this length, the segment is cut at its quietest chunk.
    /// Well under <see cref="MaxWhisperContextSeconds"/>, where audio used to be dropped.</summary>
    public const double LongSegmentCutHardSeconds = 20.0;
    /// <summary>A chunk this far below the segment's median loudness is a pause.</summary>
    public const float LongSegmentPauseLevelRatio = 0.35f;
    public const double StreamingInterval = 0.3;
    public const double OnlineNovaPartialMinimumAudioSeconds = 1.0;
    public const double OnlineNovaPartialIntervalSeconds = 2.4;
    public const double OnlineNovaPartialWindowSeconds = 4.0;
    public const int OnlineNovaMaximumPartialRequestsPerSegment = 4;
    /// <summary>
    /// Longest utterance uploaded for cloud transcription (seconds).
    /// Must track <see cref="MaxWhisperContextSeconds"/>, which is what the capture
    /// buffer keeps. This was hardcoded to 15s against a 30s buffer and kept the
    /// suffix, so a speaker who ran past 15 seconds had the opening of their own
    /// question silently discarded. Mirrors macOS AppConfig.cloudTranscriptionMaxAudioSeconds.
    /// </summary>
    public const double CloudTranscriptionMaxAudioSeconds = MaxWhisperContextSeconds;

    /// <summary>
    /// Ceiling for a cloud transcription request (seconds). Stays well under the
    /// proxy's own 90s transcription deadline so the client decides when to give up.
    /// Mirrors macOS AppConfig.openAITranscriptionTimeoutCeiling.
    /// </summary>
    public const double OpenAITranscriptionTimeoutCeilingSeconds = 20.0;

    /// <summary>
    /// Floor for a cloud transcription request (seconds). On the cloud-first path a
    /// timeout yields no transcript at all, so this is how long a live meeting stalls
    /// before an utterance is abandoned. Short utterances keep the 10s fast-failure
    /// they have always had. Mirrors macOS AppConfig.openAITranscriptionTimeoutFloor.
    /// </summary>
    public const double OpenAITranscriptionTimeoutFloorSeconds = 10.0;

    /// <summary>
    /// Request timeout scaled to the clip actually being sent. A flat value cannot
    /// serve both ends: sized for short clips it abandons long utterances mid-flight
    /// while the proxy bills the reservation anyway; sized for long clips it makes
    /// every short utterance stall twice as long. Mirrors macOS
    /// AppConfig.cloudTranscriptionTimeout(forAudioSeconds:).
    /// </summary>
    public static double CloudTranscriptionTimeoutSeconds(double audioSeconds)
    {
        const double fixedOverhead = 8.0;
        const double perAudioSecond = 0.4;
        double scaled = fixedOverhead + (Math.Max(0, audioSeconds) * perAudioSecond);
        return Math.Min(OpenAITranscriptionTimeoutCeilingSeconds,
                        Math.Max(OpenAITranscriptionTimeoutFloorSeconds, scaled));
    }
    public const double SubscriptionReadinessWaitSeconds = 0.5;
    /// <summary>
    /// Capture-to-processing lag above which the audio pipeline is falling behind
    /// real time (macOS <c>audioPipelineLagWarningSeconds</c>). One chunk of
    /// scheduling jitter is normal; a backlog is not.
    /// </summary>
    public const double AudioPipelineLagWarningSeconds = 0.6;
    public const double CloudMinAudioDurationSeconds = 1.0;
    public const double CloudMinFinalAudioDurationSeconds = AudioChunkDuration;
    public const float CloudMinRmsThreshold = 0.005f;

    // AI / generation
    /// <summary>
    /// Every text job and screen vision (macOS/Rust parity). Gemini was removed
    /// 2026-09-24 — qa-eval: GPT-6 Luna 168/168, DeepSeek V4 Flash 153/168.
    /// </summary>
    public const string PrimaryGeminiModel = "openai/gpt-6-luna";
    /// <summary>Automatic fallback only — another provider, so one outage costs a retry.</summary>
    public const string FallbackGeminiModel = "deepseek/deepseek-v4-flash-0731";
    /// <summary>User-selectable on every plan (2026-10-27).</summary>
    public const string ClaudeHaikuModel = "anthropic/claude-haiku-5.5";
    /// <summary>
    /// Reads every screenshot unless the user picked Claude Sonnet: on a dense
    /// code screen Haiku got 53/54 lines exact, GPT-6 Luna 47/54, at the same
    /// price (2026-10-29). Matches macOS <c>screenReaderModel</c> and the proxy.
    /// </summary>
    public const string ScreenReaderModel = ClaudeHaikuModel;
    /// <summary>User-selectable on every plan.</summary>
    public const string DeepSeekV41FlashModel = "deepseek/deepseek-v4.1-flash";
    /// <summary>User-selectable on every plan.</summary>
    public const string Glm53FlashModel = "z-ai/glm-5.3-flash";
    /// <summary>Premium plan only: hard coding and reasoning questions.</summary>
    public const string ClaudeSonnetModel = "anthropic/claude-sonnet-5.5";
    /// <summary>The models a user can pick, in picker order (macOS <c>GeminiModel.selectable</c>).</summary>
    public static readonly string[] SelectableAnswerModels =
        [PrimaryGeminiModel, ClaudeHaikuModel, DeepSeekV41FlashModel, Glm53FlashModel, ClaudeSonnetModel];
    /// <summary>Every plan's answer models; the fallback must be allowed or its retry is refused.</summary>
    public static readonly string[] PlanAnswerModels =
        [PrimaryGeminiModel, ClaudeHaikuModel, DeepSeekV41FlashModel, Glm53FlashModel, FallbackGeminiModel];
    /// <summary>Free plan: Luna plus the hidden fallback retry (the picker shows Luna alone).</summary>
    public static readonly string[] FreePlanAnswerModels = [PrimaryGeminiModel, FallbackGeminiModel];
    /// <summary>The Premium (<c>unlimited</c>) plan's answer models; also every model id this build knows.</summary>
    public static readonly string[] PremiumPlanAnswerModels = [.. PlanAnswerModels, ClaudeSonnetModel];

    /// <summary>Display name for a model id (macOS <c>GeminiModel.displayName</c>).</summary>
    public static string AnswerModelDisplayName(string model) => model switch
    {
        PrimaryGeminiModel => "GPT-6 Luna",
        FallbackGeminiModel => "DeepSeek V4 Flash",
        ClaudeHaikuModel => "Claude Haiku 5.5",
        DeepSeekV41FlashModel => "DeepSeek V4.1 Flash",
        Glm53FlashModel => "GLM 5.3 Flash",
        ClaudeSonnetModel => "Claude Sonnet 5.5",
        _ => model,
    };

    /// <summary>Only the Premium plan may use it; the proxy serves GPT-6 Luna otherwise.</summary>
    public static bool IsPremiumAnswerModel(string model) => model == ClaudeSonnetModel;

    /// <summary>
    /// Reads screenshots itself. Screen capture with any other model runs on the
    /// primary (the proxy enforces the same list).
    /// </summary>
    public static bool AnswerModelReadsImages(string model) =>
        model is PrimaryGeminiModel or ClaudeHaikuModel or ClaudeSonnetModel;
    public static readonly bool EnableModelFallback = true;
    public const int MaxOutputTokens = 2048;
    /// <summary>Hard ceiling on accumulated streamed-response characters — guards against
    /// an unbounded or compromised SSE stream consuming memory without limit.</summary>
    public const int MaxStreamedResponseCharacters = 200_000;
    public const double GenerationTemperature = 0.4;
    public const int MaxContextTokens = 10_000;              // macOS parity: 10,000
    public const int MaxHistoryTurns = 20;
    public const double ApiTimeoutSeconds = 12.0;             // macOS parity: 12.0s
    public const double SseFirstTokenTimeoutSeconds = 6.0;
    public const double StreamAbortTimeoutSeconds = 14.0;     // macOS parity: 14.0s
    public const double StreamIdleTimeoutSeconds = 2.8;       // macOS parity: 2.8s
    public const int SummarizedHistoryRetentionTurns = 12;
    public const int HistorySummaryMaxItems = 6;
    /// <summary>
    /// Recall-worthy items (figures, dates, names, terms) carried in the rolled-up
    /// summary. These are what a meeting question actually asks about once the turn
    /// containing them has scrolled out of verbatim history. Bounded, so the facts
    /// line costs a few hundred characters however long the meeting runs.
    /// </summary>
    public const int HistorySummaryMaxFacts = 24;
    /// <summary>
    /// Fact-bearing sentences kept verbatim in the summary (≤180 chars each), so a
    /// figure keeps what it referred to after its turn scrolls out. macOS/Rust parity.
    /// </summary>
    public const int HistorySummaryMaxStatements = 8;
    public const int PromptCompanyNameMaxCharacters = 80;     // macOS parity: 80
    public const int PromptJobDescriptionMaxCharacters = 2_500; // macOS parity: 2,500
    public const int PromptResumeMaxCharacters = 6_000;       // macOS parity: 6,000 — a full CV, not its first third
    public const int PromptExtraContextMaxCharacters = 2_000; // macOS parity: 2,000
    public static readonly bool AutoGenerateAlternativesByDefault = false;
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
    public const string FollowUpGenerationModel = PrimaryGeminiModel;
    public const double FollowUpSuggestionCacheTTLSeconds = 180;
    public const double FollowUpSuggestionIdleDelaySeconds = 2.0;
    public const double FollowUpSuggestionAITimeoutSeconds = 2.5;
    public const int VerbatimHistoryTurns = 3;
    public const int CompressedHistoryMaxSentences = 2;
    public const int SpeculativeMinWords = 12;               // macOS parity: 12
    public const double SpeculativeSimilarityThreshold = 0.85; // macOS parity: 0.85
    public const double SpeculativeMinHitRatePercent = 40.0;  // macOS parity: 40.0
    public const int SpeculativeMinAttemptsBeforeGating = 3;  // macOS parity: 3
    public const int StreamHealthCheckIntervalChars = 200;
    public const double StreamRepetitionThreshold = 0.85;
    public const double QualityRetryMaxOutputTokensMultiplier = 0.5;
    public const int NetworkLatencyWarningMs = 200;
    public const int AdaptiveModelLatencyThresholdMs = 300;
    public const double DeadLetterExpirySeconds = 60;
    public const int DeadLetterMaxRetries = 3;

    // System audio / speaker suppression
    public const float SystemAudioEnergyThreshold = 0.004f;
    // Must not exceed SystemAudioEnergyThreshold: otherwise quiet speaker audio
    // suppresses the mic without entering the system transcription pipeline.
    public const float SystemAudioVadThreshold = 0.004f;
    public const int SystemAudioVadHangoverMs = 1400;
    public const int SystemAudioFlushGraceChunks = 2;
    public const double SystemAudioActiveWindowForSuppression = 0.8; // macOS parity
    public const double OneSidedContainmentThreshold = 0.55;         // macOS parity

    // Metronome. Pace thresholds (160 wpm, 4 s / 12-word minimum, 8 s window,
    // 1 s confirmation, 2 s freshness) live in the shared core's speech_pace.rs.
    public const double MetronomeMinWPM = 80.0;
    public const float MetronomeMonotoneThreshold = 0.02f;
    public const double MetronomeAnalysisWindow = 4.0;

    // Plan-indexed feature cooldowns (free, starter, pro, premium/unlimited).
    // Keep these aligned with macOS AppConfig cooldown arrays.
    public static readonly double[] ScreenCaptureCooldowns = [0.0, 2.0, 1.0, 0.75];
    public static readonly double[] RegenerationCooldowns = [2.0, 1.5, 1.0, 0.75];
    public static readonly double[] IntentBubbleCooldowns = [1.5, 1.0, 0.75, 0.5];
    public static readonly double[] IntentCooldowns = IntentBubbleCooldowns;
    public static readonly int[] HourlyCaps = [120, 300, 700, 1200];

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
