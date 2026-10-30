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
internal sealed partial class WindowsResponseManager : IDisposable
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
    private sealed record ProxyGenerationResult(
        string Text,
        UsageMetadata? Usage,
        bool FinishedCleanly = true,
        bool TimedOut = false,
        bool Degenerate = false,
        string? GeneratedPolicyKey = null);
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

        /// <summary>
        /// Work the user is not waiting on — speculation, follow-up prefetch,
        /// alternates. The proxy sheds these while a reserve of the rate budget
        /// remains, so a live answer still lands under pressure. Windows never
        /// sent this header, so every one of its background calls was counted as
        /// interactive and competed with the answer on screen.
        /// Mirrors <c>GeminiAPIClient.RequestPriority</c> on macOS.
        /// </summary>
        public bool IsBackground { get; init; }

        /// <summary>
        /// Server-gated feature this request belongs to (<c>x-capability</c>),
        /// for example <c>meeting_insights</c>, which the proxy limits to paid plans.
        /// </summary>
        public string? Capability { get; init; }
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

    private sealed record RefinedGenerationResult(string Text, float Confidence);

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
    // Turn events arrive from the speech pipeline while report/history work can
    // run independently. Keep the mutable list private to this lock and take a
    // snapshot before any longer-running read.
    private readonly object _sessionTurnsLock = new();
    private readonly HttpClient _httpClient = CreateOptimizedHttpClient();
    private readonly RateLimitManager _rateLimiter = RateLimitManager.Shared;
    private readonly CircuitBreaker _circuitBreaker = new();
    private readonly object _requestLock = new();

    private CancellationTokenSource? _activeGenerationCts;
    private CancellationTokenSource? _followUpRefreshCts;
    private CancellationTokenSource? _speculativeCts;
    private CancellationTokenSource? _silenceSuggestionsCts;
    private string? _speculativePartialText;
    private ProxyGenerationResult? _speculativeResult;
    private PrimaryGenerationRequest? _lastFailedRequest;
    // The line the answer on screen was generated for. Answer now will not answer it a second time
    // (macOS hasAnswered); a failed answer clears it, so Answer now still retries.
    private Guid? _lastAnsweredTurnId;
    // A committed question whose answer waits for the speaker to finish.
    private Guid? _heldTurnId;
    // The last answer delivered, the turn it answered and that turn's text then.
    private (Guid TurnId, string TurnText, Guid AnswerId)? _lastDelivered;
    // Which turn each live generation answers, for SupersededAnswer.
    private readonly Dictionary<Guid, (Guid TurnId, string Text)> _generationTurns = new();
    // Every line that has an answer in this session: asking again would add a second answer to the
    // same line and bill for it (macOS alreadyHasAnswer).
    private readonly HashSet<Guid> _answeredTurnIds = [];
    // True from the click until the generation has begun, so two quick clicks cannot both start one.
    private bool _replyRequestPending;
    // When the last answer failed because the connection or our servers were
    // down; a reconnect inside ConnectivityNotices.AutoRetryWindow retries it.
    private DateTimeOffset? _connectivityFailureAt;
    private int _generationSequence;

    private const string ProxyUrl = SupabaseService.ProxyUrl;

    public WindowsResponseManager(CredentialService credentials, NetworkMonitor networkMonitor)
    {
        EventBus.Shared.OnSpeakerLabelChanged += NameSpeaker;
        LiveMeetingNotesService.Shared.Generate = async (prompt, token) => {
            var result = await GenerateViaProxyAsync(new ProxyRequestOptions(
                RequestTypeForModel(AppConfig.PrimaryGeminiModel, false), prompt, string.Empty,
                AppConfig.PrimaryGeminiModel, 0.1, 2048, HttpCompletionOption.ResponseContentRead, token) { Capability = "meeting_insights" });
            return result.Text;
        };

        _ = credentials;
        _networkMonitor = networkMonitor;
        EventBus.Shared.OnNetworkStatusChanged += HandleNetworkStatusChanged;
        SubscriptionService.Shared.PropertyChanged += HandleSubscriptionChanged;
    }

    private void HandleNetworkStatusChanged(bool isOnline)
    {
        if (isOnline) RetryConnectivityFailureIfRecent();
    }

    private void HandleSubscriptionChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(SubscriptionService.IsAccountUnreachable)
            && !SubscriptionService.Shared.IsAccountUnreachable)
            RetryConnectivityFailureIfRecent();
    }

    /// <summary>
    /// The connection is back: answer the question that failed because it dropped,
    /// so the user does not have to notice and press Retry. Only a failure from the
    /// last few seconds is still worth answering; an older one keeps its Retry button.
    /// </summary>
    private void RetryConnectivityFailureIfRecent()
    {
        PrimaryGenerationRequest? request;
        lock (_requestLock)
        {
            if (!ConnectivityNotices.ShouldAutoRetry(_connectivityFailureAt, DateTimeOffset.UtcNow)) return;
            _connectivityFailureAt = null;
            if (_activeGenerationCts is not null || _lastFailedRequest is null) return;
            request = _lastFailedRequest;
        }
        if (!_networkMonitor.IsConnected || SubscriptionService.Shared.IsAccountUnreachable) return;

        AppLogger.AI.Info("Connection restored; retrying the answer that failed offline");
        _ = GenerateResponseAsync(request.Question, request.Category, request.DetectedLanguage, request.Analysis);
    }

    /// <summary>A failure caused by the network or our servers, not by the request.</summary>
    private bool IsConnectivityFailure(Exception error) =>
        !_networkMonitor.IsConnected
        || SubscriptionService.Shared.IsAccountUnreachable
        || error is HttpRequestException { StatusCode: null }
        || error.Message == ConnectivityNotices.OfflineAnswerFailure;

    /// <summary>
    /// Why a control the user pressed cannot run right now, or null when it can.
    /// These used to return silently, so the button looked broken. macOS parity.
    /// </summary>
    internal string? UserActionBlockReason(bool needsVision = false)
    {
        if (!_networkMonitor.IsConnected) return ConnectivityNotices.OfflineActionBlocked;
        if (SubscriptionService.Shared.IsAccountUnreachable) return SubscriptionService.AccountUnreachableMessage;
        if (needsVision && !SubscriptionService.Shared.CanUseVision) return ConnectivityNotices.VisionNotIncluded;
        if (!SubscriptionService.Shared.CanStartBillableRequest) return SubscriptionService.Shared.BillableUnavailableReason;
        return null;
    }

    /// <summary>Shows <see cref="UserActionBlockReason"/> when there is one; true when blocked.</summary>
    private bool ReportIfBlocked(bool needsVision = false)
    {
        if (UserActionBlockReason(needsVision) is not { } reason) return false;
        EventBus.Shared.PublishWarning(new WarningEvent("AI", reason));
        return true;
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

    private void NameSpeaker(Guid id, string name, bool allVoice) {
        name = name.Trim(); if (name.Length > 80) name = name[..80];
        lock (_sessionTurnsLock) {
            var selected = _sessionTurns.FirstOrDefault(t => t.Id == id);
            if (selected is null) return;
            foreach (var turn in _sessionTurns.Where(t => t.Id == id || (allVoice && selected.SpeakerIdentityId != null && t.SpeakerIdentityId == selected.SpeakerIdentityId))) { turn.SpeakerName = name.Length == 0 ? null : name; turn.SpeakerNameAppliesToVoice = allVoice; }
        }
        ConversationContextManager.Shared.NameSpeaker(id, name, allVoice);
    }

    public void BeginSession()
    {
        // Documents that failed to index (offline, signed out) get another try.
        ReferenceDocumentStore.Shared.ResumeIndexingIfNeeded();
        EventBus.Shared.PublishReplyRoutingNotice(null);
        SessionCaptureStore.Shared.Begin();
        LiveMeetingNotesService.Shared.Reset();
        _sessionStartedAtUtc = DateTime.UtcNow;
        _currentSessionSaved = false;
    }

    public async Task HandleTurnAsync(TranscriptionEvent evt)
    {
        lock (_requestLock)
        {
            _silenceSuggestionsCts?.Cancel();
            _silenceSuggestionsCts?.Dispose();
            _silenceSuggestionsCts = null;
        }
        // Any new speech, from either side, ends the wait for a pause.
        CancelPauseAnswer();
        var committedAt = DateTime.UtcNow;
        var audioTimestamp = evt.AudioStartedAt ?? DateTime.UtcNow;
        var turnId = evt.TurnId ?? Guid.NewGuid();
        (TurnAnalysis? analysis, string category) = ClassifyTurn(evt.Speaker, evt.Text);

        // macOS continuedTurn: a fragment that continues the previous turn joins
        // it, and the whole utterance is answered in place of its first half.
        var stored = ConversationContextManager.Shared.AddTurn(new ConversationTurn
        {
            Speaker = evt.Speaker.ToSessionSpeaker(),
            Text = evt.Text,
            Confidence = evt.Confidence,
            DetectedLanguage = evt.DetectedLanguage,
            Category = category,
            UtteranceIntent = IntentToString(analysis?.Intent ?? UtteranceIntent.Unknown),
            Timestamp = audioTimestamp,
            Id = turnId, SpeakerIdentityId = evt.SpeakerIdentityId,
            Source = evt.Source,
            PauseBefore = evt.PauseBefore,
        });
        // A repeat of the speaker's last line was dropped: its answer is already on screen.
        if (!ConversationContextManager.Shared.History.Any(t => t.Id == stored.Id)) return;
        bool continued = stored.Id != turnId;
        string text = continued ? stored.Text : evt.Text;
        if (continued)
        {
            (analysis, category) = ClassifyTurn(evt.Speaker, text);
            stored.Category = category;
            stored.UtteranceIntent = IntentToString(analysis?.Intent ?? UtteranceIntent.Unknown);
        }
        else
        {
            _contextManager.AddTurn(CoreMappings.ToCoreTurn(
                evt.Text,
                evt.Speaker,
                evt.Confidence,
                evt.DetectedLanguage,
                category,
                IntentToString(analysis?.Intent ?? UtteranceIntent.Unknown)));
        }

        RecordSessionTurn(evt, turnId, stored, continued, category, analysis, audioTimestamp);

        if (evt.Speaker != SpeakerLabel.Interviewer)
        {
            // Do NOT cancel pending work when the candidate speaks —
            // the active AI response should remain visible while the candidate is talking.
            return;
        }

        // macOS generateResponse: unattributed microphone audio is kept in the
        // transcript but never answered.
        if (evt.Source == TranscriptSource.MicrophoneOnly) return;

        if (string.IsNullOrWhiteSpace(text)) return;

        // macOS continuesAnsweredTurn: a continuation of the turn being answered,
        // or of one held for the speaker to finish, is still that question.
        // Asking the router again cost 1-6s while the half-answer streamed.
        bool continuesAnswered = continued &&
            (_heldTurnId == stored.Id || _lastDelivered is { } delivered && delivered.TurnId == stored.Id);
        if (continuesAnswered)
        {
            if (_heldTurnId == stored.Id) _heldTurnId = null;
            AppLogger.AI.Info("Turn routed answer by=continuation");
            EventBus.Shared.PublishReplyRoutingNotice(null);
            // A continuation holds too: "…plan for tomorrow?" joined the first
            // question while "I think you should quit…" was already being spoken.
            if (evt.Source == TranscriptSource.SystemAudio && await HoldWhileSpeakerContinuesAsync(stored.Id, text, committedAt))
                return;
            await GenerateResponseAsync(text, category, evt.DetectedLanguage,
                analysis ?? new TurnAnalysis(UtteranceIntent.Question, category), stored.Id);
            return;
        }

        // macOS ReplyMode: "Only when I ask" answers nothing on its own; "Everything
        // they say" answers every finished turn without asking the question router.
        var mode = ReplyModePolicy.Parse(AppPreferences.Shared.ReplyMode);
        if (!ReplyModePolicy.AnswersAutomatically(mode)) return;
        int words = ReplyModePolicy.WordCount(text);
        if (ReplyModePolicy.BypassesRouting(mode, isOtherSpeaker: true, isMicrophoneOnly: false, words))
        {
            EventBus.Shared.PublishReplyRoutingNotice(null);
            await GenerateResponseAsync(text, category, evt.DetectedLanguage, new TurnAnalysis(UtteranceIntent.Question, category));
            return;
        }

        // Final speech supersedes any still-running partial classification, but an
        // already-generated speculative answer stays eligible for reuse.
        lock (_requestLock) _lastPartialDecisionWordCount = 0;

        // macOS decideRoute: acknowledgements, filler, narration and unfinished
        // fragments neither start an answer nor clear the one already on screen.
        RoutedTurn? routed = await DecideRouteAsync(text);
        if (routed is not { } route) return;
        // The turn was continued while the router ran. Its call for the longer
        // text decides; this verdict on half a sentence must not replace that
        // answer or skip it.
        if (ConversationContextManager.Shared.History.FirstOrDefault(t => t.Id == stored.Id) is { } current
            && current.Text != text)
        {
            AppLogger.AI.Info("Turn route dropped: turn continued while routing");
            return;
        }

        AppLogger.AI.Info(
            $"Turn routed {route.Decision.Route} by={route.Decision.Model} conf={route.Decision.Confidence:F2} intent={route.Analysis.Intent}");
        if (route.Decision.Route is not (LiveTurnRoute.Answer or LiveTurnRoute.Brief))
        {
            DiscardSpeculativeResponse();
            var pauseSeconds = ReplyModePolicy.ValidPauseSeconds(AppPreferences.Shared.AnswerPauseSeconds);
            bool waitsForPause = ReplyModePolicy.WaitsForPause(mode, AppPreferences.Shared.AnswerAfterPause, isOtherSpeaker: true, words);
            EventBus.Shared.PublishReplyRoutingNotice(ReplyModePolicy.SkippedNotice(
                route.Decision.Route == LiveTurnRoute.Wait, waitsForPause ? pauseSeconds : null));
            if (waitsForPause) SchedulePauseAnswer(text, category, evt.DetectedLanguage, pauseSeconds);
            return;
        }
        EventBus.Shared.PublishReplyRoutingNotice(null);

        if (evt.Source == TranscriptSource.SystemAudio && await HoldWhileSpeakerContinuesAsync(stored.Id, text, committedAt))
            return;

        TurnAnalysis routedAnalysis = AnalysisForRoute(route, category);
        await GenerateResponseAsync(
            text,
            routedAnalysis.Category,
            evt.DetectedLanguage,
            routedAnalysis,
            stored.Id);
    }

    /// <summary>
    /// macOS holdWhileSpeakerContinues. The speaker's live lane ends a turn at a
    /// question mark after a 0.6s pause, so "What's your name? And where are you
    /// from?" commits as two turns. If they are already talking again, wait: the
    /// continuation joins this turn and is answered once. Returns true when the
    /// turn was continued (its answer now belongs to the longer turn).
    /// </summary>
    private async Task<bool> HoldWhileSpeakerContinuesAsync(Guid turnId, string text, DateTime committedAt)
    {
        _heldTurnId = turnId;
        bool logged = false;
        while (true)
        {
            // Left set: the continuation's own call reads it to answer at once.
            if (ConversationContextManager.Shared.History.FirstOrDefault(t => t.Id == turnId)?.Text != text)
            {
                AppLogger.AI.Info("Answer held: the question continued and is answered whole");
                return true;
            }
            bool words = SpeakerLaneActivity.HasNewWords;
            bool sound = SpeakerLaneActivity.SoundedAfter(committedAt);
            bool sounding = sound && SpeakerLaneActivity.Sounding(DateTime.UtcNow);
            if ((words || sound) && !logged)
            {
                logged = true;
                AppLogger.AI.Info("Answer held: the speaker is still talking");
            }
            if (TurnContinuationPolicy.HoldDecision(words, sound, (DateTime.UtcNow - committedAt).TotalSeconds, sounding)
                == TurnContinuationPolicy.Hold.Answer)
            {
                if (_heldTurnId == turnId) _heldTurnId = null;
                return false;
            }
            await Task.Delay(50);
        }
    }

    private (TurnAnalysis? Analysis, string Category) ClassifyTurn(SpeakerLabel speaker, string text)
    {
        if (speaker != SpeakerLabel.Interviewer) return (null, "General");
        var analysis = AnalyzeTurn(text, _contextManager.Classify(text).ToDisplayCategory());
        return (analysis, analysis.Category);
    }

    private void RecordSessionTurn(
        TranscriptionEvent evt, Guid turnId, ConversationTurn stored, bool continued,
        string category, TurnAnalysis? analysis, DateTime audioTimestamp)
    {
        lock (_sessionTurnsLock)
        {
            // The saved meeting holds the same utterance the transcript shows.
            if (continued && _sessionTurns.FindLastIndex(t => t.Id == stored.Id) is var index and >= 0)
            {
                var merged = _sessionTurns[index].WithText(stored.Text);
                merged.Category = category;
                merged.UtteranceIntent = IntentToString(analysis?.Intent ?? UtteranceIntent.Unknown);
                _sessionTurns[index] = merged;
                return;
            }
            _sessionTurns.Add(new ConversationTurn
            {
                Timestamp = audioTimestamp,
                Speaker = evt.Speaker.ToSessionSpeaker(),
                Text = evt.Text,
                Confidence = evt.Confidence,
                DetectedLanguage = evt.DetectedLanguage,
                Category = category,
                UtteranceIntent = IntentToString(analysis?.Intent ?? UtteranceIntent.Unknown),
                Id = turnId, SpeakerIdentityId = evt.SpeakerIdentityId,
                SpeakerName = _sessionTurns.LastOrDefault(t => evt.SpeakerIdentityId != null && t.SpeakerIdentityId == evt.SpeakerIdentityId && t.SpeakerNameAppliesToVoice == true)?.SpeakerName,
                SpeakerNameAppliesToVoice = true,
                Source = evt.Source
            });
        }
    }

    public Action CaptureHistoryUndo()
    {
        var turns = SnapshotSessionTurns();
        var context = ConversationContextManager.Shared.History.ToList();
        var answered = QuestionsAnswered;
        var cost = SessionCost;
        var primary = PrimaryRequestsThisSession;
        var alternatives = AlternativeRequestsThisSession;
        var hits = CacheHitsThisSession;
        var input = _totalInputTokens;
        var output = _totalOutputTokens;
        var latency = _totalLatencyMs;
        var latencyCount = _latencyCount;
        var startedAt = _sessionStartedAtUtc;
        return () =>
        {
            CancelPendingWork();
            lock (_sessionTurnsLock)
            {
                _sessionTurns.Clear();
                _sessionTurns.AddRange(turns);
            }
            _contextManager.SetHistorySnapshot(context.Select(ConversationContextManager.ToCoreTurn).ToList(), null);
            ConversationContextManager.Shared.RestoreHistory(context);
            QuestionsAnswered = answered;
            // Undo restores history; it never refunds requests already billed.
            SessionCost += cost;
            PrimaryRequestsThisSession += primary;
            AlternativeRequestsThisSession += alternatives;
            CacheHitsThisSession += hits;
            _totalInputTokens += input;
            _totalOutputTokens += output;
            _totalLatencyMs += latency;
            _latencyCount += latencyCount;
            _sessionStartedAtUtc = startedAt;
            _currentSessionSaved = false;
        };
    }

    public void SaveAndReset(string profileName, string role, string industry)
    {
        var turns = SnapshotSessionTurns();
        var captures = SessionCaptureStore.Shared.Finish();
        if ((turns.Count > 0 || captures.Count > 0) && !_currentSessionSaved)
        {
            int avgLatency = _latencyCount > 0 ? (int)(_totalLatencyMs / _latencyCount) : 0;

            var sessionReport = new MeetingReport
            {
                MeetingType = ProfileManager.Shared.ActiveProfile.MeetingType,
                AnswerLanguage = ProfileManager.Shared.ActiveProfile.InterviewLanguage,
                InterviewerQuestions  = turns.Count(t => t.Speaker == "interviewer"),
                CandidateResponses    = turns.Count(t => t.Speaker == "candidate"),
                AiResponsesGenerated  = turns.Count(t => !string.IsNullOrWhiteSpace(t.AiResponse)),
                AvgCandidateWordCount = ComputeAvgCandidateWordCount(turns),
                AvgConfidence         = ComputeAvgInterviewerConfidence(turns),
                TotalInputTokens      = _totalInputTokens,
                TotalOutputTokens     = _totalOutputTokens,
                EstimatedCost         = SessionCost,
                AvgResponseLatencyMs  = avgLatency,
                CategoryBreakdown     = turns
                    .Where(t => t.Speaker == "interviewer" && !string.IsNullOrWhiteSpace(t.Category))
                    .GroupBy(t => t.Category!)
                    .ToDictionary(g => g.Key, g => g.Count()),
                Captures = captures,
            };

            var session = new MeetingSession
            {
                ProfileName    = profileName,
                Role           = role,
                Industry       = industry,
                StartedAt      = _sessionStartedAtUtc,
                Turns          = turns,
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

            if (LiveMeetingNotesService.Shared.Recap is { } liveRecap) {
                sessionReport.Recap = liveRecap;
                report.Recap = sessionReport.Recap;
            }
            SessionStore.Shared.Save(session);
            EventBus.Shared.PublishMeetingReportReady(report);
            // Length, question count and a one-line summary for the web dashboard.
            _ = SupabaseService.Shared.RecordUserSessionAsync(MeetingFlow.WinUI.Models.MeetingSessionRecord.From(
                session.Id, sessionReport.MeetingType, report.InterviewerQuestions,
                session.StartedAt, session.EndedAt ?? DateTime.UtcNow, sessionReport.Recap));
            // Notes are created/finalized explicitly from the saved report.
            _currentSessionSaved = true;
        }

        CancelPendingWork();
        _contextManager.ClearHistory();
        ConversationContextManager.Shared.Clear();
        ReferenceQueryEmbedder.Shared.Reset();
        lock (_sessionTurnsLock) _sessionTurns.Clear();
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
        _lastFailedRequest = null;
        _lastAnsweredTurnId = null;
        _answeredTurnIds.Clear();
        _lastDelivered = null;
        _heldTurnId = null;
        lock (_generationTurns) _generationTurns.Clear();
        _connectivityFailureAt = null;
    }

    public void Clear()
    {
        CancelPendingWork();
        _contextManager.ClearHistory();
        ConversationContextManager.Shared.Clear();
        ReferenceQueryEmbedder.Shared.Reset();
        lock (_sessionTurnsLock) _sessionTurns.Clear();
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
        _lastFailedRequest = null;
        _lastAnsweredTurnId = null;
        _answeredTurnIds.Clear();
        _lastDelivered = null;
        _heldTurnId = null;
        lock (_generationTurns) _generationTurns.Clear();
        _connectivityFailureAt = null;
    }

    private CancellationTokenSource? _pauseAnswerCts;

    /// <summary>The other person is talking again, or someone answered: a pause has not happened.</summary>
    internal void CancelPauseAnswer()
    {
        CancellationTokenSource? pending;
        lock (_requestLock) { pending = _pauseAnswerCts; _pauseAnswerCts = null; }
        if (pending is null) return;
        pending.Cancel();
        pending.Dispose();
        EventBus.Shared.PublishReplyRoutingNotice(null);
    }

    /// <summary>
    /// "Answer after a pause" (macOS schedulePauseAnswer): answer a skipped turn when it is
    /// still the latest thing said and nobody has spoken for <paramref name="seconds"/>.
    /// New finals cancel through HandleTurnAsync, new partials through HandlePartialTranscription.
    /// </summary>
    private void SchedulePauseAnswer(string skippedText, string category, string language, double seconds)
    {
        var cts = new CancellationTokenSource();
        lock (_requestLock)
        {
            _pauseAnswerCts?.Cancel();
            _pauseAnswerCts = cts;
        }
        _ = Task.Run(async () =>
        {
            try { await Task.Delay(TimeSpan.FromSeconds(seconds), cts.Token); }
            catch (OperationCanceledException) { return; }
            var latest = SnapshotSessionTurns().LastOrDefault(turn => turn.Speaker != "ai");
            bool generating;
            lock (_requestLock)
            {
                generating = _activeGenerationCts is not null;
                if (!ReferenceEquals(_pauseAnswerCts, cts)) return;
                _pauseAnswerCts = null;
            }
            EventBus.Shared.PublishReplyRoutingNotice(null);
            if (cts.IsCancellationRequested || latest is null || !_networkMonitor.IsConnected ||
                !SubscriptionService.Shared.CanStartBillableRequest ||
                !ReplyModePolicy.PauseAnswerStillValid(skippedText, latest.Text,
                    string.Equals(latest.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase),
                    someoneSpeaking: false, isGenerating: generating))
                return;
            AppLogger.AI.Info($"Answering a skipped turn after {seconds}s of quiet");
            await GenerateResponseAsync(latest.Text, category, language, new TurnAnalysis(UtteranceIntent.Question, category));
        });
    }

    public async Task RequestReplyAsync(Guid? turnId)
    {
        CancelPauseAnswer();
        var turns = ConversationContextManager.Shared.History;
        // Answer now answers the other person's latest line only, never the candidate's
        // own speech (macOS latestTurnToAnswer).
        var selected = turnId is { } id
            ? turns.LastOrDefault(t => t.Id == id && t.Speaker != "ai")
            : turns.LastOrDefault(t => t.Speaker == "interviewer");
        if (selected is null && turnId is null)
        {
            // Your own speech is never answered (macOS answerLatestSpeech).
            EventBus.Shared.PublishReplyRoutingNotice("Nothing to answer yet. Answer now answers what the other person says.");
            return;
        }
        // Pressing it again, or holding the key, used to re-answer the same line and bill a request each
        // time. One line gets one answer; the next thing the other person says gets the next.
        if (selected is not null && _answeredTurnIds.Contains(selected.Id))
        {
            EventBus.Shared.PublishReplyRoutingNotice("Already answered. Waiting for them.");
            return;
        }
        if (selected is null || !selected.IsUsable || ReportIfBlocked()) return;
        lock (_requestLock)
        {
            if (_activeGenerationCts != null || _replyRequestPending) return;
            _replyRequestPending = true;
        }
        try
        {
            if (!SubscriptionService.Shared.TryBeginRegeneration()) return;
            EventBus.Shared.PublishReplyRoutingNotice(null);
            // Generate a requested reply without inserting a synthetic human turn or changing attribution.
            string category = selected.Category ?? "General";
            await GenerateResponseAsync(selected.Text, category, selected.DetectedLanguage, new TurnAnalysis(UtteranceIntent.Question, category));
        }
        finally
        {
            lock (_requestLock) _replyRequestPending = false;
        }
    }

    private async Task GenerateResponseAsync(string question, string category, string detectedLanguage, TurnAnalysis analysis, Guid? turnId = null)
    {
        var generation = BeginPrimaryGeneration();
        if (turnId is { } answering) lock (_generationTurns) _generationTurns[generation.ResponseId] = (answering, question);
        var request = new PrimaryGenerationRequest(question, category, detectedLanguage, analysis);
        EventBus.Shared.PublishResponseStarted(generation.ResponseId);

        try
        {
            await GeneratePrimaryResponseAsync(generation, request);
            lock (_requestLock)
            {
                if (generation.Sequence == _generationSequence)
                {
                    _lastFailedRequest = null;
                    _connectivityFailureAt = null;
                    _lastAnsweredTurnId = ConversationContextManager.Shared.History
                        .LastOrDefault(t => t.Speaker == "interviewer" && t.Text == question)?.Id;
                    if (_lastAnsweredTurnId is { } answered) _answeredTurnIds.Add(answered);
                }
            }
        }
        catch (OperationCanceledException) when (generation.Token.IsCancellationRequested)
        {
            // Superseded by a newer turn or cleared by the user.
        }
        catch (Exception ex)
        {
            // A cancellation the generation did not ask for is HttpClient's own
            // timeout; it is a failed answer the user can retry, not a quiet stop.
            lock (_requestLock)
            {
                if (generation.Sequence == _generationSequence)
                {
                    _lastFailedRequest = request;
                    _lastAnsweredTurnId = null;
                    _connectivityFailureAt = IsConnectivityFailure(ex) ? DateTimeOffset.UtcNow : null;
                }
            }
            AppLogger.AI.Error($"Response generation failed: {ex.Message}", ex);
            EventBus.Shared.PublishError(new ErrorEvent("AI", ErrorPresentation.Message(ex), ex));
        }
        finally
        {
            CompletePrimaryGeneration(generation.Sequence);
        }
    }

    /// <summary>
    /// Esc: stops the answer being written (macOS stopGenerating). The cancelled generation ends quietly; the
    /// overlay keeps what streamed, and a stopped refine leaves the answer it was reshaping as it was.
    /// </summary>
    public bool StopGenerating()
    {
        lock (_requestLock)
        {
            _pauseAnswerCts?.Cancel();
            _pauseAnswerCts = null;
            if (_activeGenerationCts is null) return false;
            _activeGenerationCts.Cancel();
        }
        AppLogger.AI.Info("Answer stopped by the user");
        return true;
    }

    public void RetryLastFailedResponse()
    {
        PrimaryGenerationRequest? request;
        lock (_requestLock)
        {
            if (_activeGenerationCts is not null || _lastFailedRequest is null)
            {
                return;
            }
            request = _lastFailedRequest;
        }

        if (!SubscriptionService.Shared.TryBeginRegeneration())
        {
            EventBus.Shared.PublishWarning(new WarningEvent("AI", "Regeneration is cooling down. Try again shortly."));
            return;
        }

        _ = GenerateResponseAsync(
            request.Question,
            request.Category,
            request.DetectedLanguage,
            request.Analysis);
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

            await ConversationContextManager.Shared.AwaitReferenceVectorAsync(ReferenceTurn(setup.Context.Question));
            liveGeneration = BuildLiveGenerationPlan(setup.Context);
            if (await TryPublishSpeculativeResponseAsync(setup.Context, liveGeneration.Policy))
            {
                return;
            }

            EnsureLiveGenerationAvailable(setup.CanUseBillableAi);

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
        IReadOnlyList<string> fallbackFollowUps = [];
        // Sync rate limiter to the plan's actual RPM
        _rateLimiter.SetMaxRequestsPerMinute(SubscriptionService.Shared.MaxRPM);

        var canUseBillableAi = SubscriptionService.Shared.CanStartBillableRequest;
        // macOS only surfaces contextual suggestions after the explicit
        // prolonged-silence gate; never spend or render them eagerly here.
        var shouldAwaitFollowUps = false;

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

    private ActiveGeneration BeginPrimaryGeneration()
    {
        lock (_requestLock)
        {
            _alternativesCts?.Cancel();
            _latestCompletedResponseId = Guid.Empty;
            _followUpRefreshCts?.Cancel();
            _followUpRefreshCts = null;

            _activeGenerationCts?.Cancel();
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
        int totalWords = candidateTurns.Sum(t => SpokenText.WordCount(t.Text));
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

            _alternativesCts?.Cancel();
            _latestCompletedResponseId = Guid.Empty;
            _followUpRefreshCts?.Cancel();
            _followUpRefreshCts = null;

            _speculativeCts?.Cancel();
            _speculativeCts?.Dispose();
            _speculativeCts = null;
            _speculativePartialText = null;
            _speculativeResult = null;

            _silenceSuggestionsCts?.Cancel();
            _silenceSuggestionsCts?.Dispose();
            _silenceSuggestionsCts = null;
        }
    }

    /// <summary>Every answer model is served through OpenRouter.</summary>
    private static string RequestTypeForModel(string model, bool streaming)
    {
        _ = model;
        return streaming ? "openrouter_stream" : "openrouter_generate";
    }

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
        ProxyBackpressureState.Update(response.Headers);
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
        lock (_sessionTurnsLock)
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
        => SnapshotSessionTurns()
            .Where(turn => !string.Equals(turn.Speaker, "ai", StringComparison.OrdinalIgnoreCase))
            .Where(turn => !string.IsNullOrWhiteSpace(turn.Text))
            .TakeLast(AppConfig.FollowUpContextTurns)
            .Select(turn => new ConversationTurn
            {
                Id = turn.Id, Timestamp = turn.Timestamp,
                Speaker = turn.Speaker,
                Text = turn.Text,
                Category = turn.Category,
                Source = turn.Source, SpeakerIdentityId = turn.SpeakerIdentityId, VoiceNumber = turn.VoiceNumber, SpeakerName = turn.SpeakerName, SpeakerNameAppliesToVoice = turn.SpeakerNameAppliesToVoice,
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
        // OpenRouter list prices, 2026-09-24 / 2026-10-27 (macOS GeminiModel
        // cost parity). An estimate for telemetry; the proxy bills what
        // OpenRouter charged.
        (double inputRate, double outputRate) = model switch
        {
            AppConfig.FallbackGeminiModel => (0.087 / 1_000_000, 0.35 / 1_000_000),
            AppConfig.DeepSeekV41FlashModel => (0.14 / 1_000_000, 0.42 / 1_000_000),
            AppConfig.Glm53FlashModel => (0.15 / 1_000_000, 0.50 / 1_000_000),
            AppConfig.ClaudeSonnetModel => (2.00 / 1_000_000, 10.00 / 1_000_000),
            _ => (0.10 / 1_000_000, 0.50 / 1_000_000),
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
            null or "" => AppConfig.PrimaryGeminiModel,
            var value => value,
        };
    }

    private async Task<List<string>> GenerateAlternativesAsync(string prompt, string systemPrompt, string model, double temperature, int maxTokens, string primary, CancellationToken cancellationToken)
    {
        if (!CanGenerateBillableAlternative() || !SubscriptionService.Shared.TryBeginAlternatives())
            throw new UserFacingException("Alternates are temporarily unavailable. Check your connection or credits and try again shortly.");
        AlternativeRequestsThisSession += 1;
        var result = await GenerateViaProxyAsync(new ProxyRequestOptions(
            RequestTypeForModel(model, streaming: false),
            prompt + "\n\nWrite two distinct grounded responses, taking different approaches. Separate them with exactly --- on its own line. No labels or preamble.",
            systemPrompt, model, temperature, maxTokens, HttpCompletionOption.ResponseContentRead, cancellationToken)
            { IsBackground = true });
        cancellationToken.ThrowIfCancellationRequested();
        var seed = primary.Trim();
        var parsed = MeetingFlowCoreMethods.ParseResponseAlternatives(
            seed.Length >= 20 ? seed + "\n---\n" + result.Text : result.Text, minimumLength: 20);
        return parsed.Where(text => !string.Equals(text.Trim(), seed, StringComparison.Ordinal)).Take(2).ToList();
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
        string? billingModel = null,
        bool isRefinement = false)
    {
        // macOS supersededAnswer: the answer to a continued turn replaces the
        // answer its first half got, in the pager and in history, instead of
        // standing beside it as a second answer.
        Guid? superseded = null;
        (Guid TurnId, string Text) answered = default;
        bool answersTurn = false;
        lock (_generationTurns) answersTurn = _generationTurns.Remove(responseId, out answered);
        if (!isRefinement && answersTurn)
            superseded = TurnContinuationPolicy.SupersededAnswer(_lastDelivered, answered.TurnId, answered.Text);
        if (superseded is { } replaced)
        {
            ConversationContextManager.Shared.RemoveAnswer(replaced);
            AppLogger.AI.Info("Answer to the continued turn replaced its half-answer");
        }
        if (!isRefinement && superseded is null) QuestionsAnswered += 1;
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

        var answerTurnId = Guid.NewGuid();
        if (!isRefinement && answersTurn) _lastDelivered = (answered.TurnId, answered.Text, answerTurnId);
        ConversationContextManager.Shared.AddTurn(new ConversationTurn
        {
            Id = answerTurnId,
            Speaker = "ai",
            Text = responseText,
            Confidence = 1.0f,
            DetectedLanguage = WhisperService.GetCurrentLanguageCode(),
            Category = category,
            UtteranceIntent = "statement",
            Timestamp = DateTime.UtcNow
        });

        _latestCompletedResponseId = responseId;
        if (billable && !isRefinement) ScheduleUsageRefresh();
        EventBus.Shared.PublishResponseComplete(new ResponseCompleteEvent(
            responseId,
            responseText,
            category,
            latencyMs,
            inputTokens,
            outputTokens,
            alternativeTexts ?? [],
            followUpSuggestions ?? [], IsRefinement: isRefinement, ReplacesPrevious: superseded is not null));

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
                RequestTypeForModel(AppConfig.FollowUpGenerationModel, streaming: false),
                prompt,
                BuildFollowUpSystemPrompt(request.Profile.MeetingType),
                AppConfig.FollowUpGenerationModel,
                0.2,
                AppConfig.FollowUpGenerationMaxOutputTokens,
                HttpCompletionOption.ResponseContentRead,
                linkedCts.Token)
            {
                IsBackground = true,
            });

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


    /// <summary>
    /// The turn a question's reference query is computed from. Its text is all
    /// that matters: <see cref="BuildPrompt"/> builds the same shape, so the
    /// prefetched vector is found by the query text it searches with.
    /// </summary>
    private static ConversationTurn ReferenceTurn(string question) =>
        new() { Speaker = "interviewer", Text = question };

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
        => BuildHistorySectionForPrompt(SnapshotSessionTurns(), currentQuestion);

    private List<ConversationTurn> SnapshotSessionTurns()
    {
        var voices = ConversationContextManager.Shared.History
            .Where(t => t.SpeakerIdentityId != null && t.VoiceNumber != null)
            .DistinctBy(t => t.SpeakerIdentityId).ToDictionary(t => t.SpeakerIdentityId!, t => t.VoiceNumber);
        lock (_sessionTurnsLock)
        {
            return _sessionTurns.Select(turn => new ConversationTurn
            {
                Id = turn.Id, Timestamp = turn.Timestamp,
                Speaker = turn.Speaker,
                Text = turn.Text,
                Confidence = turn.Confidence,
                DetectedLanguage = turn.DetectedLanguage,
                Category = turn.Category,
                UtteranceIntent = turn.UtteranceIntent,
                Source = turn.Source, SpeakerIdentityId = turn.SpeakerIdentityId, VoiceNumber = turn.VoiceNumber ?? (turn.SpeakerIdentityId is { } voice ? voices.GetValueOrDefault(voice) : null), SpeakerName = turn.SpeakerName, SpeakerNameAppliesToVoice = turn.SpeakerNameAppliesToVoice,
                AiResponse = turn.AiResponse,
            }).ToList();
        }
    }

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
            MeetingModePolicy.ContextFingerprint(profile.EffectiveExtraContext),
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


    /// <summary>
    /// Non-streaming request with the macOS <c>generateResponseDetailed</c>
    /// resilience: a malformed reply or a provider failure (404, stalled 0,
    /// 502/503/504) is retried once on the other provider.
    /// </summary>
    private async Task<ProxyGenerationResult> GenerateViaProxyAsync(ProxyRequestOptions requestOptions)
    {
        string? alternate = AppConfig.EnableModelFallback ? AlternateModelFor(requestOptions.Model) : null;
        if (alternate is null) return await GenerateViaProxyOnceAsync(requestOptions);

        try
        {
            ProxyGenerationResult result = await GenerateViaProxyOnceAsync(requestOptions);
            if (!string.IsNullOrWhiteSpace(result.Text)) return result;
            AppLogger.AI.Warning($"Non-streaming request on {requestOptions.Model} returned no text; retrying with {alternate}");
        }
        catch (HttpRequestException ex) when (ShouldFallbackToConfiguredModel(ex, requestOptions.Model))
        {
            AppLogger.AI.Warning($"Non-streaming request failed for {requestOptions.Model}; retrying with {alternate}");
        }

        return await GenerateViaProxyOnceAsync(requestOptions with
        {
            Model = alternate,
            RequestType = RequestTypeForModel(alternate, streaming: false),
        });
    }

    private async Task<ProxyGenerationResult> GenerateViaProxyOnceAsync(ProxyRequestOptions requestOptions)
    {
        await _rateLimiter.ReserveRequestSlotAsync(requestOptions.CancellationToken);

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
                throw new UserFacingException("Authentication expired. Please sign in again.");
            }

            request = await BuildProxyRequestAsync(requestOptions with { ForceRefresh = true });
            response = await _httpClient.SendAsync(
                request,
                requestOptions.CompletionOption,
                requestOptions.CancellationToken);
        }

        if ((int)response.StatusCode == 429)
        {
            await ThrowProxyRateLimitAsync(response, requestOptions.CancellationToken);
        }

        if (response.StatusCode == HttpStatusCode.Forbidden || (int)response.StatusCode == 426)
        {
            await ThrowProxyRefusalAsync(response, requestOptions.CancellationToken);
        }

        if ((int)response.StatusCode >= 500)
        {
            _rateLimiter.RecordError();
        }

        response.EnsureSuccessStatusCode();
        return response;
    }

    private async Task ThrowProxyRateLimitAsync(HttpResponseMessage response, CancellationToken cancellationToken)
    {
        // A spent allowance is not pacing: backing off and retrying cannot
        // fix it, and "rate limited" hides the way out. The proxy marks it.
        var body = await response.Content.ReadAsStringAsync(cancellationToken);
        if (IsCreditsExhausted(body))
        {
            response.Dispose();
            _ = SubscriptionService.Shared.RefreshAsync();
            throw new UserFacingException(SubscriptionService.Shared.OutOfCreditsMessage);
        }
        _rateLimiter.RecordError();
        throw new HttpRequestException(
            $"Rate limited by AI proxy. Retry after {ParseRetryAfterSeconds(response):F0}s.",
            null,
            response.StatusCode);
    }

    private static async Task ThrowProxyRefusalAsync(HttpResponseMessage response, CancellationToken cancellationToken)
    {
        // Refusals the user can act on — confirm the email, upgrade for a
        // paid feature, a Free account the server will not fund, an app
        // too old to identify its device. The proxy's message says which;
        // a bare "403 Forbidden" would not. macOS parity.
        var body = await response.Content.ReadAsStringAsync(cancellationToken);
        var status = (int)response.StatusCode;
        response.Dispose();
        var refusal = ParseProxyRefusal(body);
        if (refusal.IsFreeTierRefusal || refusal.VerificationRequired)
        {
            _ = SubscriptionService.Shared.RefreshAsync();
        }
        throw new UserFacingException((refusal.VerificationRequired ? "Confirm your email address, then sign in again to use AI features."
            : refusal.IsFreeTierRefusal ? "Choose a paid plan in Subscription to use this AI feature."
            : status == 426
                ? "Update Meeting Flow to keep using AI features."
                : "This feature isn't available on your plan."));
    }

    internal readonly record struct ProxyRefusal(string? Message, bool VerificationRequired, bool IsFreeTierRefusal);

    internal static ProxyRefusal ParseProxyRefusal(string body)
    {
        try
        {
            using var doc = JsonDocument.Parse(body);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return default;
            string? message = root.TryGetProperty("error", out var error) && error.ValueKind == JsonValueKind.String
                ? error.GetString()
                : null;
            var verification = root.TryGetProperty("verification_required", out var v) && v.ValueKind == JsonValueKind.True;
            var freeTier = root.TryGetProperty("code", out var code) && code.ValueKind == JsonValueKind.String
                && code.GetString() == "free_tier_refused";
            return new ProxyRefusal(string.IsNullOrWhiteSpace(message) ? null : message, verification, freeTier);
        }
        catch (JsonException)
        {
            return default;
        }
    }

    internal static bool IsCreditsExhausted(string body)
    {
        try
        {
            using var doc = JsonDocument.Parse(body);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return false;
            if (root.TryGetProperty("code", out var code) && code.ValueKind == JsonValueKind.String)
                return code.GetString() == "credits_exhausted";
            // Older proxies: a 429 with `upgrade_required` and no retry scope.
            return root.TryGetProperty("upgrade_required", out var upgrade)
                && upgrade.ValueKind == JsonValueKind.True
                && !root.TryGetProperty("scope", out _);
        }
        catch (JsonException)
        {
            return false;
        }
    }

    private async Task<HttpRequestMessage> BuildProxyRequestAsync(ProxyRequestOptions requestOptions)
    {
        if (!SubscriptionService.Shared.CanStartBillableRequest)
        {
            throw new UserFacingException(SubscriptionService.Shared.OutOfCreditsMessage);
        }

        var model = SubscriptionService.Shared.ClampModelSelection(requestOptions.Model);
        var token = await SupabaseService.Shared.GetAccessTokenAsync(requestOptions.ForceRefresh);
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", requestOptions.RequestType);
        request.Headers.Add("x-model", model);
        request.Headers.Add("x-requested-model", requestOptions.Model);
        request.Headers.Add(DeviceIdentity.HeaderName, DeviceIdentity.Identifier);
        // The proxy treats a missing header as "interactive", so only the
        // background case needs sending — same contract as macOS.
        if (requestOptions.IsBackground)
        {
            request.Headers.Add("x-request-priority", "background");
        }

        // The server claims one saved-profile slot per distinct profile id and
        // enforces the plan's profile limit on it; without the header every
        // request used the shared legacy slot (macOS sends it on each request).
        if (ProxyProfileIdentifier.Current() is { } profileId)
        {
            request.Headers.Add("x-profile-id", profileId);
        }

        if (!string.IsNullOrWhiteSpace(requestOptions.Capability))
        {
            request.Headers.Add("x-capability", requestOptions.Capability);
        }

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


    public void Dispose()
    {
        _insightsCts?.Cancel();
        EventBus.Shared.OnSpeakerLabelChanged -= NameSpeaker;
        EventBus.Shared.OnNetworkStatusChanged -= HandleNetworkStatusChanged;
        SubscriptionService.Shared.PropertyChanged -= HandleSubscriptionChanged;
        LiveMeetingNotesService.Shared.Generate = null;
        LiveMeetingNotesService.Shared.Reset();
        CancelPendingWork();
        _contextManager.Dispose();
        _httpClient.Dispose();
    }
}
