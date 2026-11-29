using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Windows.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

public sealed partial class OverlayViewModel
{

    // ── Meeting Timer ────────────────────────────────────────

    private void StartMeetingTimer()
    {
        _meetingStartTime = DateTime.Now;
        // macOS MeetingElapsedLabel.formatted uses "%02d:%02d" — zero-padded minutes, so the
        // label does not change width as it ticks past 9:59 and shove the bar's layout.
        MeetingDuration = "00:00";
        _meetingTimer?.Stop();
        _meetingTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _meetingTimer.Tick += (_, _) =>
        {
            var elapsed = DateTime.Now - _meetingStartTime;
            MeetingDuration = elapsed.TotalHours >= 1
                ? $"{(int)elapsed.TotalHours}:{elapsed.Minutes:D2}:{elapsed.Seconds:D2}"
                : $"{elapsed.Minutes:D2}:{elapsed.Seconds:D2}";
        };
        _meetingTimer.Start();
    }

    private void StopMeetingTimer()
    {
        _meetingTimer?.Stop();
        _meetingTimer = null;
    }

    private void StartSilenceTimer()
    {
        StopSilenceTimer();
        _lastSpeechActivityUtc = DateTime.UtcNow;
        IsProlongedSilence = false;
        _silenceTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _silenceTimer.Tick += HandleSilenceTimerTick;
        _silenceTimer.Start();
    }

    private void StopSilenceTimer()
    {
        if (_silenceTimer is not null)
        {
            _silenceTimer.Tick -= HandleSilenceTimerTick;
            _silenceTimer.Stop();
            _silenceTimer = null;
        }
        IsProlongedSilence = false;
        IsLoadingFollowUps = false;
        ReplaceFollowUpSuggestions([]);
    }

    private void MarkSpeechActivity()
    {
        _lastSpeechActivityUtc = DateTime.UtcNow;
        if (IsSilenceCoachIdle)
        {
            return;
        }
        IsProlongedSilence = false;
        IsLoadingFollowUps = false;
        ReplaceFollowUpSuggestions([]);
    }

    /// <summary>
    /// Shown only while the candidate is speaking and something is off, like the
    /// macOS indicator; "pace: good" is never displayed.
    /// </summary>
    private void UpdateVoiceDeliveryIndicator()
    {
        var state = _voiceDelivery.State;
        // Not tied to the voice detector: it flipped every second or two and
        // reflowed the status row each time (macOS shownDelivery).
        bool show = AppPreferences.Shared.MetronomeEnabled && IsListening && !IsUserPaused &&
                    state != VoiceDeliveryState.Good;
        string cue = show ? state switch
        {
            VoiceDeliveryState.TooFast => "SLOW DOWN",
            VoiceDeliveryState.Monotone => "VARY TONE",
            _ => string.Empty,
        } : string.Empty;
        SteadyDeliveryCue(cue);
    }

    private void RefreshTranscriptActivity()
    {
        var now = DateTimeOffset.UtcNow;
        _candidatePresence.Update(string.Empty, IsSpeechDetected || IsCandidateTranscribing || IsCandidateCloudTranscribing, now);
        _speakerPresence.Update(string.Empty, _isSpeakerSpeechActive || IsSpeakerTranscribing || IsSpeakerCloudTranscribing, now);
        PublishTranscriptPresence();
    }

    private void PublishTranscriptPresence()
    {
        CandidatePartialTranscript = _candidatePresence.Text;
        // macOS speakerContinuationID: a speaker line that starts within the merge
        // window of their last commit, with no one in between, streams inside that
        // bubble. The merge then changes nothing on screen.
        var tailItem = SpeakerContinuationItem();
        if (_liveTailItem is { } previous && previous != tailItem) previous.LiveTail = null;
        _liveTailItem = tailItem;
        if (tailItem is not null) tailItem.LiveTail = _speakerPresence.Text;
        SpeakerPartialTranscript = tailItem is null ? _speakerPresence.Text : string.Empty;
        // A continued line changes only the item's tail, which no other property reports.
        if (tailItem is not null) OnPropertyChanged(nameof(TranscriptTicker));
        UpdatePresenceTimer();
    }

