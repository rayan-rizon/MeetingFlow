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
        string mode = AppPreferences.Shared.TranscriptionRoutingMode;
        string selected = AppPreferences.Shared.TranscriptionEngine;
        var lanes = SpeechLaneRouting.StreamingLanes(mode, selected, _systemAudioEnabled)
            .Where(lane => !_fluxLanes.HasFallenBack(lane))
            .Where(lane => lane != SpeakerLabel.Candidate || SpeakerAttributionPolicy.ShouldTranscribeMicrophone(
                AppPreferences.Shared.TranscribeMicrophone, _systemAudioEnabled))
            .ToArray();
        if (lanes.Length == 0) return;
        // Before any lane opens: resumes reuse the same list.
        SttVocabulary.Refresh();

        // A reconnect (including the 90s lease renewal) opens fresh sockets, so
        // no lane is suspended and every lane's idle clock restarts.
        _fluxLanes.Begin(lanes);

        // Only the lanes that stream are subscribed; the other lane's engine
        // stays untouched, so e.g. the Smart Saver microphone never sees Soniox.
        foreach (var lane in lanes)
        {
            var engine = FluxFor(lane);
            engine.EventReceived -= FluxHandlerFor(lane);
            engine.EventReceived += FluxHandlerFor(lane);
        }

        string accessToken;
        try
        {
            accessToken = await SupabaseService.Shared.GetAccessTokenAsync()
                .ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            AppLogger.STT.Error($"Streaming authentication failed: {ex.Message}");
            foreach (var lane in lanes)
            {
                await FallBackToBatchAsync(
                    lane,
                    $"Live transcription is unavailable for {LaneName(lane)}. Choose another transcription model in Settings → Audio & Models.",
                    refreshUsage: false).ConfigureAwait(false);
            }
            return;
        }

        string language = WhisperService.GetCurrentLanguageCode();
        await Task.WhenAll(lanes.Select(lane => ConnectFluxLaneAsync(
            lane,
            accessToken,
            language,
            SpeechLaneRouting.LiveEngine(mode, selected, lane == SpeakerLabel.Interviewer, language)))).ConfigureAwait(false);
        AppLogger.STT.Info($"Flux lanes connecting ({string.Join(", ", lanes)})");
    }

    /// <summary>Open one lane. A failure moves only this lane to batch.</summary>
    private async Task ConnectFluxLaneAsync(
        SpeakerLabel lane,
        string accessToken,
        string language,
        string engine)
    {
        int attempt = _fluxConnectAttempts.AddOrUpdate(lane, 1, (_, n) => n + 1);
        try
        {
            // As the final's identity below: the microphone is the user unless
            // it is the only lane.
            await FluxFor(lane).ConnectAsync(accessToken, language, engine: engine,
                    diarizeSpeakers: lane == SpeakerLabel.Interviewer || !_systemAudio.IsCapturing)
                .ConfigureAwait(false);
            _ = FallBackIfNeverReadyAsync(lane, attempt);
        }
        catch (Exception ex)
        {
            AppLogger.STT.Error($"Streaming connection failed ({lane}): {ex.Message}");
            await FallBackToBatchAsync(
                lane,
                $"Live transcription is unavailable for {LaneName(lane)}. Choose another transcription model in Settings → Audio & Models.",
                refreshUsage: false).ConfigureAwait(false);
        }
    }

    private readonly System.Collections.Concurrent.ConcurrentDictionary<SpeakerLabel, int> _fluxConnectAttempts = new();

    /// <summary>
    /// The relay admitted the lane but the provider never said it is ready: the
    /// audio stays on batch and nothing would retry it. Hand it to the batch
    /// fallback, which schedules the reconnect. Only this connect attempt's timer
    /// may do so; a later reconnect of the same lane owns its own deadline.
    /// </summary>
    private async Task FallBackIfNeverReadyAsync(SpeakerLabel lane, int attempt)
    {
        await Task.Delay(TimeSpan.FromSeconds(AppConfig.FluxReadinessTimeoutSeconds)).ConfigureAwait(false);
        if (!IsListening || _isStopping) return;
        if (!_fluxConnectAttempts.TryGetValue(lane, out int current) || current != attempt) return;
        if (!_fluxLanes.IsRequired(lane) || _fluxLanes.IsLive(lane)) return;
        AppLogger.STT.Error($"Flux lane not ready {AppConfig.FluxReadinessTimeoutSeconds:0}s after admission ({lane}); reconnecting");
        await FallBackToBatchAsync(
            lane,
            $"Live transcription is unavailable for {LaneName(lane)}. Choose another transcription model in Settings → Audio & Models.")
            .ConfigureAwait(false);
    }

    private static string LaneName(SpeakerLabel lane) =>
        lane == SpeakerLabel.Candidate ? "your microphone" : "meeting audio";

    private Action<DeepgramFluxEvent> FluxHandlerFor(SpeakerLabel lane) =>
        lane == SpeakerLabel.Candidate ? HandleCandidateFluxEvent : HandleSpeakerFluxEvent;

    /// <summary>
    /// Give one lane up: its audio goes to the batch engine and its socket is
    /// closed until a reconnect brings it back (<see cref="ScheduleFluxReconnect"/>).
    /// The other lane keeps streaming. Safe to call
    /// repeatedly — only the first call for a lane does anything.
    /// </summary>
    private async Task FallBackToBatchAsync(
        SpeakerLabel lane,
        string warning,
        bool refreshUsage = true)
    {
        if (!_fluxLanes.Drop(lane)) return;

        FluxFor(lane).EventReceived -= FluxHandlerFor(lane);
        PublishFluxFallbackWarning(warning);
        ScheduleFluxReconnect();
        try
        {
            await FluxFor(lane).DisconnectAsync().ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            AppLogger.STT.Debug($"Flux lane close after fallback failed ({lane}): {ex.Message}");
        }

        if (!_fluxLanes.AnyLive)
        {
            // Nothing left to audit or suspend until a reconnect succeeds.
            StopFluxIdleAudit();
        }
        if (refreshUsage)
        {
            await RefreshUsageAfterLaneCloseAsync().ConfigureAwait(false);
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
                PublishFluxDraft(source, fluxEvent);
                break;

            case DeepgramFluxEventType.TurnResumed:
                TurnFor(source).SetSpeechActive(true);
                break;

            case DeepgramFluxEventType.TurnEnded:
                NoteProviderPause(source, fluxEvent);
                if (source == SpeakerLabel.Candidate)
                {
                    if (CandidateTurnEndIsAlreadyCommitted(fluxEvent)) break;
                    NoteStreamedCandidateTurnEnd(fluxEvent);
                }
                CommitFluxTurn(source, fluxEvent.Text, fluxEvent.Confidence, fluxEvent.SpeakerIdentityId);
                break;
        }
    }

    private void NoteProviderPause(SpeakerLabel source, DeepgramFluxEvent ended)
    {
        _turnPauses.TryRemove(source, out _);
        if (ended.SpeechStart is not { } start || ended.SpeechEnd is not { } end || start > end) return;
        if (_lastTurnSpeechEnd.TryGetValue(source, out double previousEnd))
            _turnPauses[source] = Math.Max(0, start - previousEnd);
        _lastTurnSpeechEnd[source] = end;
    }

    private void HandleFluxDisconnected(SpeakerLabel source)
    {
        if (!_fluxLanes.IsRequired(source)) return;
        // What this lane sent since its provider last ended a turn exists only in
        // the engine: usually the question being asked when the socket died.
        float[] lost = FluxFor(source).TakeUncommittedSpeech();
        // Drops the lane synchronously, so the final below takes the batch path.
        _ = FallBackToBatchAsync(
            source,
            $"Live transcription was interrupted for {LaneName(source)}. Choose another transcription model in Settings → Audio & Models.");
        RecoverLostStreamingSpeech(source, lost);
    }

    /// <summary>
    /// Transcribe, with the batch engine, speech a live lane lost when its socket
    /// died. Without this the question the other person was asking at the moment
    /// of the drop never reached the transcript or the AI. Mirrors macOS
    /// STTService.recoverLostStreamingSpeech.
    /// </summary>
    private void RecoverLostStreamingSpeech(SpeakerLabel source, float[] samples)
    {
        if (samples.Length == 0) return;
        AppLogger.STT.Info(
            $"Recovering {samples.Length / (double)AppConfig.AudioSampleRate:F1}s of {source} speech the live lane lost");
        QueueFinalTranscription(source, samples, audioEnd: null);
        ScheduleCommit(source);
    }

    private void ActivateFluxLane(SpeakerLabel source)
    {
        _lastTurnSpeechEnd.TryRemove(source, out _);
        _turnPauses.TryRemove(source, out _);
        // A new socket restarts its audio clock at zero.
        _streamClocks.TryRemove(source, out _);
        if (source == SpeakerLabel.Candidate) _candidateWordsEndAt = null;
        if (!_fluxLanes.MarkConnected(source)) return;

        // Audio captured during this lane's relay handshake belongs to the batch
        // lane. Retire that incomplete work before switching ownership so it cannot
        // be finalized as a duplicate when the meeting later stops. Only this lane's
        // work is retired: the other lane may still be mid-turn on its own engine.
        RetireGeneration(source);
        lock (_bufferLock)
        {
            (source == SpeakerLabel.Candidate ? _micBuffer : _systemBuffer).Clear();
            PartialStateFor(source).Reset();
        }
        ClearSegmentState(source);
        TurnFor(source).Reset();
        if (source == SpeakerLabel.Candidate)
        {
            _candidateHoldsSpeechClearOfSpeaker = false;
            _candidateHoldsPossibleEcho = false;
        }
        // A retired final never reports completion, so clear the lane's
        // "transcribing" indicator here or it would stay lit.
        EventBus.Shared.PublishTranscriptionState(
            new TranscriptionStateEvent(source, false, UsesCloudTranscriptionFor(source)));
        EventBus.Shared.PublishPartialTranscription(
            new PartialTranscriptionEvent(string.Empty, source, true));
        StartFluxIdleAudit();
        NoteFluxLaneRecovered();
        _ = SubscriptionService.Shared.RefreshAsync();
        AppLogger.STT.Info($"Flux lane live ({source}); model-owned turn detection active");
    }

    private void BeginFluxTurn(SpeakerLabel source)
    {
        var turn = TurnFor(source);
        turn.SetSpeechActive(true);
        if (source == SpeakerLabel.Candidate)
        {
            _candidateTurnPeakRms = 0;
            MarkFluxTurnOnset(source);
            _candidatePreviousTurnEndedAt = _candidateLastTurnEndAt;
            _candidateStartedDuringSystemAudio = _systemAudioEnabled &&
                DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        }
        else
        {
            _speakerTurnPeakRms = 0;
            MarkFluxTurnOnset(source);
            _isSpeakerSpeechActive = true;
            _lastSystemSpeechAt = DateTime.UtcNow;
        }
    }

    /// <summary>
    /// Where the lane's open turn began, once. A draft proves a turn is open: Flux
    /// opened the first of two "No."s with drafts and no StartOfTurn (2026-11-13),
    /// and without an onset its commit was filed after the speaker's next question.
    /// </summary>
    private void MarkFluxTurnOnset(SpeakerLabel source)
    {
        if (source == SpeakerLabel.Candidate)
        {
            _candidateTurnStartedAt ??= StreamedTurnOnset(source);
            _candidateEvidenceStartedAt ??= _candidateTurnStartedAt;
        }
        else if (_speakerTurnStartedAt is null)
        {
            var onset = StreamedTurnOnset(source);
            _speakerTurnStartedAt = onset;
            _attribution.ClaimSpeakerBursts(onset);
        }
    }

    private void PublishFluxDraft(SpeakerLabel source, DeepgramFluxEvent draft)
    {
        string normalized = draft.Text.Trim();
        if (source == SpeakerLabel.Candidate)
        {
            // A hypothesis in another script than the meeting's is never shown: its
            // final is dropped the same way, so the row would only flash it.
            if (normalized.Length > 0 && IsOffScriptMicrophoneText(normalized)) return;
            NoteCandidateDraft(normalized,
                draft.SpeechStart is { } first && draft.SpeechEnd is { } last && first <= last ? (first, last) : null);
        }
        else if (normalized.Length > 0)
        {
            MarkFluxTurnOnset(source);
        }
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

    private readonly System.Collections.Concurrent.ConcurrentDictionary<SpeakerLabel, string?> _voiceIdentities = new();
    // macOS lastStreamedTurnAudioEnd: end of the last committed turn on each
    // socket's audio clock, and the measured pause before the turn being
    // committed. A new socket restarts its clock, so a connection clears them.
    private readonly System.Collections.Concurrent.ConcurrentDictionary<SpeakerLabel, double> _lastTurnSpeechEnd = new();
    private readonly System.Collections.Concurrent.ConcurrentDictionary<SpeakerLabel, double> _turnPauses = new();

    private void CommitFluxTurn(SpeakerLabel source, string text, float confidence, string? identity)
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
        // The batch path gates every result on the meeting's language; a live lane's
        // final did not. The user's own voice is in the language they picked, so text
        // in another script is the recognizer's mistake (English in Bengali script).
        if (source == SpeakerLabel.Candidate && IsOffScriptMicrophoneText(normalized))
        {
            AppLogger.STT.Info("Dropped a live microphone line written in another script than the meeting language");
            TurnFor(source).SetSpeechActive(false);
            EventBus.Shared.PublishPartialTranscription(new PartialTranscriptionEvent(string.Empty, source, true));
            return;
        }

        // Diarization labels other people. With the meeting's audio captured, the
        // microphone lane is the candidate themself and must stay "You".
        _voiceIdentities[source] = source == SpeakerLabel.Interviewer || !_systemAudio.IsCapturing ? identity : null;
        var turn = TurnFor(source);
        turn.SetSpeechActive(false);
        if (source == SpeakerLabel.Interviewer)
        {
            _isSpeakerSpeechActive = false;
        }
        long sequence = turn.BeginFinal();
        ApplyFinal(source, sequence, new FinalTranscriptResult(
            normalized,
            confidence,
            language,
            DurationSeconds: 0));

        // Flux already decided that the turn ended, so the batch continuation
        // timer is unnecessary. Attribution may still apply its bounded cross-
        // lane hold before publishing a microphone turn.
        CommitPendingTurn(source);
        EventBus.Shared.PublishPartialTranscription(
            new PartialTranscriptionEvent(TurnFor(source).ConfirmedText, source, true));
    }

    /// <summary>
    /// Reopen a lane's socket before the relay's 110-second limit ends it.
    /// A lane is recycled on its own clock, only while open, and in a gap in
    /// speech unless the 104s deadline is close. Idle suspended lanes are skipped.
    /// Mirrors macOS LaneSuspensionController.recycleAgedLanes.
    /// </summary>
    private void RecycleAgedFluxLanes()
    {
        if (!IsListening) return;

        var lanes = new[] { SpeakerLabel.Candidate, SpeakerLabel.Interviewer };
        foreach (var lane in lanes)
        {
            if (!_fluxLanes.IsLive(lane) || _fluxLanes.IsSuspended(lane)) continue;

            bool turnOpen = TurnFor(lane).IsTurnOpen;
            if (_fluxLanes.RecycleAge(lane, turnOpen) is { } due)
            {
                _ = RecycleFluxLaneAsync(lane, due.AgeSeconds, due.MidSpeech);
            }
        }
    }

    private async Task RecycleFluxLaneAsync(SpeakerLabel lane, double age, bool midSpeech)
    {
        if (!_fluxLanes.TrySuspendToRecycle(lane)) return;
        AppLogger.STT.Info($"♻️ Recycling {lane} lane at {(int)age}s (midSpeech={midSpeech})");
        try
        {
            await FluxFor(lane).SuspendAsync().ConfigureAwait(false);
            if (_fluxLanes.BeginResume(lane))
            {
                await ResumeFluxLaneAsync(lane).ConfigureAwait(false);
            }
            else if (!_fluxLanes.HasFallenBack(lane) && _fluxLanes.IsLive(lane))
            {
                _fluxLanes.EndResume(lane);
            }
        }
        catch (OperationCanceledException)
        {
            _fluxLanes.EndResume(lane);
        }
        catch (Exception ex)
        {
            _fluxLanes.EndResume(lane);
            if (!IsListening || _isStopping) return;
            AppLogger.STT.Error($"Flux lane recycle failed ({lane}): {ex.Message}");
            await FallBackToBatchAsync(
                lane,
                $"Live transcription could not reconnect for {LaneName(lane)}. Choose another transcription model in Settings → Audio & Models.")
                .ConfigureAwait(false);
        }
    }

    private async Task DisconnectFluxLanesAsync(bool refreshUsage)
    {
        _fluxLanes.BeginShutdown();

        StopFluxIdleAudit();

        _candidateFlux.EventReceived -= HandleCandidateFluxEvent;
        _speakerFlux.EventReceived -= HandleSpeakerFluxEvent;
        await Task.WhenAll(
            _candidateFlux.DisconnectAsync(),
            _speakerFlux.DisconnectAsync()).ConfigureAwait(false);

        _fluxLanes.EndShutdown();
        if (refreshUsage)
        {
            await RefreshUsageAfterLaneCloseAsync().ConfigureAwait(false);
        }
    }

    /// <summary>The relay finalizes a lease from server time, so give it a moment
    /// before reading the balance back.</summary>
    private static async Task RefreshUsageAfterLaneCloseAsync()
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

    // MARK: Idle lane suspension

    private DeepgramFluxEngine FluxFor(SpeakerLabel speaker) =>
        speaker == SpeakerLabel.Candidate ? _candidateFlux : _speakerFlux;

    /// <summary>Total seconds Flux lanes spent suspended this session.</summary>
    internal double FluxSuspendedSeconds => _fluxLanes.SuspendedSeconds;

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
                    AuditFluxLanes();
                }
            }
            catch (OperationCanceledException)
            {
            }
        }, cts.Token);
    }

    private void AuditFluxLanes()
    {
        SuspendIdleFluxLanes();
        RecycleAgedFluxLanes();
    }

    private void StopFluxIdleAudit()
    {
        _fluxIdleAuditCts?.Cancel();
        _fluxIdleAuditCts?.Dispose();
        _fluxIdleAuditCts = null;
    }

    private void SuspendIdleFluxLanes()
    {
        if (!IsListening) return;

        var threshold = TimeSpan.FromSeconds(AppConfig.FluxIdleSuspendSeconds);
        bool preserveSpeakerContext = _speakerFlux.PreservesConversationContext;
        var toSuspend = new List<SpeakerLabel>();
        foreach (var lane in _fluxLanes.IdleCandidates(threshold, preserveSpeakerContext))
        {
            // Never cut a lane mid-turn. Flux finalizes after 1.8s of silence,
            // so an open turn here means the speaker is still going and closing
            // the socket would drop the tail of what they said. The turn state
            // is read outside the tracker's lock: the turn coordinator takes its
            // own lock and the commit path runs the other way round.
            if (TurnFor(lane).IsTurnOpen) continue;

            // Re-checks idleness under the lock: speech may have arrived, or the
            // lanes been torn down, while the turn state was read.
            if (_fluxLanes.TrySuspend(lane, threshold, preserveSpeakerContext))
            {
                toSuspend.Add(lane);
            }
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
        if (_fluxLanes.NoteSpeech(lane))
        {
            _ = ResumeFluxLaneAsync(lane);
        }
    }

    private async Task ResumeFluxLaneAsync(SpeakerLabel lane)
    {
        try
        {
            string accessToken = await SupabaseService.Shared.GetAccessTokenAsync()
                .ConfigureAwait(false);
            await FluxFor(lane).ResumeAsync(accessToken).ConfigureAwait(false);
            _fluxLanes.EndResume(lane, resumed: true);
            if (!_fluxLanes.IsLive(lane))
            {
                // The lane fell back or the meeting ended while the socket was
                // opening; nothing owns this socket any more.
                await FluxFor(lane).DisconnectAsync().ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException)
        {
            // The lane was closed while the relay admitted it (the meeting
            // stopped or the lanes reconnected); whoever closed it owns what
            // follows, so this is not a reason to fall back to batch.
            _fluxLanes.EndResume(lane);
        }
        catch (Exception ex)
        {
            // A lane that cannot reopen must not stay silently closed — that
            // would look exactly like transcription being broken. Hand this
            // lane back to the batch engine; the other lane is unaffected.
            AppLogger.STT.Error($"Flux lane resume failed ({lane}): {ex.Message}");
            _fluxLanes.EndResume(lane);
            await FallBackToBatchAsync(
                lane,
                $"Live transcription could not reconnect for {LaneName(lane)}. Choose another transcription model in Settings → Audio & Models.")
                .ConfigureAwait(false);
        }
    }

    private void PublishFluxFallbackWarning(string message)
    {
        if (!IsListening || _isStopping) return;
        AppLogger.STT.Warning(message);
        // Offline, the lane dropped because the network did, not the model: the
        // batch engine picks the audio up again once the connection is back.
        if (!NetworkMonitor.Shared.IsConnected) message = ConnectivityNotices.OfflineWarning;
        // The relay refuses a renewal the reserve can't cover; not a model problem.
        else if (MeetingCreditStages.CaptionsStoppedForCredits) message = MeetingCreditStages.CaptionsStoppedWarning;
        EventBus.Shared.PublishWarning(new WarningEvent("STT", message));
    }

}
