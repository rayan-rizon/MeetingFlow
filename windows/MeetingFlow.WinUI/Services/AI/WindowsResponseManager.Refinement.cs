using System;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using uniffi.meeting_flow_core;
using SpeakerLabel = MeetingFlow.WinUI.Models.SpeakerLabel;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    // A turn may pass several validators, but it may buy at most one recovery
    // request.  The manager serializes generation per live turn.
    private int _qualityRetriesUsedForCurrentTurn;
    private const int MaxQualityRetriesPerTurn = 1;
    private readonly record struct RetryDirective(
        bool ForceRelevance = false,
        bool ForcePlainLanguage = false,
        bool ForceTextCleanup = false,
        bool ForceContinuation = false,
        bool ForceFactAccuracy = false);

    private readonly record struct RefinementContext(
        PrimaryResponseContext Response,
        LiveGenerationPlan Plan);

    private async Task<RefinedGenerationResult> RefineGeneratedResponseAsync(
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        ProxyGenerationResult streamResult,
        CancellationToken cancellationToken)
    {
        Interlocked.Exchange(ref _qualityRetriesUsedForCurrentTurn, 0);
        string current = PrepareInitialStreamText(streamResult);
        if (NeedsStreamRecovery(current, streamResult, context, plan.Policy))
        {
            current = await RecoverInitialStreamTextAsync(context, plan, current, cancellationToken);
        }
        EnsureReliableResponseText(current);

        var quality = ValidateWithSessionCoherence(
            current,
            context,
            plan.Policy,
            baseConfidence: streamResult.TimedOut ? 0.70f : 0.85f);
        var refinement = new RefinementContext(context, plan);
        current = AutoFixQualityIssues(current, quality);
        current = await ReplaceLowQualityResponseAsync(current, quality, refinement, cancellationToken);
        current = await ImproveGenericResponseAsync(current, context, plan, cancellationToken);
        current = await ExpandAmbiguousFollowUpAsync(current, context, plan, cancellationToken);
        current = await ExpandInterviewResponseAsync(current, context, plan, cancellationToken);
        current = await RefineClientCallResponseAsync(current, context, plan, cancellationToken);
        current = await RepairTextIntegrityAsync(current, context, plan, cancellationToken);

        current = FinalizeAndValidateResponseText(current, context, plan.Policy);
        var finalQuality = ValidateWithSessionCoherence(current, context, plan.Policy);
        float confidence = finalQuality.RequiresReplacement ? 0.65f : finalQuality.AdjustedConfidence;
        return new RefinedGenerationResult(current, confidence);
    }

    private static string PrepareInitialStreamText(ProxyGenerationResult streamResult)
    {
        string current = streamResult.Text.Trim();
        return streamResult.TimedOut
            ? MeetingFlowCoreMethods.TruncateToLastCompleteSentence(current)
            : current;
    }

    private static bool NeedsStreamRecovery(
        string current,
        ProxyGenerationResult streamResult,
        PrimaryResponseContext context,
        AdaptiveResponsePolicy policy)
    {
        if (string.IsNullOrWhiteSpace(current) || !streamResult.FinishedCleanly) return true;
        if (streamResult.Degenerate && WordCount(current) < 40) return true;
        return ResponseQualityValidator.IsLikelyCutOff(
            current,
            (int)MeetingFlowCoreMethods.CutOffSignalThreshold(policy.Core),
            policy,
            AdaptiveResponsePolicy.IsRolePlay(context.Question));
    }

    private async Task<string> RecoverInitialStreamTextAsync(
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        string current,
        CancellationToken cancellationToken)
    {
        var recovered = await RecoverStreamResponseAsync(context, plan, cancellationToken);
        return recovered is null ? current : recovered.Text.Trim();
    }

    private static void EnsureReliableResponseText(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
        {
            throw new UserFacingException(
                "The AI response ended before a reliable answer was available.");
        }
    }

    private static string AutoFixQualityIssues(string current, ResponseQualityScore quality)
    {
        if (quality.FillerPenalty <= 0 && quality.PlaceholderPenalty <= 0) return current;
        string fixedText = ResponseQualityValidator.AutoFix(current);
        return string.IsNullOrWhiteSpace(fixedText) ? current : fixedText;
    }

    private async Task<string> ReplaceLowQualityResponseAsync(
        string current,
        ResponseQualityScore quality,
        RefinementContext refinement,
        CancellationToken cancellationToken)
    {
        bool factConflict = HasProfileFactConflict(current, refinement.Response);
        if (!quality.RequiresReplacement && !factConflict) return current;
        var retry = await QualityRetryAsync(
            refinement.Response,
            refinement.Plan,
            cancellationToken,
            new RetryDirective(
                ForceRelevance: factConflict,
                ForceTextCleanup: factConflict,
                ForceFactAccuracy: factConflict));
        return retry?.Text ??
            throw new UserFacingException("The AI returned an unreliable answer. Try again.");
    }

    private async Task<string> ImproveGenericResponseAsync(
        string current,
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        if (!ResponseQualityValidator.IsLikelyGenericOffTopic(
                current,
                context.Question,
                context.DetectedLanguage))
        {
            return current;
        }

        var retry = await QualityRetryAsync(
            context,
            plan,
            cancellationToken,
            new RetryDirective(ForceRelevance: true));
        return retry is not null && ShouldAcceptRefinedReplacement(current, retry.Text, context)
            ? retry.Text
            : current;
    }

    private async Task<string> ExpandAmbiguousFollowUpAsync(
        string current,
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        if (!MeetingFlowCoreMethods.IsAmbiguousFollowUpQuestion(context.Question) ||
            WordCount(current) >= 18)
        {
            return current;
        }

        var retry = await QualityRetryAsync(
            context,
            plan,
            cancellationToken,
            new RetryDirective(ForceRelevance: true, ForceContinuation: true));
        return retry?.Text ?? current;
    }

    private async Task<string> ExpandInterviewResponseAsync(
        string current,
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        string meetingType = MeetingFlowCoreMethods.NormalizeMeetingType(context.Profile.MeetingType);
        if (meetingType != "interview") return current;
        if (context.Analysis.Intent != UtteranceIntent.Question) return current;
        if (string.Equals(context.Category, "Small Talk", StringComparison.OrdinalIgnoreCase)) return current;
        if (WordCount(current) >= 55) return current;

        var retry = await QualityRetryAsync(
            context,
            plan,
            cancellationToken,
            new RetryDirective(ForceRelevance: true));
        return retry?.Text ?? current;
    }

    private async Task<string> RefineClientCallResponseAsync(
        string current,
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        if (MeetingFlowCoreMethods.NormalizeMeetingType(context.Profile.MeetingType) != "clientcall")
        {
            return current;
        }

        bool violatesRules =
            ResponseQualityValidator.HasUnpromptedClientCallJargon(current, context.Question) ||
            ResponseQualityValidator.HasSelfFocusedClientCallOpening(current);
        if (violatesRules)
        {
            var retry = await QualityRetryAsync(
                context,
                plan,
                cancellationToken,
                new RetryDirective(ForcePlainLanguage: true));
            if (retry is not null && IsValidClientCallReplacement(retry.Text, context.Question))
            {
                current = retry.Text;
            }
        }

        // A retry that still opens on the speaker keeps the model's wording: the
        // canned opener that used to replace its first sentence deleted the
        // answer itself (macOS parity).
        return current;
    }

    private static bool IsValidClientCallReplacement(string text, string question) =>
        !ResponseQualityValidator.HasUnpromptedClientCallJargon(text, question) &&
        !ResponseQualityValidator.HasSelfFocusedClientCallOpening(text);

    private async Task<string> RepairTextIntegrityAsync(
        string current,
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        if (!ResponseQualityValidator.HasTextIntegrityIssues(current)) return current;
        var retry = await QualityRetryAsync(
            context,
            plan,
            cancellationToken,
            new RetryDirective(ForceTextCleanup: true));
        if (retry is null) return current;

        // macOS sanitizes the cleanup retry before judging it: the retry is the one
        // place model reasoning/meta-commentary and spacing artifacts reappear.
        string sanitizedRetry = MeetingFlowCoreMethods.SanitizeResponseOutput(retry.Text);
        return !ResponseQualityValidator.HasTextIntegrityIssues(sanitizedRetry)
            ? sanitizedRetry
            : current;
    }

    private async Task<ProxyGenerationResult?> RecoverStreamResponseAsync(
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken)
    {
        if (Interlocked.Increment(ref _qualityRetriesUsedForCurrentTurn) > MaxQualityRetriesPerTurn)
        {
            return null;
        }
        try
        {
            PrimaryRequestsThisSession += 1;
            var coreModel = CoreMappings.ParseGeminiModel(plan.SelectedModelRaw);
            int recoveryBudget = (int)MeetingFlowCoreMethods.RecoveryTokenBudget(
                coreModel,
                (uint)Math.Max(0, plan.MaxTokens),
                plan.Policy.Core);
            var recovered = await GenerateViaProxyAsync(new ProxyRequestOptions(
                RequestTypeForModel(plan.SelectedModelRaw, streaming: false),
                plan.Prompt,
                plan.SystemPrompt,
                plan.SelectedModelRaw,
                plan.BaseTemperature,
                recoveryBudget,
                HttpCompletionOption.ResponseContentRead,
                cancellationToken));
            if (!string.IsNullOrWhiteSpace(recovered.Text) &&
                !ResponseQualityValidator.IsLikelyCutOff(recovered.Text, minimumWordsForSignal: 8))
            {
                // The bounded non-streaming fallback is sanitized like macOS before delivery.
                return recovered with { Text = MeetingFlowCoreMethods.SanitizeResponseOutput(recovered.Text) };
            }

            return await QualityRetryAsync(context, plan, cancellationToken);
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"Incomplete-stream recovery failed: {ex.Message}");
            return await QualityRetryAsync(context, plan, cancellationToken);
        }
    }

    private async Task<ProxyGenerationResult?> QualityRetryAsync(
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        CancellationToken cancellationToken,
        RetryDirective directive = default)
    {
        try
        {
            PrimaryRequestsThisSession += 1;
            var request = BuildQualityRetryRequest(context, plan, directive, cancellationToken);
            var result = await GenerateViaProxyAsync(request);
            return NormalizeQualityRetryResult(result, context, plan.Policy, directive);
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"Quality retry failed: {ex.Message}");
            return null;
        }
    }

    private static ProxyRequestOptions BuildQualityRetryRequest(
        PrimaryResponseContext context,
        LiveGenerationPlan plan,
        RetryDirective directive,
        CancellationToken cancellationToken)
    {
        var primaryModel = CoreMappings.ParseGeminiModel(plan.SelectedModelRaw);
        string retryModel = MeetingFlowCoreMethods.QualityRetryModel(primaryModel).ToModelId();
        int retryBudget = (int)MeetingFlowCoreMethods.QualityRetryTokenBudget(
            primaryModel,
            plan.Policy.Core,
            CoreMappings.ParseQuestionCategory(context.Category));
        string retryPrompt = MeetingFlowCoreMethods.BuildQualityRetryPrompt(
            plan.Prompt,
            ToCoreTurn(context),
            new QualityRetryFlags(
                directive.ForceRelevance,
                directive.ForcePlainLanguage,
                directive.ForceTextCleanup,
                directive.ForceContinuation,
                directive.ForceFactAccuracy));
        return new ProxyRequestOptions(
            RequestTypeForModel(retryModel, streaming: false),
            retryPrompt,
            plan.SystemPrompt,
            retryModel,
            MeetingFlowCoreMethods.QualityRetryTemperature(plan.BaseTemperature),
            retryBudget,
            HttpCompletionOption.ResponseContentRead,
            cancellationToken);
    }

    private static ProxyGenerationResult? NormalizeQualityRetryResult(
        ProxyGenerationResult result,
        PrimaryResponseContext context,
        AdaptiveResponsePolicy policy,
        RetryDirective directive)
    {
        string trimmed = result.Text.Trim();
        if (string.IsNullOrWhiteSpace(trimmed)) return null;
        var quality = ResponseQualityValidator.Validate(
            trimmed,
            context.Question,
            policy,
            context.DetectedLanguage,
            baseConfidence: 0.75f);
        if (!IsAcceptableQualityRetry(trimmed, quality, context, directive)) return null;
        return result with { Text = AutoFixQualityIssues(trimmed, quality) };
    }

    private static bool IsAcceptableQualityRetry(
        string text,
        ResponseQualityScore quality,
        PrimaryResponseContext context,
        RetryDirective directive)
    {
        if (quality.RequiresReplacement) return false;
        if (ResponseQualityValidator.IsLikelyGenericOffTopic(
                text,
                context.Question,
                context.DetectedLanguage)) return false;
        if (directive.ForcePlainLanguage && !IsValidClientCallReplacement(text, context.Question)) return false;
        return !directive.ForceTextCleanup || !ResponseQualityValidator.HasTextIntegrityIssues(text);
    }

    private string FinalizeAndValidateResponseText(
        string responseText,
        PrimaryResponseContext context,
        AdaptiveResponsePolicy policy)
    {
        var coreTurn = ToCoreTurn(context);
        string? priorResponse = LatestPriorResponse();
        string finalized = MeetingFlowCoreMethods.FinalizeResponseText(
            responseText,
            coreTurn,
            context.Profile.ToCoreProfile(),
            priorResponse);
        finalized = MeetingFlowCoreMethods.FitResponseToPolicy(
            finalized,
            coreTurn,
            context.Profile.ToCoreProfile(),
            policy.Core);

        var quality = ResponseQualityValidator.Validate(
            finalized,
            context.Question,
            policy,
            context.DetectedLanguage);
        bool unusable = MeetingFlowCoreMethods.IsInvalidGeneratedOutput(finalized) ||
            HasProfileFactConflict(finalized, context) ||
            ResponseQualityValidator.IsLikelyCutOff(
                finalized,
                Math.Max(4, policy.MinWords / 3),
                policy,
                AdaptiveResponsePolicy.IsRolePlay(context.Question)) ||
            quality.RequiresReplacement ||
            ResponseQualityValidator.IsLikelyGenericOffTopic(finalized, context.Question, context.DetectedLanguage);
        if (unusable)
        {
            throw new UserFacingException("The AI returned unusable text. Try again.");
        }
        return finalized;
    }

    private static bool HasProfileFactConflict(string text, PrimaryResponseContext context) =>
        MeetingFlowCoreMethods.HasProfileFactConflictInMeeting(text, context.Question,
            context.Profile.ResumeText, context.Profile.ExtraContext,
            ConversationContextManager.Shared.HumanGroundingContext);

    private ResponseQualityScore ValidateWithSessionCoherence(
        string text,
        PrimaryResponseContext context,
        AdaptiveResponsePolicy policy,
        float baseConfidence = 0.85f)
    {
        var quality = ResponseQualityValidator.Validate(
            text,
            context.Question,
            policy,
            context.DetectedLanguage,
            baseConfidence);
        float coherence = ResponseQualityValidator.CheckSessionCoherence(
            text,
            SnapshotSessionTurns()
                .Where(turn => !string.IsNullOrWhiteSpace(turn.AiResponse))
                .Select(turn => turn.AiResponse!)
                .TakeLast(3)
                .ToList());
        return new ResponseQualityScore
        {
            BaseConfidence = quality.BaseConfidence,
            LengthAdherencePenalty = quality.LengthAdherencePenalty,
            FillerPenalty = quality.FillerPenalty,
            PlaceholderPenalty = quality.PlaceholderPenalty,
            QuestionEchoPenalty = quality.QuestionEchoPenalty,
            SubstancePenalty = quality.SubstancePenalty + GroundingPenaltyFor(text),
            LanguageMismatchPenalty = quality.LanguageMismatchPenalty,
            CoherencePenalty = coherence,
            TruncationPenalty = quality.TruncationPenalty,
        };
    }

    /// <summary>
    /// Charge an answer for quoting figures nobody in the meeting said.
    ///
    /// A wrong number delivered confidently is the worst thing this product can
    /// do, and it is the one failure the shape-based penalties cannot see. The
    /// check is a pass over the transcript in the shared core — no model call,
    /// no added cost — so it runs on every response. It compares by magnitude,
    /// so an answer that writes $184K for $184,000 is not punished for
    /// reformatting.
    ///
    /// Folded into substance: an answer built on numbers nobody said has not
    /// actually said anything about this meeting. Mirrors macOS
    /// <c>ResponseManager.applyGroundingPenalty</c>.
    /// </summary>
    private float GroundingPenaltyFor(string responseText)
    {
        string groundingContext = ConversationContextManager.Shared.GroundingContext;
        if (string.IsNullOrWhiteSpace(groundingContext)) return 0f;

        float penalty = MeetingFlowCoreMethods.GroundingPenalty(responseText, groundingContext);
        if (penalty <= 0) return 0f;

        var invented = MeetingFlowCoreMethods.UngroundedFigures(responseText, groundingContext);
        AppLogger.AI.Warning(
            $"Response quoted ungrounded figures: {string.Join(", ", invented)}");
        return penalty;
    }

    private static bool ShouldAcceptRefinedReplacement(
        string original,
        string refined,
        PrimaryResponseContext context)
    {
        if (string.IsNullOrWhiteSpace(original) || string.IsNullOrWhiteSpace(refined))
        {
            return false;
        }
        if (ResponseQualityValidator.IsLikelyCutOff(original) ||
            ResponseQualityValidator.IsLikelyGenericOffTopic(original, context.Question, context.DetectedLanguage))
        {
            return true;
        }
        return JaccardWordSimilarity(original, refined) >= 0.55;
    }

    private static int WordCount(string text) =>
        text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length;

    private static uniffi.meeting_flow_core.ConversationTurn ToCoreTurn(PrimaryResponseContext context) =>
        CoreMappings.ToCoreTurn(
            context.Question,
            SpeakerLabel.Interviewer,
            confidence: 1.0f,
            detectedLanguage: context.DetectedLanguage,
            category: context.Category,
            intent: IntentToString(context.Analysis.Intent));

    private string? LatestPriorResponse() =>
        SnapshotSessionTurns()
            .Where(turn => !string.IsNullOrWhiteSpace(turn.AiResponse))
            .Select(turn => turn.AiResponse)
            .LastOrDefault();

}
