using System;
using System.Linq;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
using SpeakerLabel = MeetingFlow.WinUI.Models.SpeakerLabel;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    /// <summary>
    /// Starts the same bounded speculative response used by macOS when an
    /// interviewer partial is already a plausible 12+ word question. Nothing
    /// is shown or committed until the final transcript confirms a close match.
    /// </summary>
    public void HandlePartialTranscription(PartialTranscriptionEvent evt)
    {
        string text = evt.Text.Trim();
        ObserveInterviewerActivity(evt, text);
        // Someone is speaking: the pause a skipped turn was waiting for has not come.
        if (text.Length > 0) CancelPauseAnswer();
        if (!ReplyModePolicy.AllowsSpeculation(ReplyModePolicy.Parse(AppPreferences.Shared.ReplyMode))) return;
        if (!CanStartSpeculation(evt, text)) return;

        // macOS handlePartialTranscription: a partial is only worth a speculative
        // answer when routing says it is a question. Obvious cases are decided
        // locally; the semantic model is consulted at most once per four new words.
        Models.TurnIntentAnalysis routingAnalysis = QuestionClassifier.Shared.Analyze(text);
        LiveTurnDecision? local = LiveTurnRoutingPolicy.LocalDecision(
            text, LiveTurnPhase.Partial, routingAnalysis, DecisionContext(text));
        int words = SpokenText.WordCount(text);

        CancellationTokenSource cts;
        lock (_requestLock)
        {
            if (_activeGenerationCts is not null ||
                _speculativePartialText is not null)
            {
                return;
            }

            if (local is not null)
            {
                if (local.Route != LiveTurnRoute.Answer) return;
            }
            else
            {
                if (words < _lastPartialDecisionWordCount + 4) return;
                _lastPartialDecisionWordCount = words;
            }

            _speculativeCts?.Cancel();
            _speculativeCts?.Dispose();
            _speculativeCts = new CancellationTokenSource();
            _speculativePartialText = text;
            _speculativeEvidenceKey = ConversationContextManager.Shared.EvidenceKey(text);
            _speculativeResult = null;
            cts = _speculativeCts;
        }

        // EventBus delivers on the UI dispatcher, matching macOS's MainActor
        // serialization for prompt/context reads. The HTTP await is naturally
        // asynchronous; an extra Task.Run would only introduce data races.
        _ = GenerateSpeculativeResponseAsync(text, cts, local, routingAnalysis);
    }

    private bool CanStartSpeculation(PartialTranscriptionEvent evt, string text)
    {
        if (evt.Speaker != SpeakerLabel.Interviewer) return false;
        int words = SpokenText.WordCount(text);
        if (words < AppConfig.SpeculativeMinWords) return false;
        if (!_networkMonitor.IsConnected || !SupabaseService.Shared.IsAuthenticated) return false;
        if (!SubscriptionService.Shared.CanStartBillableRequest) return false;
        if (ProxyBackpressureState.ShouldShedBackground) return false;
        return PerformanceProfiler.Shared.ShouldAllowSpeculation;
    }

    private async Task GenerateSpeculativeResponseAsync(
        string text,
        CancellationTokenSource cts,
        LiveTurnDecision? localDecision,
        Models.TurnIntentAnalysis routingAnalysis)
    {
        try
        {
            if (localDecision is null && !await ConfirmSpeculationRouteAsync(text, cts, routingAnalysis))
            {
                return;
            }

            string category = _contextManager.Classify(text).ToDisplayCategory();
            // Routing has already decided this partial is a question, so resolve the
            // same per-turn policy the final answer will use (macOS forces .question).
            TurnAnalysis analysis = new(UtteranceIntent.Question, NormalizeQuestionCategory(category));
            UserProfileModel profile = ProfileManager.Shared.ActiveProfile;
            AdaptiveResponsePolicy policy = AdaptiveResponsePolicy.Resolve(
                text,
                analysis.Intent.ToString(),
                analysis.Category,
                profile);
            if (policy.Core.requiresCode) return;
            string language = WhisperService.GetCurrentLanguageCode();
            string prompt = BuildPrompt(text, analysis.Category, language, profile, analysis);
            string systemPrompt = BuildSystemPrompt(profile, language, analysis);

            lock (_requestLock)
            {
                PrimaryRequestsThisSession += 1;
            }
            // macOS bets on the cheaper model for speculation and caps its output.
            ProxyGenerationResult result = await GenerateViaProxyAsync(new ProxyRequestOptions(
                RequestTypeForModel(AppConfig.FallbackGeminiModel, streaming: false),
                prompt,
                systemPrompt,
                AppConfig.FallbackGeminiModel,
                GetTemperatureForTurn(profile.MeetingType, analysis.Intent),
                Math.Min(policy.MaxOutputTokens, 320),
                HttpCompletionOption.ResponseContentRead,
                cts.Token)
            {
                // Speculation is a bet on what the speaker is about to finish
                // saying. It is the first thing that should stop under pressure.
                IsBackground = true,
            });

            cts.Token.ThrowIfCancellationRequested();
            lock (_requestLock)
            {
                if (ReferenceEquals(_speculativeCts, cts))
                {
                    // The policy variant it was written for decides, at the final
                    // transcript, whether it may stand in for the answer.
                    _speculativeResult = result with { GeneratedPolicyKey = policy.CacheVariantKey };
                    AppLogger.AI.Info($"Speculative response ready ({result.Text.Length} chars)");
                }
            }
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            AppLogger.AI.Debug($"Speculative generation skipped: {ex.Message}");
        }
    }

    /// <summary>
    /// Generates the macOS silence-coach suggestions only after the overlay's
    /// 30-second inactivity gate fires. The prompt, parser, and deterministic
    /// fallback all come from the shared core; only HTTP orchestration is native.
    /// </summary>
    public void GenerateSilenceSuggestions()
    {
        CancellationTokenSource cts;
        lock (_requestLock)
        {
            _silenceSuggestionsCts?.Cancel();
            _silenceSuggestionsCts?.Dispose();
            _silenceSuggestionsCts = new CancellationTokenSource();
            cts = _silenceSuggestionsCts;
        }
        _ = GenerateSilenceSuggestionsAsync(cts);
    }

    private async Task GenerateSilenceSuggestionsAsync(CancellationTokenSource owner)
    {
        var history = GetRelevantFollowUpHistory();
        if (!HasCandidateParticipation(history))
        {
            PublishSilenceSuggestions([]);
            ReleaseSilenceSuggestionsOwner(owner);
            return;
        }

        var profile = ProfileManager.Shared.ActiveProfile;
        if (!CanGenerateBillableSilenceSuggestions())
        {
            PublishSilenceSuggestions([]);
            ReleaseSilenceSuggestionsOwner(owner);
            return;
        }

        try
        {
            var generated = await GenerateSilenceSuggestionsWithFallbackAsync(history, profile, owner.Token);
            PublishSilenceSuggestions(generated);
        }
        catch (OperationCanceledException) when (!owner.Token.IsCancellationRequested)
        {
            PublishSilenceSuggestions([]);
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"Silence suggestion generation failed: {ex.Message}");
            PublishSilenceSuggestions([]);
        }
        finally
        {
            ReleaseSilenceSuggestionsOwner(owner);
        }
    }

    private async Task<System.Collections.Generic.List<string>> GenerateSilenceSuggestionsWithFallbackAsync(
        System.Collections.Generic.IReadOnlyList<ConversationTurn> history,
        UserProfileModel profile,
        CancellationToken cancellationToken)
    {
        foreach (var model in new[] { AppConfig.FollowUpGenerationModel, AppConfig.FallbackGeminiModel })
        {
            cancellationToken.ThrowIfCancellationRequested();
            try
            {
                var generated = await GenerateSilenceSuggestionsViaAiAsync(history, profile, model, cancellationToken);
                cancellationToken.ThrowIfCancellationRequested();
                if (generated.Count > 0) return generated;
            }
            catch (Exception) when (!cancellationToken.IsCancellationRequested)
            {
                // Retry with the other provider using the identical conversation.
            }
        }
        return [];
    }

    private static bool HasCandidateParticipation(System.Collections.Generic.IEnumerable<ConversationTurn> history) =>
        history.Any(turn => string.Equals(
            turn.Speaker,
            "candidate",
            StringComparison.OrdinalIgnoreCase));

    private bool CanGenerateBillableSilenceSuggestions()
    {
        if (!_networkMonitor.IsConnected || !SupabaseService.Shared.IsAuthenticated) return false;
        return SubscriptionService.Shared.CanStartBillableRequest;
    }

    private async Task<System.Collections.Generic.List<string>> GenerateSilenceSuggestionsViaAiAsync(
        System.Collections.Generic.IReadOnlyList<ConversationTurn> history,
        UserProfileModel profile,
        string model,
        CancellationToken ownerToken)
    {
        using var timeout = new CancellationTokenSource(
            TimeSpan.FromSeconds(AppConfig.FollowUpSuggestionAITimeoutSeconds));
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(ownerToken, timeout.Token);
        var snapshot = MeetingFlowCoreMethods.BuildFollowUpSnapshot(
            history.Select(ToCoreTurn).ToList(),
            maxTurns: 0);
        var coreProfile = profile.ToCoreProfile();
        string prompt = MeetingFlowCoreMethods.BuildSilenceGenerationPrompt(
            snapshot,
            coreProfile,
            maxResults: AppConfig.PrefetchMaxConcurrent);
        string systemPrompt = MeetingFlowCoreMethods.FollowUpGenerationSystemInstruction(coreProfile);
        var result = await GenerateViaProxyAsync(new ProxyRequestOptions(
            RequestTypeForModel(model, streaming: false),
            prompt,
            systemPrompt,
            model,
            0.2,
            AppConfig.FollowUpGenerationMaxOutputTokens,
            HttpCompletionOption.ResponseContentRead,
            linked.Token)
        {
            IsBackground = true,
        });
        return MeetingFlowCoreMethods.ParseGeneratedSilenceSuggestions(result.Text)
            .Select(suggestion => suggestion.text.Trim())
            .Where(text => !string.IsNullOrWhiteSpace(text))
            .Take(AppConfig.PrefetchMaxConcurrent)
            .ToList();
    }

    private static void PublishSilenceSuggestions(System.Collections.Generic.IReadOnlyList<string> suggestions) =>
        EventBus.Shared.PublishSilenceSuggestionsUpdated(new SilenceSuggestionsEvent(suggestions));

    private void ReleaseSilenceSuggestionsOwner(CancellationTokenSource owner)
    {
        lock (_requestLock)
        {
            if (ReferenceEquals(_silenceSuggestionsCts, owner))
            {
                _silenceSuggestionsCts.Dispose();
                _silenceSuggestionsCts = null;
            }
        }
    }

    private static uniffi.meeting_flow_core.ConversationTurn ToCoreTurn(ConversationTurn turn) =>
        CoreMappings.ToCoreTurn(
            turn.Text,
            turn.Speaker.ToLowerInvariant() switch
            {
                "interviewer" or "speaker" => SpeakerLabel.Interviewer,
                "candidate" => SpeakerLabel.Candidate,
                "ai" => SpeakerLabel.Ai,
                _ => SpeakerLabel.Unknown,
            },
            turn.Confidence,
            turn.DetectedLanguage,
            turn.Category ?? "unknown",
            turn.UtteranceIntent ?? "unknown");

}
