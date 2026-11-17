using System;
using System.Threading.Tasks;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Owns one answer's identity, evidence and quality retry through final verdict.
/// Mirrors the macOS lifecycle; transport and presentation stay native adapters.
/// Completing an answer does not retire its identity: a validated replacement
/// may still belong to it. Only supersession, stop or session reset retires it.
/// </summary>
internal sealed class AnswerLifecycle
{
    internal readonly record struct AnswerId(Guid Value)
    {
        public static implicit operator AnswerId(Guid value) => new(value);
    }

    internal sealed record Evidence(string ContextKey, Func<bool> IsCurrent,
        Func<Evidence>? CaptureAgain = null, Action? CompleteRequest = null);
    internal sealed record CacheCandidate(float Confidence, bool TimedOut, bool Reusable);
    internal sealed record RefinedAnswer(string Text, float Confidence);
    internal sealed record Recovery(AnswerStreamRecovery.State State, int CutOffThreshold,
        Func<Task<string?>> Regenerate, Func<Task<string?>> Retry, uint MinWords = 0, bool RequiresCode = false);
    internal sealed record Refinement(RefinementAnswer Answer, RefinementTurn Turn,
        Func<string, RefinementAnswer> Assess, Func<QualityRetryFlags, Task<string?>> Retry);
    private readonly object _gate = new();
    private AnswerId? _active;
    private Evidence? _evidence;
    private bool _retrySpent;

    internal void Begin(AnswerId id, Evidence? evidence = null)
    {
        lock (_gate) { _active = id; _evidence = evidence; _retrySpent = false; }
    }

    internal void Invalidate()
    {
        lock (_gate) { _active = null; _evidence = null; }
    }

    internal bool EvidenceIsCurrent
    {
        get { lock (_gate) return _evidence?.IsCurrent() ?? true; }
    }

    internal bool Owns(AnswerId id)
    {
        lock (_gate) return _active == id;
    }

    internal bool IsCurrent(AnswerId id)
    {
        lock (_gate) return _active == id && EvidenceIsCurrent;
    }

    internal bool Refresh(AnswerId id, Evidence? evidence = null)
    {
        lock (_gate)
        {
            if (!IsCurrent(id)) return false;
            _evidence = evidence ?? _evidence?.CaptureAgain?.Invoke() ?? _evidence;
            return true;
        }
    }

    internal void CompleteRequest(AnswerId id)
    {
        lock (_gate)
        {
            if (IsCurrent(id)) _evidence?.CompleteRequest?.Invoke();
        }
    }

    internal string? ContextKey(AnswerId id)
    {
        lock (_gate) return IsCurrent(id) ? _evidence?.ContextKey ?? "" : null;
    }

    internal bool CanCache(AnswerId id, CacheCandidate candidate)
    {
        if (!candidate.Reusable || candidate.TimedOut) return false;
        return IsCurrent(id) && candidate.Confidence >= 0.60f;
    }

    private bool CanRetry(AnswerId id)
    {
        lock (_gate) return IsCurrent(id) && !_retrySpent;
    }

    internal async Task<string?> RetryAsync(AnswerId id, Func<Task<string?>> request)
    {
        lock (_gate)
        {
            if (!CanRetry(id)) return null;
            _retrySpent = true;
        }
        var text = await request();
        return IsCurrent(id) ? text : null;
    }

    internal async Task<AnswerStreamRecovery.State?> RecoverAsync(AnswerId id, Recovery request)
    {
        if (!IsCurrent(id)) return null;
        var recovery = new AnswerStreamRecovery(request.CutOffThreshold,
            async () => {
                if (!IsCurrent(id)) return null;
                var text = await request.Regenerate();
                return IsCurrent(id) ? text : null;
            }, () => RetryAsync(id, request.Retry), request.MinWords);
        var result = await recovery.RecoverAsync(request.State, request.RequiresCode);
        return IsCurrent(id) ? result : null;
    }

    /// <summary>One shared-core gate plan, one budgeted retry, one final verdict.</summary>
    internal async Task<RefinedAnswer?> RefineAsync(AnswerId id, Refinement request)
    {
        if (!IsCurrent(id)) return null;
        var answer = request.Answer with { text = Clean(request.Answer) };
        if (answer.shownToUser) answer = FinishShownAnswer(answer, request);
        string text = answer.text;
        var plan = MeetingFlowCoreMethods.PlanRefinement(answer, request.Turn, CanRetry(id));
        string? carried = await ApplyPlanAsync(id, request, text, plan);
        if (carried is null || !IsCurrent(id)) return null;
        // A replacement the retry wrote is new text nobody has seen, so it is judged as unseen.
        bool replaced = !string.Equals(carried, text, StringComparison.Ordinal);
        text = carried.Trim();
        var verdictAnswer = request.Assess(text);
        if (replaced) verdictAnswer = verdictAnswer with { shownToUser = false };
        if (MeetingFlowCoreMethods.RefinementVerdict(verdictAnswer, request.Turn) is not RefinementVerdict.Deliver)
            return null;
        float confidence = MeetingFlowCoreMethods.QualityRequiresReplacement(request.Answer.quality)
            ? 0.65f : MeetingFlowCoreMethods.QualityAdjustedConfidence(request.Answer.quality);
        return new(text, confidence);
    }

    private async Task<string?> ApplyPlanAsync(AnswerId id, Refinement request, string text, RefinementPlan plan)
    {
        if (plan is RefinementPlan.Withhold) return null;
        if (plan is not RefinementPlan.Retry retry) return text;
        var retried = await RetryAsync(id, () => request.Retry(retry.flags));
        if (!IsCurrent(id)) return null;
        var outcome = MeetingFlowCoreMethods.ResolveRefinementRetry(retry.gate, text,
            retried is null ? null : new RefinementRetry(retried, request.Assess(retried).hasProfileFactConflict), request.Turn);
        return ResolveRetry(outcome, text);
    }

    private static string? ResolveRetry(RefinementRetryOutcome outcome, string original) => outcome switch {
            RefinementRetryOutcome.Withhold => null,
            RefinementRetryOutcome.UseRetried replacement => replacement.text,
            _ => original
        };

    /// <summary>
    /// Text the user is reading is finished, never rewritten: the core repairs it
    /// locally and trims a cut-off ending to its last sentence, with no request.
    /// What the trim removed can no longer count against the answer, so the cut-off
    /// penalty and the profile-fact check are measured again on what stays.
    /// </summary>
    private static RefinementAnswer FinishShownAnswer(RefinementAnswer answer, Refinement request)
    {
        string finished = MeetingFlowCoreMethods.FinishShownAnswer(answer.text, request.Turn);
        if (string.Equals(finished, answer.text, StringComparison.Ordinal)) return answer;
        var fresh = request.Assess(finished);
        return answer with
        {
            text = finished,
            quality = answer.quality with { truncationPenalty = fresh.quality.truncationPenalty },
            needsMoreDepth = fresh.needsMoreDepth,
            hasProfileFactConflict = fresh.hasProfileFactConflict,
        };
    }

    private static string Clean(RefinementAnswer answer)
    {
        if (answer.quality.fillerPenalty <= 0 && answer.quality.placeholderPenalty <= 0) return answer.text;
        string cleaned = MeetingFlowCoreMethods.QualityAutoFix(answer.text);
        return string.IsNullOrEmpty(cleaned) ? answer.text : cleaned;
    }
}
