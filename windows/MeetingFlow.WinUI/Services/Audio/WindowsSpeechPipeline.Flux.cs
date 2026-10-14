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
        var lanes = new[] { SpeakerLabel.Candidate, SpeakerLabel.Interviewer }
            .Where(lane => UsesFluxFor(lane) && (lane == SpeakerLabel.Candidate || _systemAudioEnabled)).ToArray();
        if (lanes.Length == 0) return;

        lock (_fluxGate)
        {
            _requiredFluxLanes.Clear();
            _requiredFluxLanes.UnionWith(lanes);
            _connectedFluxLanes.Clear();
            _isFluxConnected = false;
            _isFluxShutdownInProgress = false;
            // A reconnect (including the 90s lease renewal) opens fresh sockets,
            // so no lane is suspended and every lane's idle clock restarts.
            _suspendedFluxLanes.Clear();
            _resumingFluxLanes.Clear();
            _fluxSuspendStartedAt.Clear();
            _fluxLaneLastSpeechAt.Clear();
            foreach (var lane in lanes)
            {
                _fluxLaneLastSpeechAt[lane] = DateTime.UtcNow;
            }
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
            var tasks = lanes.Select(lane => (lane == SpeakerLabel.Candidate ? _candidateFlux : _speakerFlux).ConnectAsync(
                accessToken, language, engine: SpeechLaneRouting.Engine(AppPreferences.Shared.TranscriptionRoutingMode,
                    AppPreferences.Shared.TranscriptionEngine, lane == SpeakerLabel.Interviewer))).ToList();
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
        if (UsesFluxFor(SpeakerLabel.Candidate)) Interlocked.Increment(ref _sessionGeneration);
        lock (_bufferLock)
        {
            if (UsesFluxFor(SpeakerLabel.Candidate)) _micBuffer.Clear();
            _systemBuffer.Clear();
            if (UsesFluxFor(SpeakerLabel.Candidate)) _candidatePartialState.Reset();
            _speakerPartialState.Reset();
        }
        if (UsesFluxFor(SpeakerLabel.Candidate)) _candidateTurn.Reset();
        _speakerTurn.Reset();
        if (UsesFluxFor(SpeakerLabel.Candidate)) EventBus.Shared.PublishPartialTranscription(
            new PartialTranscriptionEvent(string.Empty, SpeakerLabel.Candidate, true));
        if (_systemAudioEnabled)
        {
            EventBus.Shared.PublishPartialTranscription(
                new PartialTranscriptionEvent(string.Empty, SpeakerLabel.Interviewer, true));
        }
        ScheduleFluxLeaseRenewal();
        StartFluxIdleAudit();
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
        // The live engines report no language, so identify it from the text: stamping
        // the configured one made a question asked in another language reach the AI
        // (and its answer-language checks) as the wrong language.
        string language = SpokenText.DetectLanguage(text, WhisperService.GetCurrentLanguageCode());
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

        StopFluxIdleAudit();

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

    // MARK: Idle lane suspension

    private DeepgramFluxEngine FluxFor(SpeakerLabel speaker) =>
        speaker == SpeakerLabel.Candidate ? _candidateFlux : _speakerFlux;

    /// <summary>Total seconds Flux lanes spent suspended this session.</summary>
    internal double FluxSuspendedSeconds
    {
        get { lock (_fluxGate) { return _fluxSuspendedSeconds; } }
    }

    /// <summary>
    /// Watches every live lane and closes the ones nobody is speaking into.
    ///
    /// Two seconds is a deliberately coarse tick: suspension decisions are made
    /// against a 15-second threshold, so polling faster would only burn wakeups.
    /// </summary>
    private void StartFluxIdleAudit()
    {
        StopFluxIdleAudit();
        var cts = new CancellationTokenSource();
        _fluxIdleAuditCts = cts;
        _ = Task.Run(async () =>
        {
            try
            {
                while (!cts.IsCancellationRequested)
                {
                    await Task.Delay(
                        TimeSpan.FromSeconds(AppConfig.FluxIdleAuditIntervalSeconds),
                        cts.Token).ConfigureAwait(false);
                    SuspendIdleFluxLanes();
                }
            }
            catch (OperationCanceledException)
            {
            }
        }, cts.Token);
    }

    private void StopFluxIdleAudit()
    {
        _fluxIdleAuditCts?.Cancel();
        _fluxIdleAuditCts?.Dispose();
        _fluxIdleAuditCts = null;
    }

    private void SuspendIdleFluxLanes()
    {
        if (!IsListening || !UsesFlux) return;

        var now = DateTime.UtcNow;

        // Collect candidates under the flux gate, then read turn state outside
        // it. The turn coordinator takes its own lock and the commit path runs
        // the other way round (coordinator, then flux state), so holding both at
        // once here would invert the order and can deadlock.
        var candidates = new List<SpeakerLabel>();
        lock (_fluxGate)
        {
            if (!_isFluxConnected || _isFluxShutdownInProgress) return;
            foreach (var lane in _requiredFluxLanes)
            {
                if (_suspendedFluxLanes.Contains(lane) || _resumingFluxLanes.Contains(lane))
                {
                    continue;
                }

                var lastSpeech = _fluxLaneLastSpeechAt.TryGetValue(lane, out var at) ? at : now;
                if ((now - lastSpeech).TotalSeconds >= AppConfig.FluxIdleSuspendSeconds)
                {
                    candidates.Add(lane);
                }
            }
        }

        var toSuspend = new List<SpeakerLabel>();
        foreach (var lane in candidates)
        {
            // Never cut a lane mid-turn. Flux finalizes after 1.8s of silence,
            // so an open turn here means the speaker is still going and closing
            // the socket would drop the tail of what they said.
            if (TurnFor(lane).IsTurnOpen) continue;

            lock (_fluxGate)
            {
                // Re-check: speech may have arrived, or the lanes torn down,
                // while the turn state was read outside the gate.
                if (_isFluxShutdownInProgress ||
                    _suspendedFluxLanes.Contains(lane) ||
                    _resumingFluxLanes.Contains(lane))
                {
                    continue;
                }
                var lastSpeech = _fluxLaneLastSpeechAt.TryGetValue(lane, out var at) ? at : now;
                if ((DateTime.UtcNow - lastSpeech).TotalSeconds < AppConfig.FluxIdleSuspendSeconds)
                {
                    continue;
                }
                _suspendedFluxLanes.Add(lane);
                _fluxSuspendStartedAt[lane] = DateTime.UtcNow;
            }
            toSuspend.Add(lane);
        }

        foreach (var lane in toSuspend)
        {
            _ = FluxFor(lane).SuspendAsync();
        }
    }

    /// <summary>
    /// Record that this lane's VAD just heard speech, and reopen the socket if
    /// the lane was suspended.
    ///
    /// Called from the audio path, so it must return immediately — the socket
    /// opens on a background task while incoming chunks accumulate in the
    /// engine's pre-roll ring and are replayed the moment it is live.
    /// </summary>
    private void NoteFluxLaneSpeech(SpeakerLabel lane)
    {
        lock (_fluxGate)
        {
            _fluxLaneLastSpeechAt[lane] = DateTime.UtcNow;
            if (!_suspendedFluxLanes.Contains(lane) ||
                _resumingFluxLanes.Contains(lane) ||
                _isFluxShutdownInProgress)
            {
                return;
            }
            _resumingFluxLanes.Add(lane);
            if (_fluxSuspendStartedAt.Remove(lane, out var startedAt))
            {
                _fluxSuspendedSeconds += (DateTime.UtcNow - startedAt).TotalSeconds;
            }
        }

        _ = ResumeFluxLaneAsync(lane);
    }

    private async Task ResumeFluxLaneAsync(SpeakerLabel lane)
    {
        try
        {
            string accessToken = await SupabaseService.Shared.GetAccessTokenAsync()
                .ConfigureAwait(false);
            await FluxFor(lane).ResumeAsync(accessToken).ConfigureAwait(false);
            lock (_fluxGate)
            {
                _suspendedFluxLanes.Remove(lane);
                _resumingFluxLanes.Remove(lane);
            }
        }
        catch (Exception ex)
        {
            // A lane that cannot reopen must not stay silently closed — that
            // would look exactly like transcription being broken. Hand the whole
            // path back to the batch engine instead.
            AppLogger.STT.Error($"Flux lane resume failed ({lane}): {ex.Message}");
            lock (_fluxGate)
            {
                _suspendedFluxLanes.Remove(lane);
                _resumingFluxLanes.Remove(lane);
            }
            PublishFluxFallbackWarning(
                "Live streaming transcription could not resume; using batch Nova-3 for this meeting.");
            await DisconnectFluxLanesAsync(refreshUsage: true).ConfigureAwait(false);
        }
    }

    private void PublishFluxFallbackWarning(string message)
    {
        if (!IsListening || _isStopping) return;
        AppLogger.STT.Warning(message);
        EventBus.Shared.PublishWarning(new WarningEvent("STT", message));
    }

}
