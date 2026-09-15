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
            _pendingFinalCount = Math.Max(0, _pendingFinalCount - 1);
            _completed[sequence] = result;

            var newlyConfirmed = new List<FinalTranscriptResult>();
            while (_completed.Remove(_nextSequenceToApply, out var ordered))
            {
                _nextSequenceToApply++;
                if (string.IsNullOrWhiteSpace(ordered.Text))
                {
                    continue;
                }

                _confirmed.Add(ordered);
                newlyConfirmed.Add(ordered);
            }

            return new FinalCompletion(
                NewlyConfirmedText: JoinText(newlyConfirmed),
                PendingFinalCount: _pendingFinalCount,
                ShouldCommitDeferred: CanCommitLocked() && _commitDeferred);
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

    public void SetSpeechActive(bool value)
    {
        lock (_gate)
        {
            _isSpeechActive = value;
        }
    }

    public CommitAttempt RequestCommit()
    {
        lock (_gate)
        {
            if (_isSpeechActive || _pendingFinalCount > 0)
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
    double DurationSeconds = 0);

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
