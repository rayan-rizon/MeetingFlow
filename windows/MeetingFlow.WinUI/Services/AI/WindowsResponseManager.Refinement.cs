using System;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using uniffi.meeting_flow_core;
using SpeakerLabel = MeetingFlow.WinUI.Models.SpeakerLabel;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    private readonly record struct RetryDirective(
        bool ForceRelevance = false, bool ForcePlainLanguage = false,
        bool ForceTextCleanup = false, bool ForceContinuation = false, bool ForceFactAccuracy = false);

    private async Task<RefinedGenerationResult> RefineGeneratedResponseAsync(
        PrimaryResponseContext context, LiveGenerationPlan plan,
        ProxyGenerationResult streamResult, CancellationToken cancellationToken)
    {
        var recovered = await _answerLifecycle.RecoverAsync(context.ResponseId, new(
            new(streamResult.Text, streamResult.FinishedCleanly, streamResult.TimedOut, streamResult.Degenerate,
                streamResult.PreviewShown, streamResult.FinishReason),
            (int)MeetingFlowCoreMethods.CutOffSignalThreshold(plan.Policy.Core),
            () => RecoverOrdinaryAnswerAsync(context, plan, cancellationToken),
            () => RequestQualityRetryTextAsync(context, plan, default, cancellationToken),
            (uint)plan.Policy.MinWords, plan.Policy.Core.requiresCode));
        cancellationToken.ThrowIfCancellationRequested();
        if (recovered is null) throw new UserFacingException("The AI response ended before a reliable answer was available.");

        // Capture native facts once for this judgement, just as macOS does.
        string meetingText = ConversationContextManager.Shared.HumanGroundingContext;
        var quality = ValidateWithSessionCoherence(recovered.Text, context, plan.Policy,
            baseConfidence: recovered.TimedOut ? 0.70f : 0.85f);
        var evidence = new RefinementEvidence(context, plan.Policy, meetingText, recovered.PreviewShown);
        var result = await _answerLifecycle.RefineAsync(context.ResponseId, new(
            AssessCoreAnswer(recovered.Text, evidence, quality),
            CoreRefinementTurn(context, plan.Policy),
            text => AssessCoreAnswer(text, evidence),
            flags => RequestQualityRetryTextAsync(context, plan,
                new(flags.forceRelevance, flags.forcePlainLanguage, flags.forceTextCleanup,
                    flags.forceContinuation, flags.forceFactAccuracy), cancellationToken)));
        cancellationToken.ThrowIfCancellationRequested();
        if (result is null) throw new UserFacingException("The AI returned an unreliable answer. Try again.");
        return new RefinedGenerationResult(FinalizeAndValidateResponseText(result.Text, context, plan.Policy, recovered.PreviewShown), result.Confidence, recovered.TimedOut);
    }

    private async Task<string?> RecoverOrdinaryAnswerAsync(
        PrimaryResponseContext context, LiveGenerationPlan plan, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (!AnswerEvidenceIsCurrent(context.ResponseId)) return null;
        PrimaryRequestsThisSession += 1;
        int recoveryBudget = (int)MeetingFlowCoreMethods.RecoveryTokenBudget(
            CoreMappings.ParseGeminiModel(plan.SelectedModelRaw), (uint)Math.Max(0, plan.MaxTokens), plan.Policy.Core);
        var recovered = await GenerateViaProxyAsync(new ProxyRequestOptions(
            RequestTypeForModel(plan.SelectedModelRaw, streaming: false), plan.Prompt, plan.SystemPrompt,
            plan.SelectedModelRaw, plan.BaseTemperature, recoveryBudget,
            HttpCompletionOption.ResponseContentRead, cancellationToken));
        if (plan.Policy.Core.requiresCode && MeetingFlowCoreMethods.HitOutputLimit(recovered.FinishReason))
            return null;
        return string.IsNullOrWhiteSpace(recovered.Text) ? null : recovered.Text;
    }

    private async Task<string?> RequestQualityRetryTextAsync(
        PrimaryResponseContext context, LiveGenerationPlan plan, RetryDirective directive, CancellationToken token) =>
        (await QualityRetryAsync(context, plan, token, directive))?.Text;

    private static string ExpectedAnswerLanguage(PrimaryResponseContext context) =>
        MeetingFlowCoreMethods.EffectiveAnswerLanguage(new(context.DetectedLanguage, context.Profile.InterviewLanguage, SpokenText.FollowsQuestion(WhisperService.GetCurrentLanguageCode())));

    private static RefinementTurn CoreRefinementTurn(PrimaryResponseContext context, AdaptiveResponsePolicy policy) =>
        new(context.Question, ExpectedAnswerLanguage(context), context.Profile.ToCoreProfile().meetingType,
            ToCoreTurn(context).utteranceIntent, CoreMappings.ParseQuestionCategory(context.Category),
            policy.Core.band, (uint)policy.MinWords);

    /// <summary><c>ShownToUser</c>: words of the answer reached the screen, so it is committed text.</summary>
    private sealed record RefinementEvidence(PrimaryResponseContext Response, AdaptiveResponsePolicy Policy,
        string MeetingText, bool ShownToUser = false);

    private static RefinementAnswer AssessCoreAnswer(string text, RefinementEvidence evidence, ResponseQualityScore? initial = null)
    {
        var context = evidence.Response;
        var policy = evidence.Policy;
        var meetingText = evidence.MeetingText;
        var quality = initial ?? ResponseQualityValidator.Validate(text, context.Question, policy, ExpectedAnswerLanguage(context));
        return new(text, new uniffi.meeting_flow_core.ResponseQualityScore(
            quality.BaseConfidence, quality.LengthAdherencePenalty, quality.FillerPenalty, quality.PlaceholderPenalty,
            quality.QuestionEchoPenalty, quality.SubstancePenalty, quality.LanguageMismatchPenalty,
            quality.CoherencePenalty, quality.TruncationPenalty), NeedsMoreResponseDepth(text, policy),
            MeetingFlowCoreMethods.AnswerHasFactConflict(new(text, context.Question,
                context.Profile.ToCoreProfile(), meetingText)), evidence.ShownToUser);
    }

    private static string AutoFixQualityIssues(string current, ResponseQualityScore quality)
    {
        if (quality.FillerPenalty <= 0 && quality.PlaceholderPenalty <= 0) return current;
        string fixedText = ResponseQualityValidator.AutoFix(current);
        return string.IsNullOrWhiteSpace(fixedText) ? current : fixedText;
    }

    private static bool IsValidClientCallReplacement(string text, string question) =>
        !ResponseQualityValidator.HasUnpromptedClientCallJargon(text, question) &&
        !ResponseQualityValidator.HasSelfFocusedClientCallOpening(text);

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
        if (policy.Core.requiresCode && MeetingFlowCoreMethods.HitOutputLimit(result.FinishReason))
            return null;
        string trimmed = result.Text.Trim();
        if (string.IsNullOrWhiteSpace(trimmed)) return null;
        var quality = ResponseQualityValidator.Validate(
            trimmed,
            context.Question,
            policy,
            ExpectedAnswerLanguage(context),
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
                ExpectedAnswerLanguage(context))) return false;
        if (directive.ForcePlainLanguage && !IsValidClientCallReplacement(text, context.Question)) return false;
        return !directive.ForceTextCleanup || !ResponseQualityValidator.HasTextIntegrityIssues(text);
    }

    private string FinalizeAndValidateResponseText(
        string responseText,
        PrimaryResponseContext context,
        AdaptiveResponsePolicy policy,
        bool shownToUser = false)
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

        // macOS ResponseRefinement.deliverableText: shown text is judged after the core
        // has finished it (a cut-off ending trimmed), while the text delivered stays
        // the finalized one.
        string judged = shownToUser
            ? MeetingFlowCoreMethods.FinishShownAnswer(finalized, CoreRefinementTurn(context, policy))
            : finalized;
        var quality = ResponseQualityValidator.Validate(
            judged,
            context.Question,
            policy,
            ExpectedAnswerLanguage(context));
        bool unusable = MeetingFlowCoreMethods.RefinementVerdict(
            AssessCoreAnswer(judged, new(context, policy, ConversationContextManager.Shared.HumanGroundingContext, shownToUser), quality),
            CoreRefinementTurn(context, policy)) is not RefinementVerdict.Deliver;
        if (unusable)
        {
            throw new UserFacingException("The AI returned unusable text. Try again.");
        }
        return finalized;
    }

    private static bool HasProfileFactConflict(string text, PrimaryResponseContext context) =>
        MeetingFlowCoreMethods.AnswerHasFactConflict(new(text, context.Question,
            context.Profile.ToCoreProfile(), ConversationContextManager.Shared.HumanGroundingContext));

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
            ExpectedAnswerLanguage(context),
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
    /// <c>ResponseRefinement.initialAnswer</c>.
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

    private static uniffi.meeting_flow_core.ConversationTurn ToCoreTurn(PrimaryResponseContext context) =>
        CoreMappings.ToCoreTurn(
            context.Question,
            SpeakerLabel.Interviewer,
            confidence: 1.0f,
            detectedLanguage: ExpectedAnswerLanguage(context),
            category: context.Category,
            intent: IntentToString(context.Analysis.Intent));

    private string? LatestPriorResponse() =>
        SnapshotSessionTurns()
            .Where(turn => !string.IsNullOrWhiteSpace(turn.AiResponse))
            .Select(turn => turn.AiResponse)
            .LastOrDefault();

}
