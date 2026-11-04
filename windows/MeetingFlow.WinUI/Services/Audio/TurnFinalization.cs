using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// One lane's final jobs and visible segment heads. Matches the macOS queue:
/// capture-order execution, one job per ticket, and reset retires old work before
/// new work starts. Transport/attribution remain in the native adapter.
/// </summary>
internal sealed class TurnFinalization
{
    /// Both lanes share the same state lock, as on macOS's main actor. Provider
    /// awaits run outside it; cross-lane attribution cannot invert two locks.
    internal sealed class Lanes
    {
        internal object Gate { get; } = new();
        internal TurnFinalization Candidate { get; }
        internal TurnFinalization Speaker { get; }
        internal Lanes() { Candidate = new(this); Speaker = new(this); }
    }

    public TurnFinalization() { }
    private TurnFinalization(Lanes lanes) { _gate = lanes.Gate; }

    internal readonly record struct Ticket(FinalSequence Id, Guid Epoch);
    private readonly object _gate = new();
    private readonly Dictionary<long, Task> _jobs = [];
    private readonly SortedDictionary<long, string> _heads = [];
    private Guid _epoch = Guid.NewGuid();
    private Task _tail = Task.CompletedTask;
    private readonly record struct Work(Ticket Ticket, Func<Ticket, Task> Operation, Action Completed);

    public int PendingCount { get { lock (_gate) return _jobs.Count; } }
    public Task[] Tasks { get { lock (_gate) return _jobs.Values.ToArray(); } }
    public string[] PendingHeads { get { lock (_gate) return _heads.Values.ToArray(); } }

    public Task Submit(FinalSequence id, string? head, Func<Ticket, Task> operation, Action completed)
    {
        lock (_gate)
        {
            if (_jobs.TryGetValue(id, out var existing)) return existing;
            var ticket = new Ticket(id, _epoch);
            var previous = _tail;
            // Register before execution can finish synchronously.
            var start = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            if (!string.IsNullOrWhiteSpace(head)) _heads[id] = head.Trim();
            var task = RunAsync(start.Task, previous, new Work(ticket, operation, completed));
            _jobs[id] = task;
            _tail = task;
            start.SetResult();
            return task;
        }
    }

    public bool IsCurrent(Ticket ticket)
    {
        lock (_gate) return ticket.Epoch == _epoch && _jobs.ContainsKey(ticket.Id);
    }

    /// <summary>Reset cannot interleave the final validity check and application.</summary>
    public void ApplyIfCurrent(Ticket ticket, Action apply)
    {
        lock (_gate) { if (IsCurrent(ticket)) apply(); }
    }

    public void RetireHead(FinalSequence id) { lock (_gate) _heads.Remove(id); }
    public void ClearHeads() { lock (_gate) _heads.Clear(); }

    private void ResetJobs()
    {
        lock (_gate)
        {
            _epoch = Guid.NewGuid();
            _jobs.Clear();
            _heads.Clear();
            _tail = Task.CompletedTask;
        }
    }

    private async Task RunAsync(Task start, Task previous, Work work)
    {
        await start.ConfigureAwait(false);
        try
        {
            // A failed adapter must not strand the jobs behind it.
            try { await previous.ConfigureAwait(false); } catch { /* Its owner reports the failure. */ }
            if (IsCurrent(work.Ticket)) await work.Operation(work.Ticket).ConfigureAwait(false);
        }
        finally
        {
            lock (_gate)
            {
                if (IsCurrent(work.Ticket))
                {
                    _jobs.Remove(work.Ticket.Id);
                    _heads.Remove(work.Ticket.Id);
                    if (_jobs.Count == 0) _tail = Task.CompletedTask;
                    work.Completed();
                }
            }
        }
    }
    private readonly SortedDictionary<long, FinalTranscriptResult> _completed = [];
    private readonly List<FinalTranscriptResult> _confirmed = [];
    private long _nextSequence;
    private long _nextSequenceToApply;
    private int _pendingFinalCount;
    private bool _isSpeechActive;
    private bool _commitDeferred;
    public DateTime? AttributionWaitStartedAt { get; private set; }
    public bool AttributionPending { get; private set; }

    public long BeginFinal()
    {
        lock (_gate)
        {
            _pendingFinalCount++;
            return _nextSequence++;
        }
    }

