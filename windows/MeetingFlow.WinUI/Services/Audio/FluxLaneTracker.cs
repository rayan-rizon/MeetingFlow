using System;
using System.Collections.Generic;
using System.Linq;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Per-lane state for the live (Flux / Soniox) transports: which lanes the meeting
/// wants streamed, which of them are connected, which are closed for idleness, and
/// which gave up and fell back to the batch engine.
///
/// Every question is asked about one lane. A lane that is down never changes where
/// another lane's audio goes, which is what lets Smart Saver stream only the
/// system-audio lane while the microphone stays on local Whisper.
///
/// A suspended lane is still live: its audio keeps flowing into the engine's pre-roll
/// ring, so suspension must never be mistaken for the batch fallback.
/// </summary>
internal sealed class FluxLaneTracker
{
    private readonly object _gate = new();
    private readonly Func<DateTime> _clock;
    private readonly HashSet<SpeakerLabel> _required = [];
    private readonly HashSet<SpeakerLabel> _connected = [];
    private readonly HashSet<SpeakerLabel> _suspended = [];
    private readonly HashSet<SpeakerLabel> _resuming = [];
    private readonly HashSet<SpeakerLabel> _fellBack = [];
    private readonly Dictionary<SpeakerLabel, DateTime> _lastSpeechAt = [];
    private readonly Dictionary<SpeakerLabel, DateTime> _suspendedAt = [];
    private readonly Dictionary<SpeakerLabel, DateTime> _liveSince = [];
    private double _suspendedSeconds;
    private bool _shutdownInProgress;

    internal FluxLaneTracker(Func<DateTime>? clock = null) => _clock = clock ?? (() => DateTime.UtcNow);

    /// <summary>Total seconds lanes spent suspended this session.</summary>
    internal double SuspendedSeconds
    {
        get { lock (_gate) { return _suspendedSeconds; } }
    }

    /// <summary>True once the lane gave up on streaming and its audio is batch-transcribed.</summary>
    internal bool HasFallenBack(SpeakerLabel lane)
    {
        lock (_gate) { return _fellBack.Contains(lane); }
    }

    /// <summary>True while this lane's audio belongs to the live engine.</summary>
    internal bool IsLive(SpeakerLabel lane)
    {
        lock (_gate) { return !_shutdownInProgress && _connected.Contains(lane); }
    }

    /// <summary>True while any lane is on batch waiting to reconnect.</summary>
    internal bool AnyFallenBack
    {
        get { lock (_gate) { return _fellBack.Count > 0; } }
    }

    internal bool AnyLive
    {
        get { lock (_gate) { return !_shutdownInProgress && _connected.Count > 0; } }
    }

    internal bool IsSuspended(SpeakerLabel lane)
    {
        lock (_gate) { return _suspended.Contains(lane); }
    }

    /// <summary>
    /// Start a fresh set of sockets (a meeting start or the 90s lease renewal): no
    /// lane is connected or suspended yet and every idle clock restarts. Lanes that
    /// already fell back stay on batch until they <see cref="Rejoin"/>.
    /// </summary>
    internal void Begin(IEnumerable<SpeakerLabel> lanes)
    {
        lock (_gate)
        {
            _required.Clear();
            _connected.Clear();
            _suspended.Clear();
            _resuming.Clear();
            _suspendedAt.Clear();
            _lastSpeechAt.Clear();
            _liveSince.Clear();
            _shutdownInProgress = false;
            var now = _clock();
            foreach (var lane in lanes.Where(lane => !_fellBack.Contains(lane)))
            {
                _required.Add(lane);
                _lastSpeechAt[lane] = now;
            }
        }
    }

    /// <summary>A new meeting: forget which lanes fell back during the previous one.</summary>
    internal void ResetSession()
    {
        lock (_gate)
        {
            _fellBack.Clear();
            _suspendedSeconds = 0;
        }
    }

    /// <summary>Clear the suspension accounting between meetings.</summary>
    internal void ResetAccounting()
    {
        lock (_gate)
        {
            _suspendedSeconds = 0;
            _suspendedAt.Clear();
            _lastSpeechAt.Clear();
            _liveSince.Clear();
        }
    }

    /// <summary>
    /// The lane's socket is up. Returns true only the first time, so the caller hands
    /// the lane's audio over to the live engine exactly once.
    /// </summary>
    internal bool MarkConnected(SpeakerLabel lane)
    {
        lock (_gate)
        {
            if (_shutdownInProgress || !_required.Contains(lane)) return false;
            return _connected.Add(lane);
        }
    }

    /// <summary>
    /// The lane failed or could not resume: route its audio to the batch engine until
    /// a reconnect <see cref="Rejoin"/>s it. Returns false when there is nothing to do — the lane
    /// was never streaming, was already dropped, or the sockets are being torn down.
    /// </summary>
    internal bool Drop(SpeakerLabel lane)
    {
        lock (_gate)
        {
            if (_shutdownInProgress || !_required.Remove(lane)) return false;
            _connected.Remove(lane);
            _suspended.Remove(lane);
            _resuming.Remove(lane);
            _suspendedAt.Remove(lane);
            _lastSpeechAt.Remove(lane);
            _liveSince.Remove(lane);
            _fellBack.Add(lane);
            return true;
        }
    }

