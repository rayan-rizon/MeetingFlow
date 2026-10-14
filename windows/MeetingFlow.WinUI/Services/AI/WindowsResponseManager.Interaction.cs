using System;
using System.Linq;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    /// <summary>
    /// Rewrites the latest answer using the same focused interaction controls as
    /// macOS. This replaces the displayed answer; it is not a second interviewer
    /// turn and must never be routed through the silence/follow-up suggestion path.
    /// </summary>
    public void GenerateIntentResponse(string intent, string? displayedAnswer = null, Guid responseId = default)
    {
        if (!SupabaseService.Shared.IsAuthenticated ||
            !_networkMonitor.IsConnected ||
            !SubscriptionService.Shared.CanStartBillableRequest)
        {
            return;
        }

        lock (_requestLock)
        {
            if (_activeGenerationCts is not null || (responseId != Guid.Empty && responseId != _latestCompletedResponseId))
            {
                return;
            }
        }

        if (!SubscriptionService.Shared.TryBeginIntentClassification())
        {
            EventBus.Shared.PublishWarning(new WarningEvent("AI", "Answer refinement is cooling down. Try again shortly."));
            return;
        }

        _ = GenerateIntentResponseAsync(intent, displayedAnswer, responseId);
    }

    private async Task GenerateIntentResponseAsync(string intent, string? displayedAnswer, Guid expectedResponseId)
    {
        ConversationTurn? latestTurn;
        lock (_requestLock)
        {
            if (_activeGenerationCts is not null || (expectedResponseId != Guid.Empty && expectedResponseId != _latestCompletedResponseId))
            {
                return;
            }
        }

        latestTurn = SnapshotSessionTurns()
            .LastOrDefault(turn =>
                string.Equals(turn.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase) &&
                !string.IsNullOrWhiteSpace(turn.AiResponse));

        if (latestTurn is null || string.IsNullOrWhiteSpace(latestTurn.AiResponse))
        {
            return;
        }

        var profile = ProfileManager.Shared.ActiveProfile;
        var (instruction, outputTokenLimit) = InteractionInstruction(intent);
        var category = string.IsNullOrWhiteSpace(latestTurn.Category) ? "General" : latestTurn.Category;
        var responseId = Guid.NewGuid();
        var generation = BeginPrimaryGeneration();
        var startedAt = DateTime.UtcNow;
        var completed = false;

        EventBus.Shared.PublishIntentGenerationState(true);

        try
        {
            var systemPrompt = ConversationContextManager.Shared.BuildSystemInstruction(profile);
            var prompt = $"""
                CURRENT RESPONSE MODE:
                Rewrite the previous response while preserving its grounding in the current conversation.

                Original question: {latestTurn.Text}

                Previous response:
                {(string.IsNullOrWhiteSpace(displayedAnswer) ? latestTurn.AiResponse : displayedAnswer)}

                {instruction}
                """;

            var result = await GenerateViaProxyAsync(new ProxyRequestOptions(
                RequestTypeForModel(AppConfig.PrimaryGeminiModel, streaming: false),
                prompt,
                systemPrompt,
                AppConfig.PrimaryGeminiModel,
                Math.Min(GetTemperatureForTurn(profile.MeetingType, UtteranceIntent.Question) + 0.05, 1.0),
                outputTokenLimit,
                System.Net.Http.HttpCompletionOption.ResponseContentRead,
                generation.Token));

            generation.Token.ThrowIfCancellationRequested();
            if (string.IsNullOrWhiteSpace(result.Text))
            {
                throw new InvalidOperationException("Answer refinement returned no text.");
            }

            var outputTokens = result.Usage?.CandidateTokens ?? EstimateTokens(result.Text, profile.InterviewLanguage);
            var inputTokens = result.Usage?.PromptTokens ?? EstimateTokens(prompt, profile.InterviewLanguage);
            await PublishCompletedResponseAsync(
                responseId,
                result.Text.Trim(),
                category,
                (long)(DateTime.UtcNow - startedAt).TotalMilliseconds,
                inputTokens,
                outputTokens,
                alternativeTexts: [],
                followUpSuggestions: [],
                billingModel: AppConfig.PrimaryGeminiModel, isRefinement: true);
            completed = true;
        }
        catch (OperationCanceledException) when (generation.Token.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"Answer refinement failed: {ex.Message}");
            EventBus.Shared.PublishError(new ErrorEvent("AI", ErrorPresentation.Message(ex), ex));
        }
        finally
        {
            lock (_requestLock)
            {
                if (!completed && generation.Sequence == _generationSequence)
                    _latestCompletedResponseId = expectedResponseId;
            }
            CompletePrimaryGeneration(generation.Sequence);
            EventBus.Shared.PublishIntentGenerationState(false);
        }
    }

    private static (string Instruction, int OutputTokenLimit) InteractionInstruction(string intent) =>
        intent.Trim().ToLowerInvariant() switch
        {
            "shorter" => (
                "Rewrite the previous response as 2–3 speakable sentences. Keep its strongest relevant fact or result and remove unnecessary setup. Do not invent facts, metrics, tools, or experience.",
                220),
            "giveexample" or "addexample" => (
                "Add one concise, concrete example using only evidence in the profile, meeting context, or previous response. If no supported example exists, keep it general and transparent. Do not invent facts, metrics, tools, or experience.",
                AppConfig.MaxOutputTokens),
            "moretechnical" => (
                "Make the previous response more technically precise by explaining the supported mechanism, implementation choice, or trade-off. Do not invent technologies, architecture, metrics, or experience.",
                AppConfig.MaxOutputTokens),
            "strongerresult" => (
                "Strengthen the outcome and business impact in the previous response. Lead with the result and use only supported evidence or metrics. Do not invent results, numbers, or experience.",
                AppConfig.MaxOutputTokens),
            "clarify" => (
                "Return one concise clarification question the candidate can ask before answering. Do not answer the original question and do not invent context, facts, or assumptions.",
                96),
            _ => ("Rewrite the previous response for clearer, more direct delivery without changing its supported meaning.", 220)
        };
}