    public FinalCompletion CompleteFinal(FinalSequence sequence, FinalTranscriptResult result)
    {
        lock (_gate)
        {
            var newlyConfirmed = ReleaseFinalLocked(sequence, result);
            _confirmed.AddRange(newlyConfirmed);
            return CurrentCompletionLocked(JoinText(newlyConfirmed));
        }
    }

    /// <summary>Release, judge and confirm in one state transaction. The adapter
    /// may reclaim an echo or close a turn while judging it; another final or
    /// commit cannot interleave those transitions.</summary>
    public FinalCompletion ApplyFinal(FinalSequence sequence, FinalTranscriptResult result,
        Func<FinalTranscriptResult, string?> apply)
    {
        lock (_gate)
        {
            var applied = new List<string>();
            foreach (var final in ReleaseFinalLocked(sequence, result))
            {
                if (apply(final) is { } text) applied.Add(text);
            }
            return CurrentCompletionLocked(string.Join(' ', applied));
        }
    }

    public void Confirm(FinalTranscriptResult result)
    {
        if (string.IsNullOrWhiteSpace(result.Text)) return;
        lock (_gate)
        {
            _confirmed.Add(result);
        }
    }

    /// <summary>
    /// Takes back the tail of the confirmed text. False when it is no longer there:
    /// the turn it belonged to has already been committed.
    /// </summary>
    public bool RemoveTrailing(string text)
    {
        string normalized = text.Trim();
        lock (_gate)
        {
            string confirmed = JoinText(_confirmed);
            if (normalized.Length == 0 || _confirmed.Count == 0) return false;
            if (confirmed == normalized)
            {
                _confirmed.Clear();
                return true;
            }
            if (!confirmed.EndsWith(" " + normalized, StringComparison.Ordinal)) return false;

            var last = _confirmed[^1];
            double durationSeconds = _confirmed.Sum(result => result.DurationSeconds);
            string remaining = confirmed[..^(normalized.Length + 1)];
            _confirmed.Clear();
            _confirmed.Add(last with { Text = remaining, DurationSeconds = durationSeconds });
            return true;
        }
    }

    /// <summary>
    /// True while this lane still owns unfinished work.
    ///
    /// Idle-lane suspension reads this before closing a socket: a turn that has
    /// started but not committed means the speaker is still going, and dropping
    /// the connection there would lose the tail of what they said. Finals still
    /// in flight count as open for the same reason. Mirrors macOS
    /// <c>TurnAssembly.isTurnOpen</c>.
    /// </summary>
    public bool IsTurnOpen
    {
        get
        {
            lock (_gate)
            {
                return _isSpeechActive || _pendingFinalCount > 0 || _confirmed.Count > 0;
            }
        }
    }

    public bool IsSpeechActive
    {
        get
        {
            lock (_gate)
            {
                return _isSpeechActive;
            }
        }
    }

    public void SetSpeechActive(bool value)
    {
        lock (_gate)
        {
            _isSpeechActive = value;
        }
    }

    /// <param name="closedEarly">The turn ended at an echo or a pause in audio that
    /// has already run: finals are applied in order, so what is still running or
    /// being said comes after it and belongs to the next turn.</param>
    public CommitAttempt RequestCommit(CommitReadiness readiness = default,
        Func<CommitAttempt, TimeSpan, bool>? holdForAttribution = null, DateTime? now = null)
    {
        lock (_gate)
        {
            if (!readiness.ClosedEarly && WaitingForSpeechOrFinals(readiness.DetectorOnlySpeech))
            {
                _commitDeferred = true;
                return CommitAttempt.Deferred;
            }

            if (_confirmed.Count == 0)
            {
                EndAttributionWait();
                _commitDeferred = false;
                return CommitAttempt.Empty;
            }

            var text = JoinText(_confirmed);
            var last = _confirmed[^1];
            var durationSeconds = _confirmed.Sum(result => result.DurationSeconds);
            var attempt = new CommitAttempt(
                text,
                last.Confidence,
                last.Language,
                durationSeconds,
                WasDeferred: false);
            if (HoldForAttribution(attempt, holdForAttribution, now ?? DateTime.UtcNow)) return CommitAttempt.Deferred;
            _confirmed.Clear();
            _commitDeferred = false;
            EndAttributionWait();
            return attempt;
        }
    }

