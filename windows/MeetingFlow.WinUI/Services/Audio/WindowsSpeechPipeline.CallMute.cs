using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Muted in the call app (macOS <c>STTService+CallMute.swift</c>): the microphone
/// lane closes and its audio is dropped; the speaker lane keeps running.
/// </summary>
internal sealed partial class WindowsSpeechPipeline
{
    /// <summary>How long one "muted" report holds. The monitor reports every second.</summary>
    internal static readonly TimeSpan CallMuteReportValidity = TimeSpan.FromSeconds(4);

    private readonly object _callMuteGate = new();
    private DateTime? _callMuteExpiresAt;

    /// <summary>True while the microphone is paused because the user is muted in the call.</summary>
    public bool IsMicrophonePausedForCallMute
    {
        get { lock (_callMuteGate) { return _callMuteExpiresAt is not null; } }
    }

    public event Action<bool>? CallMutePauseChanged;

    /// <summary>Report the mute state. Only a running meeting can be paused.</summary>
    public void SetMicrophoneMutedInCall(bool muted, DateTime now)
    {
        bool changed;
        lock (_callMuteGate)
        {
            var was = _callMuteExpiresAt is not null;
            _callMuteExpiresAt = muted && IsListening ? now + CallMuteReportValidity : null;
            changed = was != (_callMuteExpiresAt is not null);
        }
        if (!changed) return;
        if (muted && IsListening)
        {
            // Same path as idle suspension: the lane reopens through the VAD
            // the moment the user speaks after unmuting.
            if (_fluxLanes.TrySuspendNow(SpeakerLabel.Candidate))
            {
                _ = FluxFor(SpeakerLabel.Candidate).SuspendAsync();
            }
            AppLogger.STT.Info("Microphone lane closed — muted in the call");
        }
        else
        {
            AppLogger.STT.Info("Unmuted in the call — microphone lane reopens on speech");
        }
        CallMutePauseChanged?.Invoke(muted && IsListening);
    }

    /// <summary>Whether microphone audio is dropped now. A lapsed report fails open.</summary>
    internal bool IsMicrophoneMutedInCall(DateTime now)
    {
        bool lapsed;
        lock (_callMuteGate)
        {
            if (_callMuteExpiresAt is not { } expires) return false;
            if (expires > now) return true;
            _callMuteExpiresAt = null;
            lapsed = true;
        }
        if (lapsed)
        {
            AppLogger.STT.Info("Mute report lapsed — microphone back on");
            CallMutePauseChanged?.Invoke(false);
        }
        return false;
    }

    private void ResetCallMute()
    {
        lock (_callMuteGate) { _callMuteExpiresAt = null; }
    }
}
