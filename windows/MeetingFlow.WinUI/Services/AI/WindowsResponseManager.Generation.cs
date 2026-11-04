using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using SpeakerLabel = MeetingFlow.WinUI.Models.SpeakerLabel;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    private async Task<bool> TryPublishCachedResponseAsync(PrimaryResponseContext context)
    {
        if (!CanReuseCachedAnswer(context) || !_answerLifecycle.IsCurrent(context.ResponseId)) return false;
        if (ResponseCache.Shared.Get(context.Question, context.CacheScope) is not { } cached)
        {
            return false;
        }

        // A cache entry can outlive the rules that produced it: the store has a
        // seven-day TTL, so an entry written by an earlier build is published by
        // this one. macOS revalidates every hit for exactly that reason, and a
        // cached answer that no longer passes is not worth showing.
        // macOS order: judge the stored text as stored (too shallow for this turn's
        // budget, or not model output at all), then sanitize it before finalizing.
        var cachePolicy = AdaptiveResponsePolicy.Resolve(
            new ConversationTurn { Text = context.Question, UtteranceIntent = context.Analysis.Intent.ToString(),
                Category = context.Category, DetectedLanguage = context.DetectedLanguage }, context.Profile);
        string? cachedText = NeedsMoreResponseDepth(cached.Text, cachePolicy) ||
                             MeetingFlowCoreMethods.IsInvalidGeneratedOutput(cached.Text)
            ? null
            : FinalizedResponseTextOrNull(MeetingFlowCoreMethods.SanitizeResponseOutput(cached.Text), context);
        if (cachedText is null)
        {
            AppLogger.AI.Warning("Cache entry withheld because it was not valid model output.");
            return false;
        }

        DiscardSpeculativeResponse();
        CacheHitsThisSession += 1;
        await PublishCompletedResponseAsync(
            context.ResponseId,
            cachedText,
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

    private async Task<bool> TryPublishSpeculativeResponseAsync(
        PrimaryResponseContext context,
        AdaptiveResponsePolicy policy)
    {
        ProxyGenerationResult? speculative = ConsumeSpeculativeResponse(context.Question);
        if (speculative is null || string.IsNullOrWhiteSpace(speculative.Text))
        {
            return false;
        }

        // macOS canReuseSpeculativeResponse: written for the same policy variant, not
        // a fragment of this turn's budget, and not cut off.
        if (!string.Equals(speculative.GeneratedPolicyKey, policy.CacheVariantKey, StringComparison.Ordinal) ||
            NeedsMoreResponseDepth(speculative.Text, policy) ||
            ResponseQualityValidator.IsLikelyCutOff(speculative.Text))
        {
            AppLogger.AI.Info("Speculative response not reusable for the final policy; generating normally");
            return false;
        }

        // A speculative answer that is not model output is dropped as stored; the
        // rest is sanitized before it is finalized (macOS deliverSpeculativeResponseIfAvailable).
        if (MeetingFlowCoreMethods.IsInvalidGeneratedOutput(speculative.Text))
        {
            AppLogger.AI.Warning("Speculative output withheld because it was not valid model output.");
            return false;
        }

        string responseText;
        try
        {
            responseText = FinalizeAndValidateResponseText(
                MeetingFlowCoreMethods.SanitizeResponseOutput(speculative.Text), context, policy);
        }
        catch (InvalidOperationException)
        {
            AppLogger.AI.Warning("Speculative output withheld because it failed final response validation");
            return false;
        }
        ResponseQualityScore quality = ResponseQualityValidator.Validate(
            responseText,
            context.Question,
            policy,
            context.DetectedLanguage,
            baseConfidence: 0.75f);
        if (quality.RequiresReplacement)
        {
            AppLogger.AI.Warning("Speculative output withheld because it failed response validation");
            return false;
        }

        int inputTokens = speculative.Usage?.PromptTokens ?? EstimateTokens(context.Question, context.DetectedLanguage);
        int outputTokens = speculative.Usage?.CandidateTokens ?? EstimateTokens(responseText, context.DetectedLanguage);
        CacheGeneratedResponse(context, new(responseText, outputTokens, []),
            new(quality.AdjustedConfidence, false, CanReuseCachedAnswer(context)));
        await PublishCompletedResponseAsync(
            context.ResponseId,
            responseText,
            context.Category,
            context.Stopwatch.ElapsedMilliseconds,
            inputTokens,
            outputTokens,
            alternativeTexts: [],
            followUpSuggestions: context.ShouldAwaitFollowUps ? [] : context.FallbackFollowUps,
            billingModel: AppConfig.FallbackGeminiModel);
        ScheduleFollowUpSuggestionRefreshIfNeeded(context);
        AppLogger.AI.Info("Speculative HIT — response delivered from partial transcription");
        return true;
    }

    /// <summary>
    /// A stored or speculative answer that is a fragment relative to this turn's
    /// budget (macOS <c>needsMoreResponseDepth</c>): below the short band nothing is
    /// too short; otherwise fewer than half the minimum words (and under six) is.
    /// A reply with a «fill-in cue» is a frame the speaker completes, so it is exempt.
    /// </summary>
    internal static bool NeedsMoreResponseDepth(string text, AdaptiveResponsePolicy policy) =>
        policy.Band >= AdaptiveResponseBand.Short &&
        !text.Contains('«') &&
        SpokenText.WordCount(text) < Math.Max(6, policy.MinWords / 2);

    /// <summary>
    /// Run stored text through the same finalization the live path uses, and
    /// return null if it is not usable. Policy fitting is deliberately omitted:
    /// this runs before the generation plan exists, matching macOS
    /// <c>finalizedResponseText(for:profile:text:)</c>.
    /// </summary>
    private string? FinalizedResponseTextOrNull(string text, PrimaryResponseContext context)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        if (MeetingFlowCoreMethods.IsInvalidGeneratedOutput(text)) return null;

        string finalized = MeetingFlowCoreMethods.FinalizeResponseText(
            text,
            ToCoreTurn(context),
            context.Profile.ToCoreProfile(),
            LatestPriorResponse());

        return MeetingFlowCoreMethods.IsInvalidGeneratedOutput(finalized) || HasProfileFactConflict(finalized, context)
            ? null : finalized;
    }

    private ProxyGenerationResult? ConsumeSpeculativeResponse(string finalText)
    {
        string? partial;
        ProxyGenerationResult? result;
        lock (_requestLock)
        {
            partial = _speculativePartialText;
            result = _speculativeResult;
            _speculativeCts?.Cancel();
            _speculativeCts?.Dispose();
            _speculativeCts = null;
            _speculativePartialText = null;
            _speculativeResult = null;
            _lastPartialDecisionWordCount = 0;
        }

        if (string.IsNullOrWhiteSpace(partial) || result is null)
        {
            return null;
        }

        bool hit = _speculativeEvidenceKey == ConversationContextManager.Shared.EvidenceKey(finalText)
            && !MeetingFlowCoreMethods.QuestionsDifferInMeaning(partial, finalText)
            && JaccardWordSimilarity(partial, finalText) >= AppConfig.SpeculativeSimilarityThreshold;
        PerformanceProfiler.Shared.RecordSpeculativeResult(hit);
        AppLogger.AI.Info(hit
            ? "Speculative response matched the final transcript"
            : "Speculative response discarded after final transcript changed");
        return hit ? result : null;
    }

    private void DiscardSpeculativeResponse()
    {
        lock (_requestLock)
        {
            _speculativeCts?.Cancel();
            _speculativeCts?.Dispose();
            _speculativeCts = null;
            _speculativePartialText = null;
            _speculativeResult = null;
            _lastPartialDecisionWordCount = 0;

            _silenceSuggestionsCts?.Cancel();
            _silenceSuggestionsCts?.Dispose();
            _silenceSuggestionsCts = null;
        }
    }

    internal static double JaccardWordSimilarity(string left, string right)
    {
        var leftWords = left.ToLowerInvariant()
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
            .ToHashSet();
        var rightWords = right.ToLowerInvariant()
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
            .ToHashSet();
        int union = leftWords.Union(rightWords).Count();
        return union == 0 ? 0 : (double)leftWords.Intersect(rightWords).Count() / union;
    }

    internal static bool IsLikelyQuestion(string text)
    {
        string normalized = text.Trim().ToLowerInvariant();
        string[] leads =
        [
            "who", "what", "when", "where", "why", "how", "can", "could",
            "would", "should", "do", "does", "did", "is", "are", "was",
            "were", "tell", "describe", "explain", "walk"
        ];
        return normalized.Contains('?') || leads.Any(lead => normalized.StartsWith(lead + " ", StringComparison.Ordinal));
    }

    private void EnsureLiveGenerationAvailable(bool canUseBillableAi)
    {
        if (!_networkMonitor.IsConnected)
        {
            // Retried by RetryConnectivityFailureIfRecent when the network returns.
            throw new UserFacingException(ConnectivityNotices.OfflineAnswerFailure);
        }

        if (!SupabaseService.Shared.IsAuthenticated)
        {
            throw new UserFacingException("Not authenticated. Please sign in.");
        }

        if (!canUseBillableAi)
        {
            throw new UserFacingException(SubscriptionService.Shared.BillableUnavailableReason);
        }
    }

    private LiveGenerationPlan BuildLiveGenerationPlan(PrimaryResponseContext context)
    {
        RefreshAnswerEvidence(context.ResponseId);
        var policy = AdaptiveResponsePolicy.Resolve(
            new ConversationTurn { Text = context.Question, UtteranceIntent = context.Analysis.Intent.ToString(),
                Category = context.Category, DetectedLanguage = context.DetectedLanguage }, context.Profile);
        var systemPrompt = BuildSystemPrompt(context.Profile, context.DetectedLanguage, context.Analysis);
        var prompt = BuildPrompt(
            context.Question,
            context.Category,
            context.DetectedLanguage,
            context.Profile,
            context.Analysis);
        var selectedModelRaw = AdaptiveModelSelector.Shared.SelectModel(
            SubscriptionService.Shared.EffectiveModel(_preferences.SelectedModel),
            _networkMonitor,
            _preferences.AdaptiveModelSelection);
        selectedModelRaw = SubscriptionService.Shared.ClampModelSelection(selectedModelRaw);
        var baseTemp = GetTemperatureForTurn(context.Profile.MeetingType, context.Analysis.Intent);
        var coreModel = CoreMappings.ParseGeminiModel(selectedModelRaw);
        var coreCategory = CoreMappings.ParseQuestionCategory(context.Category);
        var liveTokenBudget = (int)MeetingFlowCoreMethods.LiveTokenBudget(
            coreModel,
            policy.Core,
            coreCategory);
        return new LiveGenerationPlan(
            prompt,
            systemPrompt,
            selectedModelRaw,
            baseTemp,
            liveTokenBudget,
            policy);
    }

    private async Task GenerateAndPublishLiveResponseAsync(
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        PrimaryRequestsThisSession += 1;
        var streamResult = await StreamViaProxyWithFallbackAsync(context, plan, cancellationToken);

        cancellationToken.ThrowIfCancellationRequested();
        var refined = await RefineGeneratedResponseAsync(context, plan, streamResult, cancellationToken);
        var responseText = refined.Text;
        var inputTokens = streamResult.Usage?.PromptTokens ?? EstimateTokens(plan.Prompt, context.DetectedLanguage);
        var outputTokens = streamResult.Usage?.CandidateTokens ?? EstimateTokens(responseText, context.DetectedLanguage);
        var alternativeTexts = await GenerateAlternativesIfNeededAsync(context, plan, responseText, cancellationToken);

        CacheGeneratedResponse(context, new(responseText, outputTokens, alternativeTexts),
            new(refined.Confidence, refined.TimedOut, CanReuseCachedAnswer(context)));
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

    private sealed record AnswerCacheContent(string Text, int OutputTokens, List<string> Alternatives);

    private static bool CanReuseCachedAnswer(PrimaryResponseContext context)
    {
        if (ConversationContextManager.Shared.HasScreenContext) return false;
        if (ReferenceDocumentStore.Shared.Library is not null) return false;
        return MeetingFlowCoreMethods.IsSelfContainedQuestion(context.Question, context.DetectedLanguage);
    }

    private void CacheGeneratedResponse(PrimaryResponseContext context, AnswerCacheContent content, AnswerLifecycle.CacheCandidate candidate)
    {
        if (!_answerLifecycle.CanCache(context.ResponseId, candidate)) return;
        ResponseCache.Shared.Put(context.Question, new CachedResponse
        {
            Text = content.Text,
            Category = context.Category,
            LatencyMs = context.Stopwatch.ElapsedMilliseconds,
            EstimatedTokens = content.OutputTokens,
            AlternativeTexts = content.Alternatives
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
        PrimaryResponseContext context,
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

        // macOS GeminiAPIClient: an open circuit routes straight to the other
        // provider instead of waiting for another failure on the one that is down.
        string? alternate = AlternateModelFor(plan.SelectedModelRaw);
        if (alternate is not null && AppConfig.EnableModelFallback && !_circuitBreaker.ShouldAllowRequest())
        {
            AppLogger.AI.Info($"CircuitBreaker open: routing to fallback model {alternate}");
            request = request with { Model = alternate, RequestType = RequestTypeForModel(alternate, streaming: true) };
        }

        try
        {
            ProxyGenerationResult result = await StreamViaProxyAsync(request, context, plan.Policy);
            if (!StalledBeforeFirstToken(result))
            {
                _circuitBreaker.RecordSuccess();
                return result;
            }

            // The stream opened but produced nothing inside the first-token budget:
            // macOS treats this as a status-0 failure and retries on the other model.
            _circuitBreaker.RecordFailure();
            if (AlternateModelFor(request.Model) is not { } stalledAlternate || !AppConfig.EnableModelFallback)
            {
                return result;
            }

            AppLogger.AI.Warning($"Model {request.Model} produced no token in time, retrying with {stalledAlternate}");
            return await StreamOnAlternateModelAsync(request, stalledAlternate, context, plan);
        }
        catch (HttpRequestException ex) when (ShouldFallbackToConfiguredModel(ex, request.Model))
        {
            _circuitBreaker.RecordFailure();
            string fallback = AlternateModelFor(request.Model) ?? AppConfig.FallbackGeminiModel;
            AppLogger.AI.Warning($"Primary model {request.Model} unavailable, falling back to {fallback}");
            return await StreamOnAlternateModelAsync(request, fallback, context, plan);
        }
        catch (HttpRequestException)
        {
            _circuitBreaker.RecordFailure();
            throw;
        }
    }

    private async Task<ProxyGenerationResult> StreamOnAlternateModelAsync(
        ProxyRequestOptions request,
        string alternate,
        PrimaryResponseContext context,
        LiveGenerationPlan plan)
    {
        ProxyGenerationResult result = await StreamViaProxyAsync(request with
        {
            Model = alternate,
            RequestType = RequestTypeForModel(alternate, streaming: true)
        }, context, plan.Policy);

        // A fallback that answers is still a successful request for the user;
        // reset the breaker so a hidden primary failure cannot linger.
        if (StalledBeforeFirstToken(result)) _circuitBreaker.RecordFailure();
        else _circuitBreaker.RecordSuccess();
        return result;
    }

    private static bool StalledBeforeFirstToken(ProxyGenerationResult result) =>
        result.TimedOut && string.IsNullOrEmpty(result.Text);

    /// <summary>
    /// The other provider (shared rule <c>compatibility_fallback_model</c>), or
    /// null when the model has no distinct alternate.
    /// </summary>
    internal static string? AlternateModelFor(string modelRaw)
    {
        string alternate = MeetingFlowCoreMethods
            .CompatibilityFallbackModel(CoreMappings.ParseGeminiModel(modelRaw))
            .ToModelId();
        return string.Equals(alternate, CoreMappings.ParseGeminiModel(modelRaw).ToModelId(), StringComparison.Ordinal)
            ? null
            : alternate;
    }

    internal static bool ShouldFallbackToConfiguredModel(HttpRequestException ex, string selectedModelRaw)
    {
        if (!AppConfig.EnableModelFallback)
        {
            return false;
        }

        // Every model retries on the other provider (shared rule
        // `compatibility_fallback_model`); only a model with no alternate cannot.
        if (AlternateModelFor(selectedModelRaw) is null)
        {
            return false;
        }

        // Shared rule (Rust `should_fallback_after_http_error`, macOS parity):
        // switch provider for a withdrawn model, a stalled stream or a provider
        // failure. 429 and other 4xx are about the user's plan or request and
        // would be refused identically on the other model.
        var statusCode = (int)(ex.StatusCode ?? 0);
        return statusCode is 0 or 404 or 502 or 503 or 504;
    }

    private async Task<List<string>> GenerateAlternativesIfNeededAsync(
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        string primary,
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
            primary,
            cancellationToken);
    }

}