    private void UpdatePresenceTimer()
    {
        if (_candidatePresence.IsPendingHide || _speakerPresence.IsPendingHide)
        {
            if (_presenceTimer is null)
            {
                _presenceTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(50) };
                _presenceTimer.Tick += HandlePresenceTick;
            }
            _presenceTimer.Start();
        }
        else _presenceTimer?.Stop();
    }

    private TranscriptItem? SpeakerContinuationItem()
    {
        if (!_speakerPresence.IsVisible) return null;
        if (ConversationContextManager.Shared.ContinuableTurn("interviewer") is not { } target) return null;
        if (_speakerPresence.StartedAt.UtcDateTime - target.AddedAt > TimeSpan.FromSeconds(TurnContinuationPolicy.MaxOnsetAfterCommit))
            return null;
        var last = TranscriptItems.LastOrDefault();
        return last is not null && last.TurnId == target.Id ? last : null;
    }

    private void ResetTranscriptPresence()
    {
        _presenceTimer?.Stop();
        _candidatePresence.Reset();
        _speakerPresence.Reset();
        CandidatePartialTranscript = SpeakerPartialTranscript = string.Empty;
        IsCandidateTranscribing = IsSpeakerTranscribing = false;
        IsCandidateCloudTranscribing = IsSpeakerCloudTranscribing = false;
        _isSpeakerSpeechActive = false;
    }

    /// <summary>The lane that fell back streams again, so its banner is no longer true.</summary>
    private void HandleLiveTranscriptionRestored()
    {
        if (FluxReconnectPolicy.IsLaneFallbackWarning(WarningMessage)) WarningMessage = string.Empty;
    }
    public readonly record struct SilenceGateContext(
        bool IsListening,
        bool IsSpeechActive,
        bool IsAlreadyProlonged,
        double ElapsedSilenceSeconds);

    internal static bool ShouldEnterProlongedSilence(SilenceGateContext context) =>
        context.IsListening &&
        !context.IsSpeechActive &&
        !context.IsAlreadyProlonged &&
        context.ElapsedSilenceSeconds > AppConfig.ProlongedSilenceSeconds;


    private void HandleTranscription(TranscriptionEvent evt)
    {
        MarkSpeechActivity();
        var outcome = _ledger.Commit(
            new CommittedLine(evt.Text, evt.Speaker, evt.TurnId, evt.SpeakerIdentityId,
                evt.Source == TranscriptSource.MicrophoneOnly, evt.AudioStartedAt),
            id => ConversationContextManager.Shared.History.FirstOrDefault(t => t.Id == id)?.Text);
        if (outcome != LedgerOutcome.Added)
        {
            // A repeat or a continuation: no bubble, but the line still counts as heard.
            if (evt.Speaker == SpeakerLabel.Interviewer) _speakerPresence.Commit(evt.Text, evt.AudioStartedAt);
            else _candidatePresence.Commit(evt.Text, evt.AudioStartedAt);
            PublishTranscriptPresence();
            return;
        }

        if (evt.Speaker == SpeakerLabel.Candidate)
        {
            _candidatePresence.Commit(evt.Text, evt.AudioStartedAt);
            // The turn is over; the next one is paced from its own start.
            _voiceDelivery.Reset();
            UpdateVoiceDeliveryIndicator();
        }
        else if (evt.Speaker == SpeakerLabel.Interviewer)
        {
            StreamingQuestion = evt.Text;
            _speakerPresence.Commit(evt.Text, evt.AudioStartedAt);
        }
        PublishTranscriptPresence();

        StatusText = IsUserPaused
            ? "Audio paused"
            : evt.Speaker == SpeakerLabel.Interviewer ? "Generating response..." : "Listening...";
    }

    private void HandlePartialTranscription(PartialTranscriptionEvent evt)
    {
        if (!string.IsNullOrWhiteSpace(evt.Text)) MarkSpeechActivity();
        if (evt.Speaker == SpeakerLabel.Interviewer)
            _speakerPresence.Update(evt.Text, _isSpeakerSpeechActive || IsSpeakerTranscribing || IsSpeakerCloudTranscribing, DateTimeOffset.UtcNow);
        else if (evt.Speaker == SpeakerLabel.Candidate)
        {
            _candidatePresence.Update(evt.Text, IsSpeechDetected || IsCandidateTranscribing || IsCandidateCloudTranscribing, DateTimeOffset.UtcNow);
            RecordCandidateDraft(evt);
        }
        PublishTranscriptPresence();
    }

    private void RecordCandidateDraft(PartialTranscriptionEvent evt)
    {
        if (!string.IsNullOrWhiteSpace(evt.Text) && CanRecordVoiceDraft)
        {
            _voiceDelivery.RecordDraft(evt.Text, DateTime.UtcNow);
            UpdateVoiceDeliveryIndicator();
        }
    }

    private void HandleTranscriptionState(TranscriptionStateEvent evt)
    {
        if (evt.Speaker == SpeakerLabel.Interviewer)
        {
            IsSpeakerTranscribing = evt.IsTranscribing;
            IsSpeakerCloudTranscribing = evt.IsCloudProcessing;
        }
        else
        {
            IsCandidateTranscribing = evt.IsTranscribing;
            IsCandidateCloudTranscribing = evt.IsCloudProcessing;
        }
        OnPropertyChanged(nameof(ShowSpeakerLiveBubble));
        OnPropertyChanged(nameof(ShowCandidateLiveBubble));
        RefreshTranscriptActivity();
    }

    /// <summary>A cue must hold for a second to appear and a second and a half to go.</summary>
    private void SteadyDeliveryCue(string cue)
    {
        string shown = ShowMetronomeDot ? MetronomeLabel : string.Empty;
        if (cue == shown) { _deliveryCueTimer?.Stop(); _pendingDeliveryCue = cue; return; }
        if (cue == _pendingDeliveryCue && _deliveryCueTimer?.IsEnabled == true) return;
        _pendingDeliveryCue = cue;
        _deliveryCueTimer ??= new DispatcherTimer();
        _deliveryCueTimer.Stop();
        _deliveryCueTimer.Interval = TimeSpan.FromSeconds(cue.Length == 0 ? 1.5 : 1.0);
        _deliveryCueTimer.Tick -= ApplyDeliveryCue;
        _deliveryCueTimer.Tick += ApplyDeliveryCue;
        _deliveryCueTimer.Start();
    }

    private void ApplyDeliveryCue(object? sender, object e)
    {
        _deliveryCueTimer?.Stop();
        if (_pendingDeliveryCue.Length > 0) MetronomeLabel = _pendingDeliveryCue;
        ShowMetronomeDot = _pendingDeliveryCue.Length > 0;
    }
}
