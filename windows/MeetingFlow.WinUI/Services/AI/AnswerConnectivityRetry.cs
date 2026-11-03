using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// One failed answer that reconnect may restart through the normal delivery path.
/// Its owner serializes access with the response manager's request lock.
/// </summary>
internal sealed class AnswerConnectivityRetry<TRequest> where TRequest : class
{
    private sealed record Failure(AnswerLifecycle.AnswerId Owner, TRequest Request, DateTimeOffset At);
    private Failure? _failure;

    internal void Record(AnswerLifecycle.AnswerId id, TRequest request, DateTimeOffset? failedAt) =>
        _failure = failedAt is { } at ? new(id, request, at) : null;

    internal void Clear() => _failure = null;

    internal TRequest? TakeIfCurrent(AnswerLifecycle lifecycle, DateTimeOffset now)
    {
        var failure = _failure;
        Clear();
        if (failure is null || !lifecycle.IsCurrent(failure.Owner)) return null;
        return ConnectivityNotices.ShouldAutoRetry(failure.At, now) ? failure.Request : null;
    }
}
