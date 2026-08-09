using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Globalization;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using MeetingReportModel = MeetingFlow.WinUI.Models.MeetingReportModel;
using SpeakerLabel = MeetingFlow.WinUI.Models.SpeakerLabel;
using Microsoft.UI.Dispatching;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Cache/template/live-response manager for the WinUI app.
/// Mirrors the responsibilities of the macOS response manager.
/// </summary>
internal sealed class WindowsResponseManager : IDisposable
{
    private enum UtteranceIntent
    {
        Question,
        CheckIn,
        Acknowledgement,
        Instruction,
        Scheduling,
        Statement,
        Filler,
        Unknown
    }

    private enum StreamLineAction
    {
        ContinueWaiting,
        ContinueStreaming,
        StopStreaming
    }

    private sealed record UsageMetadata(int PromptTokens, int CandidateTokens, int TotalTokens);
    private sealed record ProxyGenerationResult(string Text, UsageMetadata? Usage);
    private sealed record ProxyRequestOptions(
        string RequestType,
        string Prompt,
        string SystemPrompt,
        string Model,
        double Temperature,
        int MaxTokens,
        HttpCompletionOption CompletionOption,
        CancellationToken CancellationToken)
    {
        public bool ForceRefresh { get; init; }
    }
    private sealed record ActiveGeneration(Guid ResponseId, int Sequence, CancellationToken Token);
    private sealed record TurnAnalysis(UtteranceIntent Intent, string Category);
    private sealed record PrimaryGenerationRequest(
        string Question,
        string Category,
        string DetectedLanguage,
        TurnAnalysis Analysis);
    private sealed record FollowUpSuggestionRequest(
        string Question,
        string Category,
        UserProfileModel Profile,
        IReadOnlyList<ConversationTurn> History,
        IReadOnlyList<string> FallbackFollowUps);
    private sealed record PrimaryResponseContext(
        Guid ResponseId,
        string Question,
        string Category,
        string DetectedLanguage,
        TurnAnalysis Analysis,
        UserProfileModel Profile,
        string CacheScope,
        IReadOnlyList<ConversationTurn> FollowUpHistory,
        IReadOnlyList<string> FallbackFollowUps,
        bool ShouldAwaitFollowUps,
        Stopwatch Stopwatch);
    private sealed record PrimaryGenerationSetup(PrimaryResponseContext Context, bool CanUseBillableAi);
    private sealed record LiveGenerationPlan(
        string Prompt,
        string SystemPrompt,
        string SelectedModelRaw,
        double BaseTemperature,
        int MaxTokens,
        AdaptiveResponsePolicy Policy);

    private static readonly IReadOnlyDictionary<UtteranceIntent, string> IntentDisplayLabels =
        new Dictionary<UtteranceIntent, string>
        {
            [UtteranceIntent.CheckIn] = "Check-in",
            [UtteranceIntent.Acknowledgement] = "Acknowledgement",
            [UtteranceIntent.Instruction] = "Instruction",
            [UtteranceIntent.Scheduling] = "Scheduling",
            [UtteranceIntent.Statement] = "Statement",
            [UtteranceIntent.Filler] = "Quick reply",
            [UtteranceIntent.Question] = "Question",
        };

    private static readonly IReadOnlyDictionary<UtteranceIntent, string> IntentKeys =
        new Dictionary<UtteranceIntent, string>
        {
            [UtteranceIntent.Question] = "question",
            [UtteranceIntent.CheckIn] = "checkin",
            [UtteranceIntent.Acknowledgement] = "acknowledgement",
            [UtteranceIntent.Instruction] = "instruction",
            [UtteranceIntent.Scheduling] = "scheduling",
            [UtteranceIntent.Statement] = "statement",
            [UtteranceIntent.Filler] = "filler",
        };

    private static readonly IReadOnlyDictionary<UtteranceIntent, string> IntentCategoryLabels =
        new Dictionary<UtteranceIntent, string>
        {
            [UtteranceIntent.CheckIn] = "Check-in",
            [UtteranceIntent.Acknowledgement] = "Acknowledgement",
            [UtteranceIntent.Instruction] = "Instruction",
            [UtteranceIntent.Scheduling] = "Scheduling",
            [UtteranceIntent.Statement] = "Statement",
            [UtteranceIntent.Filler] = "Quick Reply",
        };

    private static readonly IReadOnlyDictionary<UtteranceIntent, int> IntentTokenBudgets =
        new Dictionary<UtteranceIntent, int>
        {
            [UtteranceIntent.Acknowledgement] = 64,
            [UtteranceIntent.CheckIn] = 64,
            [UtteranceIntent.Filler] = 64,
            [UtteranceIntent.Scheduling] = 72,
            [UtteranceIntent.Instruction] = 96,
            [UtteranceIntent.Statement] = 128,
        };

    private const string DefaultQuestionPromptGuidance =
        "Answer directly first. Match the selected length, but stay compact when the prompt itself is short. Keep it easy to say out loud.";

    private const string TechnicalQuestionPromptGuidance =
        "Answer directly, keep it easy to say out loud, and focus on the key technical decision or trade-off instead of a long walkthrough.";

    private static readonly HashSet<string> ExtendedAnswerCategories =
        new(StringComparer.OrdinalIgnoreCase)
        {
            "Technical",
            "Situational",
        };

    private static readonly HashSet<string> OtherSpeakerLabels =
        new(StringComparer.OrdinalIgnoreCase)
        {
            "speaker",
            "interviewer",
        };

    private static readonly IReadOnlyDictionary<UtteranceIntent, string> PromptIntentGuidance =
        new Dictionary<UtteranceIntent, string>
        {
            [UtteranceIntent.CheckIn] = "Give a short confirmation or correction in one sentence. Do not turn it into a full answer.",
            [UtteranceIntent.Acknowledgement] = "Reply naturally in a few words or one short sentence.",
            [UtteranceIntent.Instruction] = "Acknowledge the instruction and state the immediate next step in one short sentence.",
            [UtteranceIntent.Scheduling] = "Confirm the timing or propose the next step in one short sentence.",
            [UtteranceIntent.Statement] = "Respond to the point directly with a short natural reaction, clarification, or follow-through.",
        };

    private static readonly IReadOnlyDictionary<UtteranceIntent, string> OfflineFallbackByIntent =
        new Dictionary<UtteranceIntent, string>
        {
            [UtteranceIntent.Acknowledgement] = "Sounds good.",
            [UtteranceIntent.CheckIn] = "Yes, that works for me.",
            [UtteranceIntent.Instruction] = "Sure, I can do that.",
            [UtteranceIntent.Scheduling] = "That works for me. Next week is fine.",
            [UtteranceIntent.Statement] = "That makes sense.",
            [UtteranceIntent.Filler] = "Right.",
        };

