using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Orders sentence-final transcription results and owns the commit gate for one
/// audio source. Final jobs may complete concurrently, but text is applied in
/// capture order and cannot be drained while speech or another final is active.
/// </summary>
internal sealed class TranscriptTurnCoordinator
{
    private readonly object _gate = new();
    private readonly SortedDictionary<long, FinalTranscriptResult> _completed = [];
    private readonly List<FinalTranscriptResult> _confirmed = [];
    private long _nextSequence;
    private long _nextSequenceToApply;
    private int _pendingFinalCount;
    private bool _isSpeechActive;
    private bool _commitDeferred;

    public long BeginFinal()
    {
        lock (_gate)
        {
            _pendingFinalCount++;
            return _nextSequence++;
        }
    }

    public FinalCompletion CompleteFinal(long sequence, FinalTranscriptResult result)
    {
        lock (_gate)
        {
            var newlyConfirmed = ReleaseFinalLocked(sequence, result);
            _confirmed.AddRange(newlyConfirmed);
            return CurrentCompletionLocked(JoinText(newlyConfirmed));
        }
    }

    /// <summary>
    /// Marks a final finished and returns the results now next in capture order,
    /// without confirming them, so the caller can judge each before
    /// <see cref="Confirm"/>. The caller must keep two calls from interleaving.
    /// </summary>
    public IReadOnlyList<FinalTranscriptResult> ReleaseFinal(long sequence, FinalTranscriptResult result)
    {
        lock (_gate)
        {
            return ReleaseFinalLocked(sequence, result);
        }
    }

    public void Confirm(FinalTranscriptResult result)
    {
        lock (_gate)
        {
            _confirmed.Add(result);
        }
    }

    public FinalCompletion CurrentCompletion(string newlyConfirmedText)
    {
        lock (_gate)
        {
            return CurrentCompletionLocked(newlyConfirmedText);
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
    public CommitAttempt RequestCommit(bool closedEarly = false, bool detectorOnlySpeech = false)
    {
        lock (_gate)
        {
            bool speechBlocks = _isSpeechActive;
            if (detectorOnlySpeech && _confirmed.Count > 0) speechBlocks = false;
            if (!closedEarly && (speechBlocks || _pendingFinalCount > 0))
            {
                _commitDeferred = true;
                return CommitAttempt.Deferred;
            }

            _commitDeferred = false;
            if (_confirmed.Count == 0)
            {
                return CommitAttempt.Empty;
            }

            var text = JoinText(_confirmed);
            var last = _confirmed[^1];
            var durationSeconds = _confirmed.Sum(result => result.DurationSeconds);
            _confirmed.Clear();
            return new CommitAttempt(
                text,
                last.Confidence,
                last.Language,
                durationSeconds,
                WasDeferred: false);
        }
    }

    public CommitAttempt CommitDeferredIfReady()
    {
        lock (_gate)
        {
            if (!_commitDeferred || !CanCommitLocked())
            {
                return _commitDeferred ? CommitAttempt.Deferred : CommitAttempt.Empty;
            }

            _commitDeferred = false;
            var text = JoinText(_confirmed);
            var last = _confirmed[^1];
            var durationSeconds = _confirmed.Sum(result => result.DurationSeconds);
            _confirmed.Clear();
            return new CommitAttempt(
                text,
                last.Confidence,
                last.Language,
                durationSeconds,
                WasDeferred: true);
        }
    }

    public void Restore(CommitAttempt attempt)
    {
        if (!attempt.HasText) return;
        lock (_gate)
        {
            _confirmed.Insert(0, new FinalTranscriptResult(
                attempt.Text,
                attempt.Confidence,
                attempt.Language,
                attempt.DurationSeconds));
        }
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
            _completed.Clear();
            _confirmed.Clear();
            _nextSequence = 0;
            _nextSequenceToApply = 0;
            _pendingFinalCount = 0;
            _isSpeechActive = false;
            _commitDeferred = false;
        }
    }

    private List<FinalTranscriptResult> ReleaseFinalLocked(long sequence, FinalTranscriptResult result)
    {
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

internal readonly record struct FinalTranscriptResult(
    string Text,
    float Confidence,
    string Language,
    double DurationSeconds = 0,
    // When this segment's audio finished. Null on the live lanes, whose turn ends
    // are not tied to local capture, and on recovered speech.
    DateTime? AudioEnd = null)
{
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
