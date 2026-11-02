using System;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Live turn routing (macOS <c>ResponseManager.decideRoute</c> and the partial
/// eligibility check). Decides whether an interviewer turn gets an answer, a
/// brief reply, or nothing.
/// </summary>
internal sealed partial class WindowsResponseManager
{
    private int _lastPartialDecisionWordCount;

    /// <summary>
    /// macOS <c>scheduleUsageRefresh</c>: answers share the metered-request
    /// reconciliation, which coalesces overlapping schedules and re-reads
    /// only the balance.
    /// </summary>
    private void ScheduleUsageRefresh() => SubscriptionService.Shared.ReconcileAIUsage();

    /// <summary>The conversation a routed turn replies to, for the decision model.</summary>
    private static LiveTurnDecisionContext DecisionContext(string text)
    {
        var evidence = ConversationContextManager.Shared.RoutingEvidence(text);
        return LiveTurnDecisionContext.From(
            ConversationContextManager.Shared.History,
            text,
            ProfileManager.Shared.ActiveProfile.MeetingType,
            SupabaseService.Shared.CurrentUser?.FullName) with
        { SupportingContext = evidence.Text, HasPendingRequest = evidence.HasPendingRequest };
    }

    private readonly record struct RoutedTurn(LiveTurnDecision Decision, TurnIntentAnalysis Analysis);

    /// <summary>
    /// Shared by live generation and any probe so both measure the same thing.
    /// Returns null when the caller was cancelled.
    /// </summary>
    private async Task<RoutedTurn?> DecideRouteAsync(string text, CancellationToken cancellationToken = default)
    {
        // The question's reference-document embedding takes about as long as
        // the decision; started here, it is usually ready when the prompt is built.
        ConversationContextManager.Shared.PrefetchReferenceVector(ReferenceTurn(text));
        TurnIntentAnalysis analysis = QuestionClassifier.Shared.Analyze(text);
        LiveTurnDecisionContext context = DecisionContext(text);
        LiveTurnDecision? local = LiveTurnRoutingPolicy.LocalDecision(text, LiveTurnPhase.Final, analysis, context);
        if (local is not null) return new RoutedTurn(local, analysis);

        try
        {
            LiveTurnDecision remote = await LiveTurnDecisionClient.Shared.DecideAsync(
                text, LiveTurnPhase.Final, analysis, cancellationToken, context);
            return new RoutedTurn(
                LiveTurnRoutingPolicy.Accepted(remote, LiveTurnPhase.Final, analysis),
                analysis);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            return null;
        }
        catch (Exception ex)
        {
            // A classifier outage must never leave the candidate without a reply
            // to a plain question, nor invent one for narration.
            AppLogger.AI.Warning($"Live-turn decision unavailable ({ex.Message}); using safe local fallback");
            return new RoutedTurn(LiveTurnRoutingPolicy.Fallback(LiveTurnPhase.Final, analysis, text), analysis);
        }
    }

    /// <summary>
    /// The routed analysis generation continues with: an answer is a question, a
    /// brief reply keeps the classified intent (check-in when unknown).
    /// </summary>
    private TurnAnalysis AnalysisForRoute(RoutedTurn routed, string fallbackCategory)
    {
        UtteranceIntent intent = routed.Decision.Route == LiveTurnRoute.Answer
            ? UtteranceIntent.Question
            : routed.Analysis.Intent switch
            {
                Models.UtteranceIntent.Unknown => UtteranceIntent.CheckIn,
                Models.UtteranceIntent.Question => UtteranceIntent.CheckIn,
                Models.UtteranceIntent.CheckIn => UtteranceIntent.CheckIn,
                Models.UtteranceIntent.Acknowledgement => UtteranceIntent.Acknowledgement,
                Models.UtteranceIntent.Instruction => UtteranceIntent.Instruction,
                Models.UtteranceIntent.Scheduling => UtteranceIntent.Scheduling,
                Models.UtteranceIntent.Statement => UtteranceIntent.Statement,
                Models.UtteranceIntent.Filler => UtteranceIntent.Filler,
                _ => UtteranceIntent.CheckIn,
            };

        string category = routed.Decision.Category is { } routedCategory
            ? routedCategory.DisplayName()
            : fallbackCategory;
        string label = intent == UtteranceIntent.Question
            ? NormalizeQuestionCategory(category)
            : IntentCategoryLabels.TryGetValue(intent, out var intentLabel) ? intentLabel : "General";
        return new TurnAnalysis(intent, label);
    }

    /// <summary>
    /// Partial eligibility: the semantic model is consulted for question-shaped
    /// fragments that cannot be settled locally. Clears the pending speculation
    /// when the verdict is anything but an answer.
    /// </summary>
    private async Task<bool> ConfirmSpeculationRouteAsync(
        string text,
        CancellationTokenSource cts,
        TurnIntentAnalysis analysis)
    {
        LiveTurnDecision decision;
        try
        {
            LiveTurnDecision remote = await LiveTurnDecisionClient.Shared.DecideAsync(
                text, LiveTurnPhase.Partial, analysis, cts.Token, DecisionContext(text));
            decision = LiveTurnRoutingPolicy.Accepted(remote, LiveTurnPhase.Partial, analysis);
        }
        catch (OperationCanceledException) when (cts.IsCancellationRequested)
        {
            return false;
        }
        catch
        {
            // An outage must never invent an answer for a fragment. The completed
            // turn still gets its normal path.
            decision = LiveTurnRoutingPolicy.Fallback(LiveTurnPhase.Partial, analysis);
        }

        if (cts.IsCancellationRequested) return false;
        if (decision.Route == LiveTurnRoute.Answer) return true;

        lock (_requestLock)
        {
            if (ReferenceEquals(_speculativeCts, cts))
            {
                // Keep the dedupe key so the same text is not decided again, but
                // do not hold a speculation open for a non-answer.
                _speculativeResult = null;
            }
        }
        return false;
    }
}
