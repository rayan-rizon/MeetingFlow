using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsSpeechPipeline
{
    private async Task ConnectFluxLanesAsync()
    {
        var lanes = _systemAudioEnabled
            ? new[] { SpeakerLabel.Candidate, SpeakerLabel.Interviewer }
            : new[] { SpeakerLabel.Candidate };

        lock (_fluxGate)
        {
            _requiredFluxLanes.Clear();
            _requiredFluxLanes.UnionWith(lanes);
            _connectedFluxLanes.Clear();
            _isFluxConnected = false;
            _isFluxShutdownInProgress = false;
        }

        _candidateFlux.EventReceived -= HandleCandidateFluxEvent;
        _candidateFlux.EventReceived += HandleCandidateFluxEvent;
        _speakerFlux.EventReceived -= HandleSpeakerFluxEvent;
        if (_systemAudioEnabled)
        {
            _speakerFlux.EventReceived += HandleSpeakerFluxEvent;
        }

        try
        {
            string accessToken = await SupabaseService.Shared.GetAccessTokenAsync()
                .ConfigureAwait(false);
            string language = WhisperService.GetCurrentLanguageCode();
            var tasks = new List<Task>
            {
                _candidateFlux.ConnectAsync(accessToken, language)
            };
            if (_systemAudioEnabled)
            {
                tasks.Add(_speakerFlux.ConnectAsync(accessToken, language));
            }
            await Task.WhenAll(tasks).ConfigureAwait(false);
            AppLogger.STT.Info($"Flux lanes connecting ({string.Join(", ", lanes)})");
        }
        catch (Exception ex)
        {
            await DisconnectFluxLanesAsync(refreshUsage: false).ConfigureAwait(false);
            PublishFluxFallbackWarning($"Live streaming transcription is unavailable; using batch Nova-3. {ex.Message}");
        }
    }

    private void HandleCandidateFluxEvent(DeepgramFluxEvent fluxEvent) =>
        HandleFluxEvent(SpeakerLabel.Candidate, fluxEvent);

    private void HandleSpeakerFluxEvent(DeepgramFluxEvent fluxEvent) =>
        HandleFluxEvent(SpeakerLabel.Interviewer, fluxEvent);

    private void HandleFluxEvent(SpeakerLabel source, DeepgramFluxEvent fluxEvent)
    {
        switch (fluxEvent.Type)
        {
            case DeepgramFluxEventType.Connected:
                ActivateFluxLane(source);
                break;

            case DeepgramFluxEventType.Disconnected:
                HandleFluxDisconnected(source);
                break;

            case DeepgramFluxEventType.TurnStarted:
                BeginFluxTurn(source);
                break;

            case DeepgramFluxEventType.Draft:
            case DeepgramFluxEventType.EagerEnd:
                PublishFluxDraft(source, fluxEvent.Text);
                break;

            case DeepgramFluxEventType.TurnResumed:
                TurnFor(source).SetSpeechActive(true);
                break;

            case DeepgramFluxEventType.TurnEnded:
                CommitFluxTurn(source, fluxEvent.Text, fluxEvent.Confidence);
                break;
        }
    }

    private void HandleFluxDisconnected(SpeakerLabel source)
    {
        lock (_fluxGate)
        {
            if (_isFluxShutdownInProgress || !_requiredFluxLanes.Contains(source)) return;
            _connectedFluxLanes.Remove(source);
            _isFluxConnected = false;
        }
        PublishFluxFallbackWarning(
            "Live streaming transcription dropped; using batch Nova-3 for this meeting.");
        _ = DisconnectFluxLanesAsync(refreshUsage: true);
    }

    private void ActivateFluxLane(SpeakerLabel source)
    {
        bool activated = false;
        lock (_fluxGate)
        {
            if (_isFluxShutdownInProgress || !_requiredFluxLanes.Contains(source))
            {
                return;
            }
            _connectedFluxLanes.Add(source);
            if (!_isFluxConnected && _connectedFluxLanes.IsSupersetOf(_requiredFluxLanes))
            {
                _isFluxConnected = true;
                activated = true;
            }
        }
        if (!activated)
        {
            return;
        }

        // Audio captured during the relay handshake belongs to the batch lane.
        // Retire that incomplete work before switching ownership so it cannot be
        // finalized as a duplicate when the meeting later stops.
        Interlocked.Increment(ref _sessionGeneration);
        lock (_bufferLock)
        {
            _micBuffer.Clear();
            _systemBuffer.Clear();
            _candidatePartialState.Reset();
            _speakerPartialState.Reset();
        }
        _candidateTurn.Reset();
        _speakerTurn.Reset();
        EventBus.Shared.PublishPartialTranscription(
            new PartialTranscriptionEvent(string.Empty, SpeakerLabel.Candidate, true));
        if (_systemAudioEnabled)
        {
            EventBus.Shared.PublishPartialTranscription(
                new PartialTranscriptionEvent(string.Empty, SpeakerLabel.Interviewer, true));
        }
        ScheduleFluxLeaseRenewal();
        _ = SubscriptionService.Shared.RefreshAsync();
        AppLogger.STT.Info("Flux sockets live; model-owned turn detection active");
    }

    private void BeginFluxTurn(SpeakerLabel source)
    {
        var turn = TurnFor(source);
        turn.SetSpeechActive(true);
        if (source == SpeakerLabel.Candidate)
        {
            _candidateTurnPeakRms = 0;
            _candidateTurnStartedAt ??= DateTime.UtcNow;
            _candidateStartedDuringSystemAudio = _systemAudioEnabled &&
                DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        }
        else
        {
            _speakerTurnPeakRms = 0;
            _speakerTurnStartedAt ??= DateTime.UtcNow;
            _isSpeakerSpeechActive = true;
            _lastSystemSpeechAt = DateTime.UtcNow;
        }
    }

    private void PublishFluxDraft(SpeakerLabel source, string text)
    {
        string normalized = text.Trim();
        // Flux/Nova emits revised full hypotheses. Consensus would hide every
        // changing frame; macOS renders this provider's words immediately.
        string stableDraft = normalized;
        if (stableDraft.Length == 0 || !AcceptPartial(new(stableDraft, source)))
        {
            return;
        }
        EventBus.Shared.PublishPartialTranscription(
            new PartialTranscriptionEvent(stableDraft, source, true));
    }

    private void CommitFluxTurn(SpeakerLabel source, string text, float confidence)
    {
        string language = WhisperService.GetCurrentLanguageCode();
        string normalized = ProcessFinalText(new(text));
        if (normalized.Length == 0)
        {
            return;
        }

        var turn = TurnFor(source);
        turn.SetSpeechActive(false);
        if (source == SpeakerLabel.Interviewer)
        {
            _isSpeakerSpeechActive = false;
        }
        long sequence = turn.BeginFinal();
        turn.CompleteFinal(sequence, new FinalTranscriptResult(
            normalized,
            confidence,
            language,
            DurationSeconds: 0));

        // Flux already decided that the turn ended, so the batch continuation
        // timer is unnecessary. Attribution may still apply its bounded cross-
        // lane hold before publishing a microphone turn.
        CommitPendingTurn(source);
        EventBus.Shared.PublishPartialTranscription(
            new PartialTranscriptionEvent(string.Empty, source, true));
    }

    private void ScheduleFluxLeaseRenewal()
    {
        _fluxRenewalCts?.Cancel();
        _fluxRenewalCts?.Dispose();
        var cts = new CancellationTokenSource();
        _fluxRenewalCts = cts;
        _ = Task.Run(async () =>
        {
            try
            {
                // Free-tier Edge Function workers have a 150s wall-clock cap;
                // renew before the relay's own 110s handoff boundary.
                await Task.Delay(TimeSpan.FromSeconds(90), cts.Token).ConfigureAwait(false);
                if (!IsListening || !UsesFlux)
                {
                    return;
                }
                await DisconnectFluxLanesAsync(refreshUsage: true, cancelRenewal: false)
                    .ConfigureAwait(false);
                if (IsListening && UsesFlux)
                {
                    await ConnectFluxLanesAsync().ConfigureAwait(false);
                }
            }
            catch (OperationCanceledException)
            {
            }
        }, cts.Token);
    }

    private async Task DisconnectFluxLanesAsync(
        bool refreshUsage,
        bool cancelRenewal = true)
    {
        lock (_fluxGate)
        {
            _isFluxShutdownInProgress = true;
            _isFluxConnected = false;
            _connectedFluxLanes.Clear();
            _requiredFluxLanes.Clear();
        }
        if (cancelRenewal)
        {
            _fluxRenewalCts?.Cancel();
            _fluxRenewalCts?.Dispose();
            _fluxRenewalCts = null;
        }

        _candidateFlux.EventReceived -= HandleCandidateFluxEvent;
        _speakerFlux.EventReceived -= HandleSpeakerFluxEvent;
        await Task.WhenAll(
            _candidateFlux.DisconnectAsync(),
            _speakerFlux.DisconnectAsync()).ConfigureAwait(false);

        lock (_fluxGate)
        {
            _isFluxShutdownInProgress = false;
        }
        if (refreshUsage)
        {
            try
            {
                await Task.Delay(750).ConfigureAwait(false);
                await SubscriptionService.Shared.RefreshAsync().ConfigureAwait(false);
            }
            catch (Exception ex)
            {
                AppLogger.STT.Debug($"Flux usage refresh skipped: {ex.Message}");
            }
        }
    }

    private static void PublishFluxFallbackWarning(string message)
    {
        AppLogger.STT.Warning(message);
        EventBus.Shared.PublishWarning(new WarningEvent("STT", message));
    }

}