    /// <summary>
    /// Try a lane that fell back to batch again: it is wanted, not yet connected, so
    /// its audio stays on batch until <see cref="MarkConnected"/>. Returns false when
    /// the lane had not fallen back or the sockets are being torn down.
    /// </summary>
    internal bool Rejoin(SpeakerLabel lane)
    {
        lock (_gate)
        {
            if (_shutdownInProgress || !_fellBack.Remove(lane)) return false;
            _required.Add(lane);
            _lastSpeechAt[lane] = _clock();
            return true;
        }
    }

    internal bool IsRequired(SpeakerLabel lane)
    {
        lock (_gate) { return !_shutdownInProgress && _required.Contains(lane); }
    }

    /// <summary>Stop tracking every lane before the sockets are closed.</summary>
    internal void BeginShutdown()
    {
        lock (_gate)
        {
            _shutdownInProgress = true;
            _required.Clear();
            _connected.Clear();
            _suspended.Clear();
            _resuming.Clear();
            _suspendedAt.Clear();
        }
    }

    internal void EndShutdown()
    {
        lock (_gate) { _shutdownInProgress = false; }
    }

    /// <summary>
    /// Record that the lane's local VAD just heard speech. Returns true when the lane
    /// was suspended and the caller must reopen its socket; at most one resume is
    /// ever in flight per lane.
    /// </summary>
    internal bool NoteSpeech(SpeakerLabel lane)
    {
        lock (_gate)
        {
            if (!_required.Contains(lane)) return false;
            var now = _clock();
            _lastSpeechAt[lane] = now;
            if (!_suspended.Contains(lane) || _resuming.Contains(lane) || _shutdownInProgress)
            {
                return false;
            }
            _resuming.Add(lane);
            if (_suspendedAt.Remove(lane, out var startedAt))
            {
                _suspendedSeconds += (now - startedAt).TotalSeconds;
            }
            return true;
        }
    }

    /// <summary>Local Smart Saver speech updates context, without opening a mic socket.</summary>
    internal void NoteLocalMicrophoneSpeech()
    {
        lock (_gate)
        {
            if (_shutdownInProgress || !_required.Contains(SpeakerLabel.Interviewer)) return;
            if (_required.Contains(SpeakerLabel.Candidate)) return;
            _lastSpeechAt[SpeakerLabel.Candidate] = _clock();
        }
    }

    /// <summary>
    /// The lane's reopen attempt has finished, successfully or not. A lane that
    /// reopened counts as idle only from now: a resume the relay took 15s+ to admit
    /// has only just flushed the sentence that woke it, and the provider has not
    /// answered yet. Counting from the last speech closed it again at once and that
    /// sentence was never transcribed. Mirrors macOS STTService.fluxLaneIsIdle.
    /// </summary>
    internal void EndResume(SpeakerLabel lane, bool resumed = false)
    {
        lock (_gate)
        {
            _suspended.Remove(lane);
            _resuming.Remove(lane);
            if (resumed) _liveSince[lane] = _clock();
        }
    }

    /// <summary>Connected lanes that have been quiet for at least <paramref name="threshold"/>.</summary>
    internal IReadOnlyList<SpeakerLabel> IdleCandidates(TimeSpan threshold, bool preserveSpeakerContext = false)
    {
        lock (_gate)
        {
            if (_shutdownInProgress) return [];
            var now = _clock();
            return _connected
                .Where(lane => IsIdle(lane, now, threshold, preserveSpeakerContext))
                .ToList();
        }
    }

    /// <summary>
    /// Close the lane for idleness. Re-checks under the lock because speech may have
    /// arrived, or the lanes been torn down, since <see cref="IdleCandidates"/> ran.
    /// </summary>
    internal bool TrySuspend(SpeakerLabel lane, TimeSpan threshold, bool preserveSpeakerContext = false)
    {
        lock (_gate)
        {
            if (_shutdownInProgress || !_connected.Contains(lane)) return false;
            var now = _clock();
            if (!IsIdle(lane, now, threshold, preserveSpeakerContext)) return false;
            _suspended.Add(lane);
            _suspendedAt[lane] = now;
            return true;
        }
    }

    /// <summary>
    /// Close the lane now, idle or not: the user muted themselves in the call
    /// (macOS <c>suspendMicrophoneLaneForCallMute</c>). Reopens like an idle lane,
    /// on the next speech after unmuting.
    /// </summary>
    internal bool TrySuspendNow(SpeakerLabel lane)
    {
        lock (_gate)
        {
            if (_shutdownInProgress || !_connected.Contains(lane)) return false;
            if (_suspended.Contains(lane) || _resuming.Contains(lane)) return false;
            _suspended.Add(lane);
            _suspendedAt[lane] = _clock();
            return true;
        }
    }

    private bool IsIdle(SpeakerLabel lane, DateTime now, TimeSpan threshold, bool preserveSpeakerContext)
    {
        if (_suspended.Contains(lane) || _resuming.Contains(lane)) return false;
        var lastSpeech = LastContextSpeech(lane, now, preserveSpeakerContext);
        var idleSince = _liveSince.TryGetValue(lane, out var live) && live > lastSpeech ? live : lastSpeech;
        return now - idleSince >= threshold;
    }

    private DateTime LastContextSpeech(SpeakerLabel lane, DateTime now, bool preserveSpeakerContext)
    {
        var lastSpeech = _lastSpeechAt.GetValueOrDefault(lane, now);
        if (!preserveSpeakerContext || lane != SpeakerLabel.Interviewer) return lastSpeech;
        var candidateSpeech = _lastSpeechAt.GetValueOrDefault(SpeakerLabel.Candidate, lastSpeech);
        return candidateSpeech > lastSpeech ? candidateSpeech : lastSpeech;
    }
}
