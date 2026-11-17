using System;
using System.Linq;
using System.Collections.Generic;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    private sealed record CompletedResponse(Guid Id, string Text, string Category)
    {
        public Guid TurnId { get; } = Guid.NewGuid();
        public long LatencyMs { get; init; }
        public int InputTokens { get; init; }
        public int OutputTokens { get; init; }
        public IReadOnlyList<string>? Alternatives { get; init; }
        public IReadOnlyList<string>? FollowUps { get; init; }
        public bool IsTemplate { get; init; }
        public bool Billable { get; init; }
        public string? BillingModel { get; init; }
        public bool IsRefinement { get; init; }
    }

    private void PublishCurrentResponse(CompletedResponse response)
    {
        if (!_answerLifecycle.IsCurrent(response.Id)) return;
        _answerLifecycle.CompleteRequest(response.Id);
        var superseded = UpdateAnswerHistory(response);
        AccumulateResponseUsage(response);
        if (_visualAnswer?.ResponseId != response.Id)
        {
            _visualAnswer = null;
            AttachResponseToLatestSpeakerTurn(response.Text, response.Category);
        }
        ConversationContextManager.Shared.AddTurn(new ConversationTurn
        {
            Id = response.TurnId, Speaker = "ai", Text = response.Text, Confidence = 1.0f,
            DetectedLanguage = WhisperService.GetCurrentLanguageCode(), Category = response.Category,
            UtteranceIntent = "statement", Timestamp = DateTime.UtcNow,
        });
        _latestCompletedResponseId = response.Id;
        if (response.Billable && !response.IsRefinement) ScheduleUsageRefresh();
        EventBus.Shared.PublishResponseComplete(new ResponseCompleteEvent(response.Id, response.Text,
            response.Category, response.LatencyMs, response.InputTokens, response.OutputTokens,
            response.Alternatives ?? [], response.FollowUps ?? [],
            IsRefinement: response.IsRefinement, ReplacesPrevious: superseded is not null));
        AppLogger.AI.Info($"{(response.IsTemplate ? "Template" : "Live")} response ready in {response.LatencyMs}ms");
    }

    private Guid? UpdateAnswerHistory(CompletedResponse response)
    {
        (Guid TurnId, string Text) answered;
        bool answersTurn;
        lock (_generationTurns) answersTurn = _generationTurns.Remove(response.Id, out answered);
        if (response.IsRefinement) return null;
        if (!answersTurn) { QuestionsAnswered++; return null; }
        var superseded = TurnContinuationPolicy.SupersededAnswer(_lastDelivered, answered.TurnId, answered.Text);
        if (superseded is { } replaced) ConversationContextManager.Shared.RemoveAnswer(replaced);
        else QuestionsAnswered++;
        _lastDelivered = (answered.TurnId, answered.Text, response.TurnId);
        return superseded;
    }

    private void AccumulateResponseUsage(CompletedResponse response)
    {
        if (response.Billable) SessionCost += EstimateCost(response.InputTokens, response.OutputTokens,
            ResolveBillingModel(response.BillingModel ?? _preferences.SelectedModel));
        _totalInputTokens += response.InputTokens;
        _totalOutputTokens += response.OutputTokens;
        if (response.LatencyMs <= 0) return;
        _totalLatencyMs += response.LatencyMs;
        _latencyCount++;
    }

    private readonly record struct CurrentRoute(RoutedTurn Route,
        uniffi.meeting_flow_core.ConversationSnapshot Snapshot, long ActivityRevision);
    private long _speakerActivityRevision;
    private readonly HashSet<string> _pendingRouteFingerprints = new();

    private async Task<CurrentRoute?> DecideCurrentRouteAsync(ConversationTurn turn, string text)
    {
        var snapshot = ConversationContextManager.Shared.AnswerSnapshot(turn);
        long activity;
        lock (_requestLock)
        {
            if (!_pendingRouteFingerprints.Add(snapshot.fingerprint)) return null;
            activity = _speakerActivityRevision;
        }
        try
        {
            var route = await DecideRouteAsync(text);
            if (route is not { } decision) return null;
            if (activity != _speakerActivityRevision) return null;
            if (!ConversationContextManager.Shared.IsCurrent(turn, snapshot)) return null;
            return new CurrentRoute(decision, snapshot, activity);
        }
        finally { lock (_requestLock) _pendingRouteFingerprints.Remove(snapshot.fingerprint); }
    }

    private bool TryClaimAutomaticAnswer(ConversationTurn turn, CurrentRoute route)
    {
        lock (_requestLock)
        {
            if (_speakerActivityRevision != route.ActivityRevision) return false;
            if (ConversationContextManager.Shared.History.LastOrDefault(t => t.Speaker == "interviewer")?.Id != turn.Id) return false;
            if (_lastAutomaticFingerprint == route.Snapshot.fingerprint) return false;
            if (!ConversationContextManager.Shared.IsCurrent(turn, route.Snapshot)) return false;
            _lastAutomaticFingerprint = route.Snapshot.fingerprint;
            return true;
        }
    }

    private void ObserveInterviewerActivity(PartialTranscriptionEvent evt, string text)
    {
        if (evt.Speaker != SpeakerLabel.Interviewer || text.Length == 0) return;
        lock (_requestLock) _speakerActivityRevision++;
        InvalidateAnswerForNewSpeech();
    }
    private void CaptureAnswerEvidence(Guid responseId, string question, Guid? turnId)
    {
        var history = ConversationContextManager.Shared.History;
        var turn = history.LastOrDefault(t => t.Id == turnId)
            ?? history.LastOrDefault(t => t.Speaker == "interviewer" && t.Text == question);
        if (turn is not null) _answerLifecycle.Refresh(responseId, LifecycleEvidence(turn));
    }

    private AnswerLifecycle.Evidence LifecycleEvidence(ConversationTurn turn)
    {
        var context = ConversationContextManager.Shared;
        var snapshot = context.AnswerSnapshot(turn);
        return new(snapshot.contextKey, () => context.IsCurrent(turn, snapshot),
            () => LifecycleEvidence(turn), () => context.CompleteRequest(turn));
    }

    private bool AnswerEvidenceIsCurrent(Guid responseId) => _answerLifecycle.IsCurrent(responseId);

    private void InvalidateAnswerForNewSpeech()
    {
        lock (_requestLock)
        {
            if (_activeGenerationCts is null) return;
            _answerLifecycle.Invalidate();
            _activeGenerationCts.Cancel();
            _lastAutomaticFingerprint = null;
        }
    }

    private void InvalidateAnswerForChangedEvidence()
    {
        if (!_answerLifecycle.EvidenceIsCurrent) InvalidateAnswerForNewSpeech();
    }

    private void RefreshAnswerEvidence(Guid responseId)
    {
        InvalidateAnswerForChangedEvidence();
        _answerLifecycle.Refresh(responseId);
    }

    private string CacheScopeForEvidence(PrimaryResponseContext context) =>
        BuildCacheScope(context.Question, context.Profile, context.Analysis, context.DetectedLanguage)
            + "|context:" + _answerLifecycle.ContextKey(context.ResponseId);
}