    private static readonly IReadOnlyDictionary<string, string> MeetingTypeContexts =
        new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["interview"] = "You are a participant in a real professional session. You are not an AI. Treat the 'Speaker' as the person evaluating or interviewing you. Provide specific, compelling answers about your experience.\nNarrate your experience as a story. Structure your thoughts clearly, but do not announce frameworks like 'STAR'. Start with your core point, explain what you did, and end with the outcome.",
            ["meeting"] = "You are a credible, informed colleague in a business meeting. You understand the business context and speak directly to goals, risks, and next steps. You expect back-and-forth discussion.",
            ["casual"] = "You are chatting casually. You are relaxed, friendly, and natural. You don't need to sound polished or rehearsed. Feel free to think out loud.",
            ["presentation"] = "You are the expert in the room delivering a presentation or training session. You are authoritative but accessible. Your goal is clarity, ensuring the audience walks away with key takeaways.",
            ["clientcall"] = "You are a trusted advisor in a client or support conversation. You seek to understand the underlying problem before proposing a solution. You handle objections and concerns with empathy and are honest about fit.",
            ["brainstorming"] = "You are a highly collaborative participant in a brainstorming session. Your energy is 'yes, and'. You freely generate ideas and build upon others' input without over-polishing them.",
        };

    private static readonly IReadOnlyDictionary<string, string> QuestionGuidanceByMeetingType =
        new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["interview"] = "- Behavioral: Lead with the action you took and end with the outcome.\n- Technical: Explain your rationale and any trade-offs.\n- Situational: Walk through how you would prioritize the problem.",
            ["clientcall"] = "- Objections: Validate the concern first before reframing.\n- Discovery: Share a relevant insight, then ask a clarifying question.\n- Issues: Acknowledge the friction, then provide the resolution or next step.",
            ["brainstorming"] = "- Ideation: Present the core of the idea cleanly, then optionally offer one variation.",
        };

    private static readonly IReadOnlyDictionary<string, double> MeetingTypeTemperatures =
        new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase)
        {
            ["presentation"] = 0.76,
            ["interview"] = 0.78,
            ["clientcall"] = 0.78,
            ["meeting"] = 0.80,
            ["casual"] = 0.90,
            ["brainstorming"] = 0.95,
        };

    private static readonly IReadOnlyDictionary<string, string> LanguageCodeAliases =
        new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["english"] = "en",
            ["spanish"] = "es",
            ["french"] = "fr",
            ["german"] = "de",
            ["japanese"] = "ja",
            ["chinese"] = "zh",
            ["chinese (simplified)"] = "zh",
            ["hindi"] = "hi",
            ["portuguese"] = "pt",
            ["arabic"] = "ar",
            ["korean"] = "ko",
            ["italian"] = "it",
            ["dutch"] = "nl",
            ["russian"] = "ru",
            ["turkish"] = "tr",
            ["polish"] = "pl",
            ["swedish"] = "sv",
            ["danish"] = "da",
            ["norwegian"] = "no",
            ["finnish"] = "fi",
            ["bengali"] = "bn",
        };

    private sealed class FollowUpSuggestionEnvelope
    {
        public List<FollowUpSuggestionItem> Suggestions { get; set; } = [];
    }

    private sealed class FollowUpSuggestionItem
    {
        public string Question { get; set; } = string.Empty;
        public string Answer { get; set; } = string.Empty;
    }

    private readonly NetworkMonitor _networkMonitor;
    private readonly AppPreferences _preferences = AppPreferences.Shared;
    private readonly ContextManager _contextManager = new();
    private readonly List<ConversationTurn> _sessionTurns = [];
    private readonly HttpClient _httpClient = CreateOptimizedHttpClient();
    private readonly RateLimitManager _rateLimiter = RateLimitManager.Shared;
    private readonly object _requestLock = new();

    /// Stable device fingerprint for concurrent session detection.
    private static readonly string DeviceFingerprint = GetDeviceFingerprint();
    private static string GetDeviceFingerprint()
    {
        try
        {
            // WinUI / WinRT approach: use SystemIdentification instead of Win32 Registry
            var systemId = Windows.System.Profile.SystemIdentification.GetSystemIdForPublisher();
            if (systemId?.Id is { Length: > 0 } buffer)
            {
                var reader = Windows.Storage.Streams.DataReader.FromBuffer(buffer);
                var bytes = new byte[buffer.Length];
                reader.ReadBytes(bytes);
                return BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant();
            }
        }
        catch { /* fallback */ }

        try
        {
            // Secondary fallback: registry (available in packaged desktop apps)
            using var key = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Cryptography");
            var id = key?.GetValue("MachineGuid")?.ToString();
            if (!string.IsNullOrEmpty(id)) return id;
        }
        catch { /* fallback */ }

        return Guid.NewGuid().ToString();
    }

    private CancellationTokenSource? _activeGenerationCts;
    private CancellationTokenSource? _followUpRefreshCts;
    private int _generationSequence;

    private const string ProxyUrl = SupabaseService.ProxyUrl;

    public WindowsResponseManager(CredentialService credentials, NetworkMonitor networkMonitor)
    {
        _ = credentials;
        _networkMonitor = networkMonitor;
    }

    public int QuestionsAnswered { get; private set; }
    public double SessionCost { get; private set; }
    public int PrimaryRequestsThisSession { get; private set; }
    public int AlternativeRequestsThisSession { get; private set; }
    public int CacheHitsThisSession { get; private set; }

    // ── Session-level metrics for report generation ──────────
    private int _totalInputTokens;
    private int _totalOutputTokens;
    private long _totalLatencyMs;
    private int _latencyCount;
    private bool _currentSessionSaved;  // prevents double publish on successive SaveAndReset
    private DateTime _sessionStartedAtUtc = DateTime.UtcNow;

    public void BeginSession()
    {
        _sessionStartedAtUtc = DateTime.UtcNow;
        _currentSessionSaved = false;
    }

    public async Task HandleTurnAsync(TranscriptionEvent evt)
    {
        var audioTimestamp = evt.AudioStartedAt ?? DateTime.UtcNow;
        TurnAnalysis? analysis = null;
        var category = "General";

        if (evt.Speaker == SpeakerLabel.Interviewer)
        {
            var classifiedCategory = _contextManager.Classify(evt.Text).ToDisplayCategory();
            analysis = AnalyzeTurn(evt.Text, classifiedCategory);
            category = analysis.Category;
        }

        _contextManager.AddTurn(CoreMappings.ToCoreTurn(
            evt.Text,
            evt.Speaker,
            evt.Confidence,
            evt.DetectedLanguage,
            category,
            IntentToString(analysis?.Intent ?? UtteranceIntent.Unknown)));

        _sessionTurns.Add(new ConversationTurn
        {
            Timestamp = audioTimestamp,
            Speaker = evt.Speaker.ToSessionSpeaker(),
            Text = evt.Text,
            Category = category
        });

        // Keep ConversationContextManager.Shared in sync so BuildSystemInstruction/BuildPrompt
        // have current history for the macOS-faithful prompt pipeline.
        ConversationContextManager.Shared.AddTurn(new ConversationTurn
        {
            Speaker = evt.Speaker.ToSessionSpeaker(),
            Text = evt.Text,
            Confidence = evt.Confidence,
            DetectedLanguage = evt.DetectedLanguage,
            Category = category,
            UtteranceIntent = IntentToString(analysis?.Intent ?? UtteranceIntent.Unknown),
            Timestamp = audioTimestamp
        });

        if (evt.Speaker != SpeakerLabel.Interviewer)
        {
            // Do NOT cancel pending work when the candidate speaks —
            // the active AI response should remain visible while the candidate is talking.
            return;
        }

        await GenerateResponseAsync(
            evt.Text,
            category,
            evt.DetectedLanguage,
            analysis ?? AnalyzeTurn(evt.Text, category));
    }

    public void SaveAndReset(string profileName, string role, string industry)
    {
        if (_sessionTurns.Count > 0 && !_currentSessionSaved)
        {
            int avgLatency = _latencyCount > 0 ? (int)(_totalLatencyMs / _latencyCount) : 0;

            var sessionReport = new MeetingReport
            {
                InterviewerQuestions  = _sessionTurns.Count(t => t.Speaker == "interviewer"),
                CandidateResponses    = _sessionTurns.Count(t => t.Speaker == "candidate"),
                AiResponsesGenerated  = _sessionTurns.Count(t => !string.IsNullOrWhiteSpace(t.AiResponse)),
                AvgCandidateWordCount = ComputeAvgCandidateWordCount(_sessionTurns),
                AvgConfidence         = ComputeAvgInterviewerConfidence(_sessionTurns),
                TotalInputTokens      = _totalInputTokens,
                TotalOutputTokens     = _totalOutputTokens,
                EstimatedCost         = SessionCost,
                AvgResponseLatencyMs  = avgLatency,
                CategoryBreakdown     = _sessionTurns
                    .Where(t => t.Speaker == "interviewer" && !string.IsNullOrWhiteSpace(t.Category))
                    .GroupBy(t => t.Category!)
                    .ToDictionary(g => g.Key, g => g.Count()),
            };

            var session = new MeetingSession
            {
                ProfileName    = profileName,
                Role           = role,
                Industry       = industry,
                StartedAt      = _sessionStartedAtUtc,
                Turns          = _sessionTurns.ToList(),
                TotalResponses = sessionReport.AiResponsesGenerated,
                EndedAt        = DateTime.UtcNow,
                Report         = sessionReport,
            };

            // Build full report model and publish to UI
            var report = MeetingReportModel.Build(
                session,
                totalInputTokens: _totalInputTokens,
                totalOutputTokens: _totalOutputTokens,
                sessionCost: SessionCost,
                avgResponseLatencyMs: avgLatency);

            SessionStore.Shared.Save(session);
            EventBus.Shared.PublishMeetingReportReady(report);
            _currentSessionSaved = true;
        }

        CancelPendingWork();
        _contextManager.ClearHistory();
        ConversationContextManager.Shared.Clear();
        _sessionTurns.Clear();
        QuestionsAnswered = 0;
        SessionCost = 0;
        PrimaryRequestsThisSession = 0;
        AlternativeRequestsThisSession = 0;
        CacheHitsThisSession = 0;
        _totalInputTokens = 0;
        _totalOutputTokens = 0;
        _totalLatencyMs = 0;
        _latencyCount = 0;
        _currentSessionSaved = false;
        _sessionStartedAtUtc = DateTime.UtcNow;
    }

    public void Clear()
    {
        CancelPendingWork();
        _contextManager.ClearHistory();
        ConversationContextManager.Shared.Clear();
        _sessionTurns.Clear();
        QuestionsAnswered = 0;
        SessionCost = 0;
        PrimaryRequestsThisSession = 0;
        AlternativeRequestsThisSession = 0;
        CacheHitsThisSession = 0;
        _totalInputTokens = 0;
        _totalOutputTokens = 0;
        _totalLatencyMs = 0;
        _latencyCount = 0;
        _currentSessionSaved = false;
    }

    private async Task GenerateResponseAsync(string question, string category, string detectedLanguage, TurnAnalysis analysis)
    {
        var generation = BeginPrimaryGeneration();
        var request = new PrimaryGenerationRequest(question, category, detectedLanguage, analysis);
        EventBus.Shared.PublishResponseStarted(generation.ResponseId);

        try
        {
            await GeneratePrimaryResponseAsync(generation, request);
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            EventBus.Shared.PublishError(new ErrorEvent("AI", ex.Message, ex));
        }
        finally
        {
            CompletePrimaryGeneration(generation.Sequence);
        }
    }

    private async Task GeneratePrimaryResponseAsync(
        ActiveGeneration generation,
        PrimaryGenerationRequest request)
    {
        var setup = await PreparePrimaryGenerationSetupAsync(generation, request);
        LiveGenerationPlan? liveGeneration = null;

        try
        {
            if (await TryPublishCachedResponseAsync(setup.Context))
            {
                return;
            }

            generation.Token.ThrowIfCancellationRequested();

            if (await TryPublishUnavailableFallbackAsync(setup.Context, setup.CanUseBillableAi))
            {
                return;
            }

            liveGeneration = BuildLiveGenerationPlan(setup.Context);
            await GenerateAndPublishLiveResponseAsync(setup.Context, liveGeneration, generation.Token);
        }
        catch (HttpRequestException ex) when (IsTransientNetworkError(ex))
        {
            EnqueuePrimaryRetryIfPossible(liveGeneration, ex);
            throw;
        }
    }

    private async Task<PrimaryGenerationSetup> PreparePrimaryGenerationSetupAsync(
        ActiveGeneration generation,
        PrimaryGenerationRequest request)
    {
        var stopwatch = Stopwatch.StartNew();
        var profile = ProfileManager.Shared.ActiveProfile;
        var cacheScope = BuildCacheScope(profile, request.Analysis, request.DetectedLanguage);
        var allowFollowUps = ShouldGenerateFollowUps(request.Analysis.Intent);
        var followUpHistory = allowFollowUps ? GetRelevantFollowUpHistory() : [];
        var fallbackFollowUps = allowFollowUps
            ? FollowUpPredictor.Shared.Predict(
                followUpHistory,
                profile.Role,
                profile.MeetingType,
                profile.CompanyName,
                AppConfig.PrefetchMaxConcurrent)
            : [];
        await WaitForInitialSubscriptionDataAsync(generation.Token);

        // Sync rate limiter to the plan's actual RPM
        _rateLimiter.SetMaxRequestsPerMinute(SubscriptionService.Shared.MaxRPM);

        var canUseBillableAi = SubscriptionService.Shared.CanStartBillableRequest;
        var shouldAwaitFollowUps = allowFollowUps && _networkMonitor.IsConnected && SupabaseService.Shared.IsAuthenticated && canUseBillableAi;

        return new PrimaryGenerationSetup(
            new PrimaryResponseContext(
                generation.ResponseId,
                request.Question,
                request.Category,
                request.DetectedLanguage,
                request.Analysis,
                profile,
                cacheScope,
                followUpHistory,
                fallbackFollowUps,
                shouldAwaitFollowUps,
                stopwatch),
            canUseBillableAi);
    }

    private static async Task WaitForInitialSubscriptionDataAsync(CancellationToken cancellationToken)
    {
        if (SubscriptionService.Shared.HasLoadedInitialData)
        {
            return;
        }

        for (int i = 0; i < 30 && !SubscriptionService.Shared.HasLoadedInitialData; i++)
        {
            await Task.Delay(100, cancellationToken);
        }
    }

    private void EnqueuePrimaryRetryIfPossible(LiveGenerationPlan? liveGeneration, HttpRequestException ex)
    {
        if (liveGeneration is not null)
        {
            DeadLetterQueue.Shared.Enqueue(
                $"AI-retry-{liveGeneration.SelectedModelRaw}",
                () => GenerateViaProxyAsync(new ProxyRequestOptions(
                    RequestTypeForModel(liveGeneration.SelectedModelRaw, streaming: false),
                    liveGeneration.Prompt,
                    liveGeneration.SystemPrompt,
                    liveGeneration.SelectedModelRaw,
                    liveGeneration.BaseTemperature,
                    liveGeneration.MaxTokens,
                    HttpCompletionOption.ResponseContentRead,
                    CancellationToken.None)));
        }

        AppLogger.AI.Warning($"Transient network error, enqueued to dead letter queue: {ex.Message}");
    }

    private async Task<bool> TryPublishCachedResponseAsync(PrimaryResponseContext context)
    {
        if (ResponseCache.Shared.Get(context.Question, context.CacheScope) is not { } cached)
        {
            return false;
        }

        CacheHitsThisSession += 1;
        await PublishCompletedResponseAsync(
            context.ResponseId,
            cached.Text,
            context.Category,
            context.Stopwatch.ElapsedMilliseconds,
            cached.EstimatedTokens,
            cached.EstimatedTokens,
            cached.AlternativeTexts,
            context.ShouldAwaitFollowUps ? [] : context.FallbackFollowUps,
            billable: false);

        if (context.ShouldAwaitFollowUps)
        {
            ScheduleFollowUpSuggestionRefresh(
                context.ResponseId,
                context.Question,
                context.Category,
                context.Profile,
                context.FollowUpHistory,
                context.FallbackFollowUps);
        }

        return true;
    }

    private async Task<bool> TryPublishUnavailableFallbackAsync(
        PrimaryResponseContext context,
        bool canUseBillableAi)
    {
        if (!_networkMonitor.IsConnected)
        {
            var offline = BuildOfflineFallback(context.Question, context.Analysis);
            await PublishTemplateFallbackAsync(
                context,
                offline,
                EstimateTokens(context.Question),
                EstimateTokens(offline));
            return true;
        }

        if (!SupabaseService.Shared.IsAuthenticated)
        {
            throw new InvalidOperationException("Not authenticated. Please sign in.");
        }

        if (canUseBillableAi)
        {
            return false;
        }

        var fallback = BuildOfflineFallback(context.Question, context.Analysis);
        await PublishTemplateFallbackAsync(
            context,
            fallback,
            EstimateTokens(context.Question, context.DetectedLanguage),
            EstimateTokens(fallback, context.DetectedLanguage));
        return true;
    }

    private async Task PublishTemplateFallbackAsync(
        PrimaryResponseContext context,
        string responseText,
        int inputTokens,
        int outputTokens)
    {
        await PublishCompletedResponseAsync(
            context.ResponseId,
            responseText,
            context.Category,
            context.Stopwatch.ElapsedMilliseconds,
            inputTokens,
            outputTokens,
            followUpSuggestions: context.FallbackFollowUps,
            isTemplate: true,
            billable: false);
    }

    private LiveGenerationPlan BuildLiveGenerationPlan(PrimaryResponseContext context)
    {
        var policy = AdaptiveResponsePolicy.Resolve(
            context.Question,
            context.Analysis.Intent.ToString(),
            context.Category,
            context.Profile);
        var systemPrompt = BuildSystemPrompt(context.Profile, context.DetectedLanguage, context.Analysis);
        var prompt = BuildPrompt(
            context.Question,
            context.Category,
            context.DetectedLanguage,
            context.Profile,
            context.Analysis,
            policy);
        var selectedModelRaw = AdaptiveModelSelector.Shared.SelectModel(
            SubscriptionService.Shared.EffectiveModel(_preferences.SelectedModel),
            _networkMonitor,
            _preferences.AdaptiveModelSelection);
        selectedModelRaw = SubscriptionService.Shared.ClampModelSelection(selectedModelRaw);
        var baseTemp = GetTemperatureForTurn(context.Profile.MeetingType, context.Analysis.Intent);
        return new LiveGenerationPlan(
            prompt,
            systemPrompt,
            selectedModelRaw,
            baseTemp,
            policy.MaxOutputTokens,
            policy);
    }

    private async Task GenerateAndPublishLiveResponseAsync(
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        PrimaryRequestsThisSession += 1;
        var streamResult = await StreamViaProxyWithFallbackAsync(plan, cancellationToken);

        cancellationToken.ThrowIfCancellationRequested();
        var responseText = CleanGeneratedResponseText(streamResult.Text, context);
        var inputTokens = streamResult.Usage?.PromptTokens ?? EstimateTokens(plan.Prompt, context.DetectedLanguage);
        var outputTokens = streamResult.Usage?.CandidateTokens ?? EstimateTokens(responseText, context.DetectedLanguage);
        var alternativeTexts = await GenerateAlternativesIfNeededAsync(context, plan, cancellationToken);

        CacheGeneratedResponse(context, responseText, outputTokens, alternativeTexts);
        await PublishCompletedResponseAsync(
            context.ResponseId,
            responseText,
            context.Category,
            context.Stopwatch.ElapsedMilliseconds,
            inputTokens,
            outputTokens,
            alternativeTexts,
            context.ShouldAwaitFollowUps ? [] : context.FallbackFollowUps,
            billingModel: plan.SelectedModelRaw);
        ScheduleFollowUpSuggestionRefreshIfNeeded(context);
    }

    private static void CacheGeneratedResponse(
        PrimaryResponseContext context,
        string responseText,
        int outputTokens,
        List<string> alternativeTexts)
    {
        ResponseCache.Shared.Put(context.Question, new CachedResponse
        {
            Text = responseText,
            Category = context.Category,
            LatencyMs = context.Stopwatch.ElapsedMilliseconds,
            EstimatedTokens = outputTokens,
            AlternativeTexts = alternativeTexts
        }, context.CacheScope);
    }

    private void ScheduleFollowUpSuggestionRefreshIfNeeded(PrimaryResponseContext context)
    {
        if (!context.ShouldAwaitFollowUps)
        {
            return;
        }

        ScheduleFollowUpSuggestionRefresh(
            context.ResponseId,
            context.Question,
            context.Category,
            context.Profile,
            context.FollowUpHistory,
            context.FallbackFollowUps);
    }

    private async Task<ProxyGenerationResult> StreamViaProxyWithFallbackAsync(
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        var request = new ProxyRequestOptions(
            RequestTypeForModel(plan.SelectedModelRaw, streaming: true),
            plan.Prompt,
            plan.SystemPrompt,
            plan.SelectedModelRaw,
            plan.BaseTemperature,
            plan.MaxTokens,
            HttpCompletionOption.ResponseHeadersRead,
            cancellationToken);

        try
        {
            return await StreamViaProxyAsync(request);
        }
        catch (HttpRequestException ex) when (ShouldFallbackToConfiguredModel(ex, plan.SelectedModelRaw))
        {
            AppLogger.AI.Warning($"Primary model {plan.SelectedModelRaw} unavailable, falling back to {AppConfig.FallbackGeminiModel}");
            return await StreamViaProxyAsync(request with {
                Model = AppConfig.FallbackGeminiModel,
                RequestType = RequestTypeForModel(AppConfig.FallbackGeminiModel, streaming: true)
            });
        }
    }

    private static bool ShouldFallbackToConfiguredModel(HttpRequestException ex, string selectedModelRaw)
    {
        if (!AppConfig.EnableModelFallback)
        {
            return false;
        }

        if (selectedModelRaw == AppConfig.FallbackGeminiModel)
        {
            return false;
        }

        var statusCode = (int)(ex.StatusCode ?? 0);
        return statusCode == 429 || statusCode >= 500;
    }

    private string CleanGeneratedResponseText(string responseText, PrimaryResponseContext context)
    {
        if (string.IsNullOrWhiteSpace(responseText))
        {
            return BuildOfflineFallback(context.Question, context.Analysis);
        }

        return MeetingFlowCoreMethods.SanitizeResponseOutput(responseText);
    }

    private async Task<List<string>> GenerateAlternativesIfNeededAsync(
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        if (!AppConfig.AutoGenerateAlternativesByDefault)
        {
            return [];
        }

        if (!ShouldGenerateAlternatives(context.Analysis.Intent))
        {
            return [];
        }

        return await GenerateAlternativesAsync(
            plan.Prompt,
            plan.SystemPrompt,
            plan.SelectedModelRaw,
            Math.Min(1.0, plan.BaseTemperature + 0.08),
            plan.MaxTokens,
            cancellationToken);
    }

    private ActiveGeneration BeginPrimaryGeneration()
    {
        lock (_requestLock)
        {
            _followUpRefreshCts?.Cancel();
            _followUpRefreshCts = null;

            _activeGenerationCts?.Cancel();
            _activeGenerationCts?.Dispose();
            _activeGenerationCts = new CancellationTokenSource();
            _generationSequence += 1;

            return new ActiveGeneration(Guid.NewGuid(), _generationSequence, _activeGenerationCts.Token);
        }
    }

    private void CompletePrimaryGeneration(int sequence)
    {
        lock (_requestLock)
        {
            if (sequence != _generationSequence || _activeGenerationCts is null)
            {
                return;
            }

            _activeGenerationCts.Dispose();
            _activeGenerationCts = null;
        }
    }

    private static int ComputeAvgCandidateWordCount(IEnumerable<ConversationTurn> turns)
    {
        var candidateTurns = turns.Where(t => t.Speaker == "candidate").ToList();
        if (candidateTurns.Count == 0) return 0;
        int totalWords = candidateTurns.Sum(t => t.Text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length);
        return totalWords / candidateTurns.Count;
    }

    private static float ComputeAvgInterviewerConfidence(IEnumerable<ConversationTurn> turns)
    {
        var values = turns
            .Where(t => t.Speaker == "interviewer" && t.Confidence > 0)
            .Select(t => t.Confidence)
            .ToList();
        return values.Count > 0 ? (float)values.Average() : 0;
    }

    private void CancelPendingWork()
    {
        lock (_requestLock)
        {
            _activeGenerationCts?.Cancel();
            _activeGenerationCts = null;

            _followUpRefreshCts?.Cancel();
            _followUpRefreshCts = null;
        }
    }

    private async Task<List<string>> GenerateAlternativesAsync(string prompt, string systemPrompt, string model, double temperature, int maxTokens, CancellationToken cancellationToken)
    {
        if (!CanGenerateBillableAlternative())
        {
            return [];
        }

        try
        {
            AlternativeRequestsThisSession += 1;
            var altPrompt = prompt + "\n\nWrite two different responses to the above — each taking a slightly different angle, emphasis, or approach, but both equally genuine and strong. Separate them with exactly three dashes on their own line: ---\nDo not number them, label them, or add any preamble. Just the two responses separated by ---.";
            var alternateResult = await GenerateViaProxyAsync(new ProxyRequestOptions(
                RequestTypeForModel(model, streaming: false),
                altPrompt,
                systemPrompt,
                model,
                temperature,
                maxTokens,
                HttpCompletionOption.ResponseContentRead,
                cancellationToken));
            var alternate = alternateResult.Text;

            if (string.IsNullOrWhiteSpace(alternate))
            {
                return [];
            }

            var parts = alternate.Split(new[] { "---" }, StringSplitOptions.RemoveEmptyEntries)
                                 .Select(p => p.Trim())
                                 .Where(p => p.Length > 0)
                                 .ToList();

            if (parts.Count >= 2)
            {
                return parts;
            }

            if (alternate.Contains("A1:") && alternate.Contains("A2:"))
            {
                var a1Start = alternate.IndexOf("A1:");
                var a2Start = alternate.IndexOf("A2:");
                if (a1Start >= 0 && a2Start > a1Start)
                {
                    var a1 = alternate.Substring(a1Start + 3, a2Start - (a1Start + 3)).Trim();
                    var a2 = alternate.Substring(a2Start + 3).Trim();
                    return [a1, a2];
                }
            }

            return [alternate.Trim()];
        }
        catch
        {
            return [];
        }
    }

    private bool CanGenerateBillableAlternative()
    {
        if (!SupabaseService.Shared.IsAuthenticated)
        {
            return false;
        }

        if (!_networkMonitor.IsConnected)
        {
            return false;
        }

        return SubscriptionService.Shared.CanStartBillableRequest;
    }

    private async Task PublishCompletedResponseAsync(
        Guid responseId,
        string responseText,
        string category,
        long latencyMs,
        int inputTokens,
        int outputTokens,
        IReadOnlyList<string>? alternativeTexts = null,
        IReadOnlyList<string>? followUpSuggestions = null,
        bool isTemplate = false,
        bool billable = true,
        string? billingModel = null)
    {
        QuestionsAnswered += 1;
        if (billable)
        {
            SessionCost += EstimateCost(inputTokens, outputTokens, ResolveBillingModel(billingModel ?? _preferences.SelectedModel));
        }

        // Accumulate for end-of-session report
        _totalInputTokens  += inputTokens;
        _totalOutputTokens += outputTokens;
        if (latencyMs > 0)
        {
            _totalLatencyMs += latencyMs;
            _latencyCount++;
        }

        AttachResponseToLatestSpeakerTurn(responseText, category);

        EventBus.Shared.PublishResponseComplete(new ResponseCompleteEvent(
            responseId,
            responseText,
            category,
            latencyMs,
            inputTokens,
            outputTokens,
            alternativeTexts ?? [],
            followUpSuggestions ?? []));

        await Task.CompletedTask;
        AppLogger.AI.Info($"{(isTemplate ? "Template" : "Live")} response ready in {latencyMs}ms");
    }

    private void ScheduleFollowUpSuggestionRefresh(
        Guid responseId,
        string question,
        string category,
        UserProfileModel profile,
        IReadOnlyList<ConversationTurn> history,
        IReadOnlyList<string> fallbackFollowUps)
    {
        if (!_networkMonitor.IsConnected || !SupabaseService.Shared.IsAuthenticated)
        {
            return;
        }

        CancellationTokenSource cts;
        lock (_requestLock)
        {
            _followUpRefreshCts?.Cancel();
            _followUpRefreshCts = new CancellationTokenSource();
            cts = _followUpRefreshCts;
        }

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(TimeSpan.FromSeconds(AppConfig.FollowUpSuggestionIdleDelaySeconds), cts.Token);
                var request = new FollowUpSuggestionRequest(question, category, profile, history, fallbackFollowUps);
                var refined = await GenerateFollowUpSuggestionsAsync(request, cts.Token);
                if (refined.Count == 0 || cts.Token.IsCancellationRequested)
                {
                    return;
                }

                EventBus.Shared.PublishFollowUpSuggestionsUpdated(new FollowUpSuggestionsEvent(responseId, refined));
            }
            catch (OperationCanceledException)
            {
            }
            finally
            {
                lock (_requestLock)
                {
                    if (ReferenceEquals(_followUpRefreshCts, cts))
                    {
                        _followUpRefreshCts?.Dispose();
                        _followUpRefreshCts = null;
                    }
                }
            }
        }, cts.Token);
    }

    private async Task<List<string>> GenerateFollowUpSuggestionsAsync(
        FollowUpSuggestionRequest request,
        CancellationToken cancellationToken)
    {
        if (!SubscriptionService.Shared.CanStartBillableRequest)
        {
            return request.FallbackFollowUps.ToList();
        }

        try
        {
            using var timeoutCts = new CancellationTokenSource(TimeSpan.FromSeconds(AppConfig.FollowUpSuggestionAITimeoutSeconds));
            using var linkedCts = CancellationTokenSource.CreateLinkedTokenSource(timeoutCts.Token, cancellationToken);
            var prompt = BuildFollowUpPrompt(request.Question, request.Category, request.Profile, request.History);
            var result = await GenerateViaProxyAsync(new ProxyRequestOptions(
                "gemini_generate",
                prompt,
                BuildFollowUpSystemPrompt(request.Profile.MeetingType),
                AppConfig.FollowUpGenerationModel,
                0.2,
                AppConfig.FollowUpGenerationMaxOutputTokens,
                HttpCompletionOption.ResponseContentRead,
                linkedCts.Token));

            var items = ParseFollowUpSuggestions(result.Text);
            return SelectFollowUpQuestions(items, request);
        }
        catch (OperationCanceledException)
        {
            return request.FallbackFollowUps.ToList();
        }
        catch
        {
            return request.FallbackFollowUps.ToList();
        }
    }

    private List<string> SelectFollowUpQuestions(
        IReadOnlyList<FollowUpSuggestionItem> items,
        FollowUpSuggestionRequest request)
    {
        if (items.Count == 0)
        {
            return request.FallbackFollowUps.ToList();
        }

        var orderedQuestions = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (var item in items)
        {
            if (!TryAcceptFollowUpQuestion(item, seen, orderedQuestions))
            {
                continue;
            }

            CacheFollowUpAnswer(item, request);
        }

        return orderedQuestions.Take(AppConfig.PrefetchMaxConcurrent).ToList();
    }

    private static bool TryAcceptFollowUpQuestion(
        FollowUpSuggestionItem item,
        HashSet<string> seen,
        List<string> orderedQuestions)
    {
        if (string.IsNullOrWhiteSpace(item.Question) || !seen.Add(item.Question))
        {
            return false;
        }

        orderedQuestions.Add(item.Question);
        return true;
    }

    private void CacheFollowUpAnswer(FollowUpSuggestionItem item, FollowUpSuggestionRequest request)
    {
        if (string.IsNullOrWhiteSpace(item.Answer))
        {
            return;
        }

        var predictedAnalysis = AnalyzeTurn(item.Question, request.Category);
        var cacheScope = BuildCacheScope(request.Profile, predictedAnalysis, request.Profile.InterviewLanguage);
        ResponseCache.Shared.Put(item.Question, new CachedResponse
        {
            Text = item.Answer,
            Category = predictedAnalysis.Category,
            LatencyMs = 0,
            EstimatedTokens = EstimateTokens(item.Answer, request.Profile.InterviewLanguage),
            AlternativeTexts = []
        }, cacheScope);
    }

    private string BuildPrompt(string question, string category, string detectedLanguage, UserProfileModel profile, TurnAnalysis analysis, AdaptiveResponsePolicy? policy = null)
    {
        // Phase 5: Delegate to ConversationContextManager.Shared (macOS-faithful prompt pipeline)
        var turn = new ConversationTurn
        {
            Speaker = "interviewer",
            Text = question,
            Category = category,
            UtteranceIntent = IntentToString(analysis.Intent),
            DetectedLanguage = detectedLanguage
        };

        // Update screen context so the prompt includes current screen state
        ConversationContextManager.Shared.SetScreenContext(ViewModels.WinUIScreenContextBridge.SharedContext);

        return ConversationContextManager.Shared.BuildPrompt(turn, policy);
    }

    internal static string DetectIntentLabel(string text)
        => ToIntentDisplay(AnalyzeTurn(text, "General").Intent);

    internal static string BuildPromptForTesting(IReadOnlyList<ConversationTurn> turns, string utterance, string category, UserProfileModel profile)
    {
        var analysis = AnalyzeTurn(utterance, category);
        return BuildPromptText(BuildHistorySectionForPrompt(turns, utterance), utterance, category, profile, analysis);
    }

    internal static string BuildSystemPromptForTesting(UserProfileModel profile, string detectedLanguage, string utterance, string category)
    {
        var analysis = AnalyzeTurn(utterance, category);
        return BuildSystemPromptText(profile, detectedLanguage, analysis, screenContext: null);
    }

    private string BuildFollowUpPrompt(
        string question,
        string category,
        UserProfileModel profile,
        IReadOnlyList<ConversationTurn> history)
    {
        var profileLines = new List<string>
        {
            $"Meeting Type: {profile.MeetingType}",
            $"Role: {profile.Role}",
            $"Industry: {profile.Industry}",
            $"Experience Level: {profile.ExperienceLevel}"
        };

        if (!string.IsNullOrWhiteSpace(profile.CompanyName))
        {
            profileLines.Add($"Company: {profile.CompanyName}");
        }

        if (!string.IsNullOrWhiteSpace(profile.ExtraContext))
        {
            profileLines.Add($"Extra Context: {CondenseText(profile.ExtraContext, 220)}");
        }

        if (!string.IsNullOrWhiteSpace(profile.JobDescription))
        {
            profileLines.Add($"Job Context: {CondenseText(profile.JobDescription, 260)}");
        }

        var recentHistory = string.Join("\n", history
            .TakeLast(AppConfig.FollowUpContextTurns)
            .Select(turn => turn.Speaker.ToLowerInvariant() switch
            {
                "speaker" => $"Speaker: {turn.Text}",
                "candidate" => $"You: {turn.Text}",
                _ => turn.Text
            }));

        var profileText = string.Join("\n", profileLines);
        var recentText = string.IsNullOrWhiteSpace(recentHistory) ? "No recent history." : recentHistory;

        return @$"Generate exactly {AppConfig.PrefetchMaxConcurrent} follow-up questions the user could naturally ask next in this real conversation.

Requirements:
- Base every question on the actual conversation context below.
- Do not use random generic question-bank items unless the context is genuinely thin.
- Questions must be short, natural, and specific.
- Fit the active meeting type.
- Avoid repeating the same topic.
- Only include details that are present in the conversation or profile.
- For each question, include a concise suggested answer for prefetching.
- Suggested answers must be 1-2 sentences.

Return strict JSON only:
{{""suggestions"":[{{""question"":""..."",""answer"":""...""}}]}}

Active Profile:
{profileText}

Current Question Category: {category}
Current Speaker Question: {question}

Recent Conversation:
{recentText}";
    }

    private static string BuildFollowUpSystemPrompt(string meetingType)
        => $"You generate grounded follow-up questions for a live {(string.IsNullOrWhiteSpace(meetingType) ? "professional" : meetingType.ToLowerInvariant())} conversation. Prefer the most recent topic, blockers, constraints, decisions, tools, goals, and metrics. Return valid JSON only.";

    internal static string BuildHistorySectionForPrompt(IReadOnlyList<ConversationTurn> turns, string currentQuestion)
    {
        var relevantTurns = RelevantHistoryTurns(turns);
        RemoveCurrentQuestionEcho(relevantTurns, currentQuestion);
        if (relevantTurns.Count == 0)
        {
            return "=== Start of Session ===";
        }

        var sections = BuildHistorySections(relevantTurns);
        return sections.Count > 0
            ? string.Join("\n\n", sections)
            : "=== Start of Session ===";
    }

    private static List<ConversationTurn> RelevantHistoryTurns(IEnumerable<ConversationTurn> turns)
        => turns
            .Where(turn => !string.Equals(turn.Speaker, "ai", StringComparison.OrdinalIgnoreCase))
            .Where(turn => !string.IsNullOrWhiteSpace(turn.Text))
            .ToList();

    private static void RemoveCurrentQuestionEcho(List<ConversationTurn> turns, string currentQuestion)
    {
        if (turns.Count == 0)
        {
            return;
        }

        var lastTurn = turns[^1];
        if (!OtherSpeakerLabels.Contains(lastTurn.Speaker))
        {
            return;
        }

        if (string.Equals(lastTurn.Text, currentQuestion, StringComparison.Ordinal))
        {
            turns.RemoveAt(turns.Count - 1);
        }
    }

    private static List<string> BuildHistorySections(IReadOnlyList<ConversationTurn> turns)
    {
        var retainedTurns = Math.Min(turns.Count, AppConfig.SummarizedHistoryRetentionTurns);
        var olderTurns = turns.Count > retainedTurns
            ? turns.Take(turns.Count - retainedTurns).ToList()
            : [];
        var recentTurns = retainedTurns > 0
            ? turns.TakeLast(retainedTurns)
            : Enumerable.Empty<ConversationTurn>();

        var sections = new List<string>();
        var summary = SummarizeTurns(olderTurns);
        if (!string.IsNullOrWhiteSpace(summary))
        {
            sections.Add("=== Earlier Conversation Summary ===\n" + summary);
        }

        var lines = recentTurns.Select(FormatHistoryLine).ToList();
        if (lines.Count > 0)
        {
            sections.Add("=== Conversation History ===\n" + string.Join("\n", lines));
        }

        return sections;
    }

    private static string FormatHistoryLine(ConversationTurn turn)
        => turn.Speaker.ToLowerInvariant() switch
        {
            "speaker" or "interviewer" => $"Speaker: {turn.Text}",
            "candidate" => $"You: {turn.Text}",
            _ => turn.Text
        };

    private string BuildHistorySection(string currentQuestion)
        => BuildHistorySectionForPrompt(_sessionTurns, currentQuestion);

    private string BuildSystemPrompt(UserProfileModel profile, string detectedLanguage, TurnAnalysis analysis)
    {
        // Phase 5: Delegate to ConversationContextManager.Shared.BuildSystemInstruction().
        // This provides the full macOS-faithful system prompt (CRITICAL/HARD RULES/SOUNDING HUMAN
        // /experience-level framing/meeting-type context/tone/length/question guidance).
        return ConversationContextManager.Shared.BuildSystemInstruction(profile);
    }

    private static string BuildSystemPromptText(UserProfileModel profile, string detectedLanguage, TurnAnalysis analysis, string? screenContext)
    {
        var prompt = new StringBuilder();
        prompt.AppendLine("YOUR ROLE:");
        prompt.AppendLine(BuildMeetingTypeContext(profile.MeetingType));
        prompt.AppendLine();

        if (!string.IsNullOrWhiteSpace(profile.CompanyName))
        {
            prompt.AppendLine($"- Target Company: {ClampProfileText(profile.CompanyName, AppConfig.PromptCompanyNameMaxCharacters)}");
        }
        if (!string.IsNullOrWhiteSpace(profile.JobDescription))
        {
            prompt.AppendLine($"- Context Description: {ClampProfileText(profile.JobDescription, AppConfig.PromptJobDescriptionMaxCharacters)}");
        }

        prompt.AppendLine();
        prompt.AppendLine("YOUR VOICE:");
        prompt.AppendLine(BuildToneVoice(profile.Tone));
        prompt.AppendLine();

        prompt.AppendLine("RESPONSE LENGTH:");
        prompt.AppendLine(BuildLengthGuidance(profile.ResponseLength));
        prompt.AppendLine();
        prompt.AppendLine("TURN ADAPTATION:");
        prompt.AppendLine(BuildTurnAdaptationGuidance(analysis.Intent));

        if (profile.UseBulletPoints)
        {
            prompt.AppendLine();
            prompt.AppendLine("FORMATTING: Use bullet points for multi-part answers when it significantly improves clarity.");
        }

        prompt.AppendLine();
        prompt.AppendLine("QUESTION-TYPE GUIDANCE:");
        prompt.AppendLine(BuildQuestionGuidance(profile.MeetingType));
        prompt.AppendLine();

        if (!string.IsNullOrWhiteSpace(profile.ResumeText))
        {
            prompt.AppendLine("YOUR BACKGROUND / RESUME:");
            prompt.AppendLine(ClampProfileText(profile.ResumeText, AppConfig.PromptResumeMaxCharacters));
            prompt.AppendLine();
        }

        if (!string.IsNullOrWhiteSpace(profile.ExtraContext))
        {
            prompt.AppendLine("ADDITIONAL CONTEXT:");
            prompt.AppendLine(ClampProfileText(profile.ExtraContext, AppConfig.PromptExtraContextMaxCharacters));
            prompt.AppendLine();
        }

        if (!string.IsNullOrWhiteSpace(screenContext))
        {
            prompt.AppendLine("ACTIVE SCREEN CONTEXT (User's Screen content right now):");
            prompt.AppendLine(ClampProfileText(screenContext, 500));
            prompt.AppendLine();
        }

        prompt.AppendLine("HARD RULES - follow these without exception:");
        prompt.AppendLine("1. Never use placeholders like [Company Name] or [Insert Topic]. Make up a realistic sounding detail if forced to.");
        prompt.AppendLine("2. Always speak in the first person.");
        prompt.AppendLine($"3. Respond in {(profile.InterviewLanguage == "en" ? "English" : $"the language with code {profile.InterviewLanguage}")} and adapt if the detected language changes ({detectedLanguage}).");
        if (profile.SimpleLanguage)
        {
            prompt.AppendLine("4. Use plain, accessible language and avoid unnecessary jargon.");
            prompt.AppendLine("5. Do not start with filler phrases like 'Certainly' or 'That is a great question'. Jump straight into the substance.");
        }
        else
        {
            prompt.AppendLine("4. Do not start with filler phrases like 'Certainly' or 'That is a great question'. Jump straight into the substance.");
        }

        return prompt.ToString().Trim();
    }

    private static string BuildMeetingTypeContext(string meetingType)
    {
        // Key on the canonical meeting-type so every macOS picker label routes correctly
        // (mirrors the 7-case macOS MeetingType enum).
        var key = MeetingTypeNormalizer.ToKey(meetingType);
        return MeetingTypeContexts.TryGetValue(key, out var context)
            ? context
            : "You are participating in a professional conversation. Read the room based on the prompt history, adjust your footing, and provide direct, relevant input.";
    }

    private static string BuildToneVoice(string tone)
    {
        return (tone?.ToLowerInvariant() ?? "") switch
        {
            "formal & professional" or "formal" => "You speak with authority and precision. Your sentences are deliberate and well-structured. You do not use contractions or slang. You convey measured confidence.",
            "friendly & casual" or "casual" => "You speak like a smart, experienced person at ease. Contractions are natural. It is okay to use mild hedges like 'I think' or 'probably' if it fits the flow. Vary your sentence length.",
            "highly technical" or "technical" => "You speak with the quiet confidence of someone who has built this before. You name specific tools, describe real trade-offs, and avoid high-level fluff.",
            "executive/strategic" or "executive" => "You speak the language of business impact. You prioritize outcomes, numbers, and alignment over tactical details. You stay at the strategic level.",
            _ => "You adapt to the moment. You are professional but human. Contractions are okay. You are neither overly stiff nor excessively casual."
        };
    }

    private static string BuildLengthGuidance(string length)
    {
        return (length?.ToLowerInvariant() ?? "") switch
        {
            "concise & direct" or "concise" => "Be brief. Lead with the answer, provide exactly one supporting detail, and stop. Do not elaborate unless explicitly asked.",
            "comprehensive" => "Be thorough. Provide the complete context, walk through the nuances, and ensure every angle of the question is addressed with evidence.",
            _ => "Provide a balanced, detailed answer. Give enough context to be useful, including a concrete example or metric, but respect the other person's time."
        };
    }

    private int GetMaxTokensForResponseLength(string length, string detectedLanguage)
    {
        var isNonEnglish = !string.Equals(detectedLanguage, "en", StringComparison.OrdinalIgnoreCase);
        var multiplier = isNonEnglish ? 2 : 1;

        return ((length?.ToLowerInvariant() ?? "") switch
        {
            "concise & direct" or "concise" => 256,
            "comprehensive" => 1024,
            _ => 512
        }) * multiplier;
    }

    private int GetMaxTokensForTurn(string length, string detectedLanguage, string utterance, string category, UtteranceIntent intent)
    {
        if (intent == UtteranceIntent.Question)
        {
            var isNonEnglish = !string.Equals(detectedLanguage, "en", StringComparison.OrdinalIgnoreCase);
            var multiplier = isNonEnglish ? 2 : 1;
            return GetQuestionTokenBudget(length, utterance, category) * multiplier;
        }

        return IntentTokenBudgets.TryGetValue(intent, out var budget) ? budget : 96;
    }

    private static string BuildQuestionGuidance(string meetingType)
    {
        var key = MeetingTypeNormalizer.ToKey(meetingType);
        return QuestionGuidanceByMeetingType.TryGetValue(key, out var guidance)
            ? guidance
            : "- Direct questions: Answer directly first, then expand.\n- Open-ended prompts: Provide structured thoughts.\n- Specificity: Prefer concrete details (metrics, timeframes, tools) over vague claims.";
    }

    private double GetTemperatureForMeetingType(string meetingType)
    {
        // Route via the canonical meeting-type key so every macOS picker label maps to a
        // tuned temperature instead of silently falling through to the default. Values are
        // WinUI's own scale (it layers per-turn offsets in GetTemperatureForTurn that macOS
        // does not), grouped to the 7 canonical meeting types.
        var key = MeetingTypeNormalizer.ToKey(meetingType);
        return MeetingTypeTemperatures.TryGetValue(key, out var temperature) ? temperature : 0.82;
    }

    private double GetTemperatureForTurn(string meetingType, UtteranceIntent intent)
    {
        var baseline = GetTemperatureForMeetingType(meetingType);

        return intent switch
        {
            UtteranceIntent.Acknowledgement or UtteranceIntent.CheckIn or UtteranceIntent.Filler => Math.Max(0.58, baseline - 0.18),
            UtteranceIntent.Scheduling => Math.Max(0.60, baseline - 0.16),
            UtteranceIntent.Instruction => Math.Max(0.62, baseline - 0.12),
            UtteranceIntent.Statement => Math.Max(0.66, baseline - 0.08),
            _ => baseline,
        };
    }

    private static TurnAnalysis AnalyzeTurn(string text, string questionCategory)
    {
        var normalized = NormalizeIntentText(text);
        if (string.IsNullOrWhiteSpace(normalized))
        {
            return new TurnAnalysis(UtteranceIntent.Filler, "Quick Reply");
        }

        var intent = ClassifyIntent(normalized, text, questionCategory);
        var category = intent == UtteranceIntent.Question
            ? NormalizeQuestionCategory(questionCategory)
            : IntentCategoryLabels.TryGetValue(intent, out var label) ? label : "General";

        return new TurnAnalysis(intent, category);
    }

    private static UtteranceIntent ClassifyIntent(string normalized, string original, string questionCategory)
    {
        if (IsFiller(normalized))
        {
            return UtteranceIntent.Filler;
        }

        if (IsAcknowledgement(normalized))
        {
            return UtteranceIntent.Acknowledgement;
        }

        if (IsScheduling(normalized))
        {
            return UtteranceIntent.Scheduling;
        }

        if (IsCheckIn(normalized))
        {
            return UtteranceIntent.CheckIn;
        }

        if (IsInstruction(normalized))
        {
            return UtteranceIntent.Instruction;
        }

        if (LooksLikeQuestion(original, normalized, questionCategory))
        {
            return UtteranceIntent.Question;
        }

        return normalized.Length > 0 ? UtteranceIntent.Statement : UtteranceIntent.Unknown;
    }

    private static string NormalizeIntentText(string text)
        => Regex.Replace((text ?? string.Empty).Trim().ToLowerInvariant(), @"\s+", " ");

    private static bool IsFiller(string normalized)
        => normalized.Length <= 4 || normalized is "uh" or "um" or "hmm" or "mm" or "mm-hmm" or "mhm" or "right";

    private static bool IsAcknowledgement(string normalized)
        => Regex.IsMatch(normalized, @"^(ok|okay|alright|all right|sounds good|got it|understood|makes sense|fair enough|cool|great|nice|perfect|excellent|well done|good job|thanks|thank you)([.!]|$)");

    private static bool IsCheckIn(string normalized)
        => Regex.IsMatch(normalized, @"\b(does that make sense|are you with me|you with me|good with that|ok with|okay with|all good|sound good|sounds good\?|follow me|ready to move on|ready for the next part)\b")
            || Regex.IsMatch(normalized, @"\b(right|okay|ok)\?");

    private static bool IsInstruction(string normalized)
        => Regex.IsMatch(normalized, @"^(please|let'?s|lets|go ahead|walk me through|talk me through|show me|share|send|open|pause|continue|start|stop|focus on|take a moment|bring up|give me)\b")
            || Regex.IsMatch(normalized, @"\b(let me know|in the comments|comment below|hold on|keep going)\b");

    private static bool IsScheduling(string normalized)
        => Regex.IsMatch(normalized, @"\b(next week|next month|tomorrow|today|this afternoon|this morning|monday|tuesday|wednesday|thursday|friday|weekend|schedule|reschedule|calendar|follow up|circle back|eod|end of day|deadline|start from|kick off|later today)\b");

    private static bool LooksLikeQuestion(string original, string normalized, string questionCategory)
    {
        if ((original ?? string.Empty).Contains('?'))
        {
            return true;
        }

        if (Regex.IsMatch(normalized, @"^(what|why|how|when|where|who|which|can|could|would|will|do|does|did|is|are|was|were|tell me|explain|walk me through|talk me through|help me understand)\b"))
        {
            return true;
        }

        return !string.Equals(questionCategory, "General", StringComparison.OrdinalIgnoreCase)
            && Regex.IsMatch(normalized, @"^(share|describe|tell|explain|walk|talk|give|help)\b");
    }

    private static string NormalizeQuestionCategory(string category)
        => string.IsNullOrWhiteSpace(category) ? "General" : category;

    private static string BuildPromptText(string historySection, string utterance, string category, UserProfileModel profile, TurnAnalysis analysis, AdaptiveResponsePolicy? policy = null)
    {
        policy ??= AdaptiveResponsePolicy.Resolve(utterance, analysis.Intent.ToString(), category, profile);

        var prompt = new StringBuilder();
        prompt.Append(historySection);

        // Inject pinned turns (user-selected key moments)
        var pinnedSection = ViewModels.WinUIPinnedTurnsBridge.BuildPinnedSection();
        if (!string.IsNullOrEmpty(pinnedSection))
        {
            prompt.Append(pinnedSection);
        }

        prompt.AppendLine();
        prompt.AppendLine();
        prompt.AppendLine($"{ResolveConversationPartnerLabel(profile.MeetingType)} just said: {utterance}");
        prompt.AppendLine($"Turn Intent: {ToIntentDisplay(analysis.Intent)}");

        if (analysis.Intent == UtteranceIntent.Question)
        {
            prompt.AppendLine($"Question Category: {category}");
        }

        prompt.AppendLine($"Reply Guidance: {BuildPromptIntentGuidance(analysis.Intent, category)}");
        prompt.AppendLine($"Response Band: {policy.Band} ({policy.MinWords}-{policy.MaxWords} words, {policy.MinSentences}-{policy.MaxSentences} sentences)");
        prompt.AppendLine($"Speakability: {policy.SpeakabilityHint}");
        if (policy.PrefersBullets)
            prompt.AppendLine("Format: Use bullet points for clarity.");
        if (policy.ShouldLeadWithDirectAnswer)
            prompt.AppendLine("Lead with the direct answer first.");
        prompt.Append(BuildReplyCue(analysis.Intent));
        prompt.Append(':');
        return prompt.ToString();
    }

    private static string ResolveConversationPartnerLabel(string meetingType)
        => MeetingTypeNormalizer.IsInterview(meetingType) ? "Interviewer" : "Other person";

    private static string ToIntentDisplay(UtteranceIntent intent)
        => IntentDisplayLabels.TryGetValue(intent, out var label) ? label : "Unknown";

    private static string BuildReplyCue(UtteranceIntent intent)
        => intent switch
        {
            UtteranceIntent.Question => "Your answer",
            UtteranceIntent.Statement => "Your natural reply",
            _ => "Your brief reply",
        };

    /// <summary>Maps internal UtteranceIntent to the string keys used by ConversationContextManager / AdaptiveResponsePolicy.</summary>
    private static string IntentToString(UtteranceIntent intent)
        => IntentKeys.TryGetValue(intent, out var key) ? key : "unknown";

    private static string BuildPromptIntentGuidance(UtteranceIntent intent, string category)
    {
        if (intent == UtteranceIntent.Question)
        {
            return ExtendedAnswerCategories.Contains(category ?? string.Empty)
                ? TechnicalQuestionPromptGuidance
                : DefaultQuestionPromptGuidance;
        }

        return PromptIntentGuidance.TryGetValue(intent, out var guidance)
            ? guidance
            : "Keep the reply brief, natural, and easy to say aloud.";
    }

    private static string BuildTurnAdaptationGuidance(UtteranceIntent intent)
        => intent switch
        {
            UtteranceIntent.Question => "For real questions, adapt the answer to the turn. Short question means short answer. Expand only when the question is genuinely complex.",
            UtteranceIntent.Statement => "For plain statements, reply naturally in one or two short sentences unless more detail is clearly needed.",
            _ => "For acknowledgements, check-ins, scheduling notes, or instructions, use a short natural reply instead of a full paragraph.",
        };

    private static bool ShouldGenerateFollowUps(UtteranceIntent intent)
        => intent is UtteranceIntent.Question or UtteranceIntent.Statement;

    private static bool ShouldGenerateAlternatives(UtteranceIntent intent)
        => intent is UtteranceIntent.Question or UtteranceIntent.Statement;

    private static int GetQuestionTokenBudget(string length, string utterance, string category)
    {
        var normalizedLength = (length ?? string.Empty).ToLowerInvariant();
        var wordCount = Regex.Matches(utterance ?? string.Empty, @"\b\w+\b").Count;
        var baseTokens = ApplyQuestionLengthCap(BaseQuestionTokenBudget(normalizedLength), wordCount);
        if (ExtendedAnswerCategories.Contains(category ?? string.Empty))
        {
            baseTokens += 96;
        }

        var upperBound = normalizedLength == "comprehensive" ? 1024 : 512;
        return Math.Clamp(baseTokens, 96, upperBound);
    }

    private static int BaseQuestionTokenBudget(string normalizedLength)
        => normalizedLength switch
        {
            "concise & direct" or "concise" => 224,
            "comprehensive" => 768,
            _ => 384,
        };

    private static int ApplyQuestionLengthCap(int baseTokens, int wordCount)
    {
        if (wordCount <= 6)
        {
            return Math.Min(baseTokens, 144);
        }

        if (wordCount <= 14)
        {
            return Math.Min(baseTokens, 192);
        }

        if (wordCount <= 24)
        {
            return Math.Min(baseTokens, 288);
        }

        return baseTokens;
    }

    private static string BuildCacheScope(UserProfileModel profile, TurnAnalysis analysis, string detectedLanguage)
    {
        var segments = new[]
        {
            NormalizeCacheSegment(profile.MeetingType),
            NormalizeCacheSegment(profile.Tone),
            NormalizeCacheSegment(profile.ResponseLength),
            profile.UseBulletPoints ? "bullets:on" : "bullets:off",
            profile.SimpleLanguage ? "simple:on" : "simple:off",
            NormalizeCacheSegment(profile.InterviewLanguage),
            NormalizeCacheSegment(detectedLanguage),
            NormalizeCacheSegment(profile.Role),
            NormalizeCacheSegment(profile.Industry),
            NormalizeCacheSegment(profile.ExperienceLevel),
            NormalizeCacheSegment(profile.CompanyName),
            NormalizeCacheSegment(profile.JobDescription),
            NormalizeCacheSegment(profile.ExtraContext),
            NormalizeCacheSegment(profile.ResumeText),
            $"intent:{analysis.Intent}",
            $"category:{NormalizeCacheSegment(analysis.Category)}",
        };

        return string.Join("|", segments);
    }

    private static string NormalizeCacheSegment(string? value)
    {
        var normalized = Regex.Replace((value ?? string.Empty).Trim().ToLowerInvariant(), @"\s+", " ");
        return normalized.Length <= 160 ? normalized : normalized[..160];
    }

    private string BuildOfflineFallback(string utterance, TurnAnalysis analysis)
        => OfflineFallbackByIntent.TryGetValue(analysis.Intent, out var fallback)
            ? fallback
            : TemplateLibrary.FindBestMatch(utterance)?.Answer ?? TemplateLibrary.GetOfflineMessage();

    private async Task<ProxyGenerationResult> StreamViaProxyAsync(ProxyRequestOptions requestOptions)
    {
        await _rateLimiter.WaitForAvailableSlotAsync(requestOptions.CancellationToken);
        _rateLimiter.RecordRequest();

        using var response = await SendProxyRequestAsync(requestOptions);

        _rateLimiter.RecordSuccess();
        ExtractRateLimitHeaders(response);
        SystemPromptCache.Shared.StoreFromResponseHeaders(response.Headers, requestOptions.SystemPrompt);

        var streamBuilder = new StringBuilder();
        UsageMetadata? usage = null;
        using var stream = await response.Content.ReadAsStreamAsync(requestOptions.CancellationToken);
        using var reader = new StreamReader(stream);

        // First-token timeout: cancel if no data line arrives within the deadline
        var firstTokenReceived = false;
        using var firstTokenCts = CancellationTokenSource.CreateLinkedTokenSource(requestOptions.CancellationToken);
        firstTokenCts.CancelAfter(TimeSpan.FromSeconds(AppConfig.SseFirstTokenTimeoutSeconds));

        while (await reader.ReadLineAsync(firstTokenReceived ? requestOptions.CancellationToken : firstTokenCts.Token) is { } line)
        {
            requestOptions.CancellationToken.ThrowIfCancellationRequested();

            var action = ProcessStreamLine(line, streamBuilder, ref usage);
            if (action == StreamLineAction.ContinueWaiting)
            {
                continue;
            }

            firstTokenReceived = true;
            if (action == StreamLineAction.StopStreaming)
            {
                break;
            }
        }

        return new ProxyGenerationResult(streamBuilder.ToString().Trim(), usage);
    }

    private StreamLineAction ProcessStreamLine(string line, StringBuilder streamBuilder, ref UsageMetadata? usage)
    {
        if (!line.StartsWith("data: ", StringComparison.Ordinal))
        {
            return StreamLineAction.ContinueWaiting;
        }

        return ProcessStreamDataLine(line[6..], streamBuilder, ref usage);
    }

    private StreamLineAction ProcessStreamDataLine(string jsonStr, StringBuilder streamBuilder, ref UsageMetadata? usage)
    {
        if (jsonStr == "[DONE]")
        {
            return StreamLineAction.StopStreaming;
        }

        try
        {
            return AppendParsedStreamChunk(jsonStr, streamBuilder, ref usage);
        }
        catch
        {
            return StreamLineAction.ContinueStreaming;
        }
    }

    private StreamLineAction AppendParsedStreamChunk(string jsonStr, StringBuilder streamBuilder, ref UsageMetadata? usage)
    {
        // Keep SSE JSON parsing delegated to the shared Rust core; transport and token publishing stay native.
        var parsed = MeetingFlowCoreMethods.ParseSseChunk(jsonStr);
        if (parsed is null)
        {
            return StreamLineAction.ContinueStreaming;
        }

        if (parsed.usage is { } coreUsage)
        {
            usage = new UsageMetadata(
                coreUsage.promptTokenCount,
                coreUsage.candidatesTokenCount,
                coreUsage.totalTokenCount);
        }

        var tokenText = parsed.text;
        if (string.IsNullOrEmpty(tokenText))
        {
            return StreamLineAction.ContinueStreaming;
        }

        streamBuilder.Append(tokenText);
        if (streamBuilder.Length > AppConfig.MaxStreamedResponseCharacters)
        {
            AppLogger.AI.Warning("Streamed response exceeded max size cap; truncating.");
            return StreamLineAction.StopStreaming;
        }

        EventBus.Shared.PublishResponseToken(tokenText);
        return StreamLineAction.ContinueStreaming;
    }

    private async Task<ProxyGenerationResult> GenerateViaProxyAsync(ProxyRequestOptions requestOptions)
    {
        await _rateLimiter.WaitForAvailableSlotAsync(requestOptions.CancellationToken);
        _rateLimiter.RecordRequest();

        using var response = await SendProxyRequestAsync(requestOptions);

        _rateLimiter.RecordSuccess();
        ExtractRateLimitHeaders(response);
        SystemPromptCache.Shared.StoreFromResponseHeaders(response.Headers, requestOptions.SystemPrompt);

        var responseBody = await response.Content.ReadAsStringAsync(requestOptions.CancellationToken);
        var json = JsonSerializer.Deserialize<JsonElement>(responseBody);
        UsageMetadata? usage = null;
        if (TryExtractUsageMetadata(json, out var parsedUsage))
        {
            usage = parsedUsage;
        }

        if (TryExtractCandidateText(json, out var candidateText))
        {
            return new ProxyGenerationResult(candidateText, usage);
        }

        return new ProxyGenerationResult(string.Empty, usage);
    }

    private static bool TryExtractCandidateText(JsonElement payload, out string text)
    {
        text = string.Empty;
        if (!payload.TryGetProperty("candidates", out var candidates))
        {
            return false;
        }

        if (candidates.GetArrayLength() == 0)
        {
            return false;
        }

        var first = candidates[0];
        if (!first.TryGetProperty("content", out var content))
        {
            return false;
        }

        if (!content.TryGetProperty("parts", out var parts))
        {
            return false;
        }

        if (parts.GetArrayLength() == 0)
        {
            return false;
        }

        if (!parts[0].TryGetProperty("text", out var textElement))
        {
            return false;
        }

        text = textElement.GetString() ?? string.Empty;
        return true;
    }

    private static bool TryExtractUsageMetadata(JsonElement payload, out UsageMetadata usage)
    {
        usage = null!;

        if (!TryGetUsageNode(payload, out var usageNode))
        {
            return false;
        }

        if (!TryGetInt32(usageNode, "prompt_token_count", "promptTokenCount", out var promptTokens) ||
            !TryGetInt32(usageNode, "candidates_token_count", "candidatesTokenCount", out var candidateTokens))
        {
            return false;
        }

        int totalTokens = candidateTokens + promptTokens;
        if (TryGetInt32(usageNode, "total_token_count", "totalTokenCount", out var parsedTotal))
        {
            totalTokens = parsedTotal;
        }

        usage = new UsageMetadata(promptTokens, candidateTokens, totalTokens);
        return true;
    }

    private static bool TryGetUsageNode(JsonElement payload, out JsonElement usageNode)
    {
        if (payload.TryGetProperty("usage_metadata", out usageNode) ||
            payload.TryGetProperty("usageMetadata", out usageNode))
        {
            return usageNode.ValueKind == JsonValueKind.Object;
        }

        return false;
    }

    private static bool TryGetInt32(JsonElement node, string snakeKey, string camelKey, out int value)
    {
        value = 0;
        if (!(node.TryGetProperty(snakeKey, out var tokenElement) || node.TryGetProperty(camelKey, out tokenElement)))
        {
            return false;
        }

        if (tokenElement.ValueKind == JsonValueKind.Number)
        {
            return tokenElement.TryGetInt32(out value);
        }

        if (tokenElement.ValueKind == JsonValueKind.String)
        {
            return int.TryParse(tokenElement.GetString(), NumberStyles.Integer, CultureInfo.InvariantCulture, out value);
        }

        return false;
    }

    private async Task<HttpResponseMessage> SendProxyRequestAsync(ProxyRequestOptions requestOptions)
    {
        var request = await BuildProxyRequestAsync(requestOptions);
        var response = await _httpClient.SendAsync(
            request,
            requestOptions.CompletionOption,
            requestOptions.CancellationToken);

        if (response.StatusCode == HttpStatusCode.Unauthorized)
        {
            response.Dispose();
            if (!await SupabaseService.Shared.RefreshAccessTokenIfPossibleAsync())
            {
                throw new InvalidOperationException("Authentication expired. Please sign in again.");
            }

            request = await BuildProxyRequestAsync(requestOptions with { ForceRefresh = true });
            response = await _httpClient.SendAsync(
                request,
                requestOptions.CompletionOption,
                requestOptions.CancellationToken);
        }

        if ((int)response.StatusCode == 429)
        {
            _rateLimiter.RecordError();
            throw new HttpRequestException(
                $"Rate limited by AI proxy. Retry after {ParseRetryAfterSeconds(response):F0}s.",
                null,
                response.StatusCode);
        }

        if ((int)response.StatusCode >= 500)
        {
            _rateLimiter.RecordError();
        }

        response.EnsureSuccessStatusCode();
        return response;
    }

    private async Task<HttpRequestMessage> BuildProxyRequestAsync(ProxyRequestOptions requestOptions)
    {
        if (!SubscriptionService.Shared.CanStartBillableRequest)
        {
            throw new InvalidOperationException("Monthly AI usage exhausted for the current plan.");
        }

        var model = SubscriptionService.Shared.ClampModelSelection(requestOptions.Model);
        var token = await SupabaseService.Shared.GetAccessTokenAsync(requestOptions.ForceRefresh);
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", requestOptions.RequestType);
        request.Headers.Add("x-model", model);
        request.Headers.Add("x-device-id", DeviceFingerprint);

        if (requestOptions.RequestType.EndsWith("_stream", StringComparison.Ordinal))
        {
            request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("text/event-stream"));
        }

        var cachedContentName = SystemPromptCache.Shared.GetIfValid(requestOptions.SystemPrompt);
        if (!string.IsNullOrWhiteSpace(cachedContentName))
        {
            request.Headers.Add("x-cached-content", cachedContentName);
        }
        else
        {
            request.Headers.Add("x-system-instruction", Convert.ToBase64String(Encoding.UTF8.GetBytes(requestOptions.SystemPrompt)));
        }

        var requestBody = new {
            prompt = requestOptions.Prompt,
            temperature = requestOptions.Temperature,
            cachedInputs = 1000,
            maxOutputTokens = requestOptions.MaxTokens,
            cached_content = cachedContentName,
            system_instruction = string.IsNullOrWhiteSpace(cachedContentName) ? requestOptions.SystemPrompt : null
        };
        request.Content = new StringContent(JsonSerializer.Serialize(requestBody), Encoding.UTF8, "application/json");
        return request;
    }

    private static string RequestTypeForModel(string model, bool streaming) =>
        model.StartsWith("deepseek/", StringComparison.OrdinalIgnoreCase)
            ? (streaming ? "openrouter_stream" : "openrouter_generate")
            : (streaming ? "gemini_stream" : "gemini_generate");

    /// <summary>
    /// Creates an HttpClient optimized for HTTP/2 with connection pooling,
    /// matching macOS URLSession configuration (3 connections per host, TLS 1.3).
    /// </summary>
    private static HttpClient CreateOptimizedHttpClient()
    {
        var handler = new SocketsHttpHandler
        {
            EnableMultipleHttp2Connections = true,
            MaxConnectionsPerServer = 3,
            SslOptions = { EnabledSslProtocols = System.Security.Authentication.SslProtocols.Tls13 | System.Security.Authentication.SslProtocols.Tls12 },
            PooledConnectionLifetime = TimeSpan.FromMinutes(5),
            PooledConnectionIdleTimeout = TimeSpan.FromMinutes(2),
        };

        return new HttpClient(handler)
        {
            Timeout = TimeSpan.FromSeconds(30),
            DefaultRequestVersion = HttpVersion.Version20,
            DefaultVersionPolicy = HttpVersionPolicy.RequestVersionOrLower,
        };
    }

    private void ExtractRateLimitHeaders(HttpResponseMessage response)
    {
        if (response.Headers.TryGetValues("x-ratelimit-limit", out var values))
        {
            var raw = values.FirstOrDefault();
            if (int.TryParse(raw, NumberStyles.Integer, CultureInfo.InvariantCulture, out var limit) && limit > 0)
            {
                _rateLimiter.UpdateDetectedLimit(limit);
            }
        }
    }

    /// <summary>
    /// Returns true for transient network errors that should be queued for retry.
    /// Matches macOS behavior: DNS, timeout, connection refused, no network.
    /// </summary>
    private static bool IsTransientNetworkError(HttpRequestException ex)
    {
        // Server errors (5xx) are transient
        if (ex.StatusCode.HasValue && (int)ex.StatusCode.Value >= 500)
            return true;

        // Connection-level failures (no status code) are transient
        if (!ex.StatusCode.HasValue)
            return true;

        return false;
    }

    private static double ParseRetryAfterSeconds(HttpResponseMessage response)
    {
        if (response.Headers.RetryAfter?.Delta is { } delta)
        {
            return Math.Max(1, delta.TotalSeconds);
        }

        if (response.Headers.TryGetValues("retry-after", out var values))
        {
            var raw = values.FirstOrDefault();
            if (double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out var seconds) && seconds > 0)
            {
                return seconds;
            }
        }

        return 60;
    }

    private static List<FollowUpSuggestionItem> ParseFollowUpSuggestions(string response)
    {
        var json = ExtractJsonObject(response);
        if (json == null)
        {
            return [];
        }

        try
        {
            var envelope = JsonSerializer.Deserialize<FollowUpSuggestionEnvelope>(json, new JsonSerializerOptions
            {
                PropertyNameCaseInsensitive = true
            });

            return envelope?.Suggestions?
                .Select(item => new FollowUpSuggestionItem
                {
                    Question = Sanitize(item.Question, 140),
                    Answer = Sanitize(item.Answer, 280)
                })
                .Where(item => !string.IsNullOrWhiteSpace(item.Question))
                .ToList() ?? [];
        }
        catch
        {
            return [];
        }
    }

    private static string? ExtractJsonObject(string text)
    {
        var start = text.IndexOf('{');
        var end = text.LastIndexOf('}');
        if (start < 0 || end <= start)
        {
            return null;
        }

        return text[start..(end + 1)];
    }

    private static string Sanitize(string text, int maxLength)
    {
        var normalized = (text ?? string.Empty).Replace("\n", " ").Trim();
        if (normalized.Length <= maxLength)
        {
            return normalized;
        }

        return normalized[..maxLength].Trim();
    }

    private static string CondenseText(string text, int maxLength)
    {
        var flattened = string.Join(" ", (text ?? string.Empty)
            .Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries));
        if (flattened.Length <= maxLength)
        {
            return flattened;
        }

        return flattened[..maxLength].Trim();
    }

    private void AttachResponseToLatestSpeakerTurn(string responseText, string category)
    {
        for (int index = _sessionTurns.Count - 1; index >= 0; index--)
        {
            var s = _sessionTurns[index].Speaker.ToLowerInvariant();
            if (s != "speaker" && s != "interviewer")
            {
                continue;
            }

            _sessionTurns[index].Category = category;
            _sessionTurns[index].AiResponse = responseText;
            return;
        }

        _sessionTurns.Add(new ConversationTurn
        {
            Timestamp = DateTime.UtcNow,
            Speaker = "speaker",
            Text = string.Empty,
            Category = category,
            AiResponse = responseText
        });
    }

    private static string SummarizeTurns(IReadOnlyList<ConversationTurn> turns)
    {
        if (turns.Count == 0)
        {
            return string.Empty;
        }

        var segments = new List<string>();

        var categories = turns
            .Where(turn => string.Equals(turn.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase))
            .Select(turn => turn.Category?.Trim())
            .Where(category => !string.IsNullOrWhiteSpace(category) && !string.Equals(category, "General", StringComparison.OrdinalIgnoreCase))
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .Take(3)
            .ToList();
        if (categories.Count > 0)
        {
            segments.Add($"Earlier topics: {string.Join(", ", categories)}.");
        }

        var interviewerTurns = DistinctOrdered(turns
            .Where(turn => string.Equals(turn.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase))
            .Select(turn => ClampSummaryText(turn.Text)))
            .TakeLast(AppConfig.HistorySummaryMaxItems)
            .ToList();
        if (interviewerTurns.Count > 0)
        {
            segments.Add("Asked before: " + string.Join(" | ", interviewerTurns) + ".");
        }

        var candidateTurns = DistinctOrdered(turns
            .Where(turn => string.Equals(turn.Speaker, "candidate", StringComparison.OrdinalIgnoreCase))
            .Select(turn => ClampSummaryText(turn.Text)))
            .TakeLast(AppConfig.HistorySummaryMaxItems)
            .ToList();
        if (candidateTurns.Count > 0)
        {
            segments.Add("I already covered: " + string.Join(" | ", candidateTurns) + ".");
        }

        return string.Join("\n", segments.Take(AppConfig.HistorySummaryMaxItems));
    }

    private static List<string> DistinctOrdered(IEnumerable<string> values)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result = new List<string>();

        foreach (var value in values)
        {
            if (string.IsNullOrWhiteSpace(value) || !seen.Add(value))
            {
                continue;
            }

            result.Add(value);
        }

        return result;
    }

    private static string ClampSummaryText(string text)
        => ClampProfileText(text, 140);

    private static string ClampProfileText(string text, int maxLength)
    {
        var flattened = string.Join(" ", (text ?? string.Empty)
            .Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries));

        if (flattened.Length <= maxLength)
        {
            return flattened;
        }

        return flattened[..maxLength].TrimEnd() + "...";
    }

    private List<ConversationTurn> GetRelevantFollowUpHistory()
        => _sessionTurns
            .Where(turn => !string.Equals(turn.Speaker, "ai", StringComparison.OrdinalIgnoreCase))
            .Where(turn => !string.IsNullOrWhiteSpace(turn.Text))
            .TakeLast(AppConfig.FollowUpContextTurns)
            .Select(turn => new ConversationTurn
            {
                Timestamp = turn.Timestamp,
                Speaker = turn.Speaker,
                Text = turn.Text,
                Category = turn.Category,
                AiResponse = turn.AiResponse
            })
            .ToList();

    private int EstimateTokens(string text, string? detectedLanguage = null)
    {
        if (string.IsNullOrWhiteSpace(text))
        {
            return 0;
        }

        var normalizedLanguage = NormalizeLanguageCode(detectedLanguage);
        double divisor = normalizedLanguage switch
        {
            "zh" or "ja" or "ko" => 1.5,
            "ar" or "bn" or "hi" or "ru" => 2.2,
            _ => 4.0,
        };

        return Math.Max(1, (int)Math.Ceiling(text.Length / divisor));
    }

    private double EstimateCost(int inputTokens, int outputTokens, string model)
    {
        (double inputRate, double outputRate) = model.ToLowerInvariant() switch
        {
            var value when value.Contains("gemini-2.5-pro") || value.Contains("gemini-3.0-pro") => (1.25 / 1_000_000, 5.00 / 1_000_000),
            var value when value.Contains("gemini-2.0-flash") => (0.10 / 1_000_000, 0.40 / 1_000_000),
            _ => (0.075 / 1_000_000, 0.30 / 1_000_000),
        };

        return (inputTokens * inputRate) + (outputTokens * outputRate);
    }

    private static string NormalizeLanguageCode(string? language)
    {
        if (string.IsNullOrWhiteSpace(language))
        {
            return WhisperService.GetCurrentLanguageCode();
        }

        var normalized = language.Trim().ToLowerInvariant();
        return LanguageCodeAliases.TryGetValue(normalized, out var code) ? code : normalized;
    }

    private static string ResolveBillingModel(string selectedModel)
    {
        var effectiveModel = SubscriptionService.Shared.ClampModelSelection(selectedModel);
        return effectiveModel?.Trim() switch
        {
            null or "" => "gemini-2.5-flash-lite",
            var value => value,
        };
    }

    public void Dispose()
    {
        _contextManager.Dispose();
        _httpClient.Dispose();
    }
}