    private bool WaitingForSpeechOrFinals(bool detectorOnlySpeech)
    {
        if (_pendingFinalCount > 0) return true;
        if (detectorOnlySpeech && _confirmed.Count > 0) return false;
        return _isSpeechActive;
    }

    private bool HoldForAttribution(CommitAttempt attempt, Func<CommitAttempt, TimeSpan, bool>? hold, DateTime now)
    {
        if (hold is null) return false;
        AttributionWaitStartedAt ??= now;
        AttributionPending = hold(attempt, now - AttributionWaitStartedAt.Value);
        return AttributionPending;
    }

    public void EndAttributionWait()
    {
        lock (_gate) { AttributionWaitStartedAt = null; AttributionPending = false; }
    }

    public bool DeferredCommitReady
    {
        get { lock (_gate) return _commitDeferred && CanCommitLocked(); }
    }

    public string ConfirmedText
    {
        get
        {
            lock (_gate)
            {
                return JoinText(_confirmed);
            }
        }
    }

    public int PendingFinalCount
    {
        get
        {
            lock (_gate)
            {
                return _pendingFinalCount;
            }
        }
    }

    public void Reset()
    {
        lock (_gate)
        {
            ResetJobs();
            AttributionWaitStartedAt = null;
            AttributionPending = false;
            _completed.Clear();
            _confirmed.Clear();
            // Never reuse the old ticket space; late/duplicate completions are
            // invalid even if an adapter reaches us without its epoch guard.
            _nextSequenceToApply = _nextSequence;
            _pendingFinalCount = 0;
            _isSpeechActive = false;
            _commitDeferred = false;
        }
    }

    private List<FinalTranscriptResult> ReleaseFinalLocked(FinalSequence sequence, FinalTranscriptResult result)
    {
        if (sequence < _nextSequenceToApply) return [];
        if (sequence >= _nextSequence) return [];
        if (_completed.ContainsKey(sequence)) return [];
        _pendingFinalCount = Math.Max(0, _pendingFinalCount - 1);
        _completed[sequence] = result;

        var ready = new List<FinalTranscriptResult>();
        while (_completed.Remove(_nextSequenceToApply, out var ordered))
        {
            _nextSequenceToApply++;
            if (!string.IsNullOrWhiteSpace(ordered.Text))
            {
                ready.Add(ordered);
            }
        }
        return ready;
    }

    private FinalCompletion CurrentCompletionLocked(string newlyConfirmedText) => new(
        NewlyConfirmedText: newlyConfirmedText,
        PendingFinalCount: _pendingFinalCount,
        ShouldCommitDeferred: CanCommitLocked() && _commitDeferred);

    private bool CanCommitLocked() =>
        !_isSpeechActive && _pendingFinalCount == 0 && _confirmed.Count > 0;

    private static string JoinText(IEnumerable<FinalTranscriptResult> results) =>
        string.Join(' ', results
            .Select(result => result.Text.Trim())
            .Where(text => !string.IsNullOrWhiteSpace(text)));
}
/// <summary>A capture-order identity, distinct from partial-generation counters.</summary>
internal readonly record struct FinalSequence(long Value)
{
    public static implicit operator FinalSequence(long value) => new(value);
    public static implicit operator long(FinalSequence sequence) => sequence.Value;
}

internal readonly record struct CommitReadiness
{
    public bool ClosedEarly { get; init; }
    public bool DetectorOnlySpeech { get; init; }
}

internal readonly record struct FinalTranscriptResult(
    string Text,
    float Confidence,
    string Language,
    double DurationSeconds = 0)
{
    // When this segment's audio finished. Null on the live lanes, whose turn ends
    // are not tied to local capture, and on recovered speech.
    public DateTime? AudioEnd { get; init; }
    public DateTime? AudioStart => AudioEnd?.AddSeconds(-DurationSeconds);
}

internal readonly record struct FinalCompletion(
    string NewlyConfirmedText,
    int PendingFinalCount,
    bool ShouldCommitDeferred);

internal readonly record struct CommitAttempt(
    string Text,
    float Confidence,
    string Language,
    double DurationSeconds,
    bool WasDeferred)
{
    public static CommitAttempt Deferred { get; } = new(string.Empty, 0, "en", 0, true);
    public static CommitAttempt Empty { get; } = new(string.Empty, 0, "en", 0, false);
    public bool HasText => !string.IsNullOrWhiteSpace(Text);
}
