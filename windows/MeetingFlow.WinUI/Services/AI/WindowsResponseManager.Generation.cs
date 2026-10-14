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
        if (ResponseCache.Shared.Get(context.Question, context.CacheScope) is not { } cached)
        {
            return false;
        }

        // A cache entry can outlive the rules that produced it: the store has a
        // seven-day TTL, so an entry written by an earlier build is published by
        // this one. macOS revalidates every hit for exactly that reason, and a
        // cached answer that no longer passes is not worth showing.
        string? cachedText = FinalizedResponseTextOrNull(cached.Text, context);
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

        string responseText;
        try
        {
            responseText = FinalizeAndValidateResponseText(speculative.Text, context, policy);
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
        CacheGeneratedResponse(context, responseText, outputTokens, []);
        await PublishCompletedResponseAsync(
            context.ResponseId,
            responseText,
            context.Category,
            context.Stopwatch.ElapsedMilliseconds,
            inputTokens,
            outputTokens,
            alternativeTexts: [],
            followUpSuggestions: context.ShouldAwaitFollowUps ? [] : context.FallbackFollowUps,
            billingModel: AppConfig.PrimaryGeminiModel);
        ScheduleFollowUpSuggestionRefreshIfNeeded(context);
        AppLogger.AI.Info("Speculative HIT — response delivered from partial transcription");
        return true;
    }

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

        }

        if (string.IsNullOrWhiteSpace(partial) || result is null)
        {
            return null;
        }

        bool hit = JaccardWordSimilarity(partial, finalText) >=
            AppConfig.SpeculativeSimilarityThreshold;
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
            throw new InvalidOperationException("No internet connection. Check your network, then try again.");
        }

        if (!SupabaseService.Shared.IsAuthenticated)
        {
            throw new InvalidOperationException("Not authenticated. Please sign in.");
        }

        if (!canUseBillableAi)
        {
            throw new InvalidOperationException(SubscriptionService.Shared.BillableUnavailableReason);
        }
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

        try
        {
            return await StreamViaProxyAsync(request, context, plan.Policy);
        }
        catch (HttpRequestException ex) when (ShouldFallbackToConfiguredModel(ex, plan.SelectedModelRaw))
        {
            AppLogger.AI.Warning($"Primary model {plan.SelectedModelRaw} unavailable, falling back to {AppConfig.FallbackGeminiModel}");
            return await StreamViaProxyAsync(request with {
                Model = AppConfig.FallbackGeminiModel,
                RequestType = RequestTypeForModel(AppConfig.FallbackGeminiModel, streaming: true)
            }, context, plan.Policy);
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
