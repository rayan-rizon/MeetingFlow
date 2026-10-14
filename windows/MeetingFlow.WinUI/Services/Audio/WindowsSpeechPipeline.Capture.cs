using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsSpeechPipeline
{
    internal readonly record struct MicrophoneSuppressionContext(
        float micEnergy,
        float systemAudioLevel,
        bool systemAudioEnabled,
        bool systemSpeechActive,
        bool micHasSpeechInProgress);

    private void ProcessMicrophoneChunk(AudioChunk chunk)
    {
        _lastMicLevel = chunk.RMSEnergy;
        var vad = _micVad.Process(chunk.Samples);
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Candidate, vad.Energy));
        UpdateSpeechState(SpeakerLabel.Candidate, vad);

        // Drop only fresh bleed-through chunks. Never flush an in-progress mic turn:
        // that permanently loses candidate speech and made live transcripts vanish.
        if (IsSystemAudioDominant(chunk.RMSEnergy))
        {
            AppLogger.STT.Debug("Mic chunk suppressed while speaker owns the turn");
            return;
        }

        // Tone feedback for the speaking metronome (macOS publishes a pitch reading
        // per microphone buffer). Only the candidate's own speech is analysed.
        if (vad.IsSpeech)
        {
            foreach (float pitch in VoiceDeliveryMonitor.PitchReadings(chunk.Samples))
                EventBus.Shared.PublishAudioPitchReady(pitch);
        }

        if (SendFluxChunk(SpeakerLabel.Candidate, chunk, vad)) return;
        ProcessBatchChunk(SpeakerLabel.Candidate, chunk, vad);
    }

    private void ProcessSystemAudioChunk(AudioChunk chunk)
    {
        if (!_systemAudioEnabled)
        {
            return;
        }

        var vad = _systemVad.Process(chunk.Samples);
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Interviewer, vad.Energy));
        UpdateSpeechState(SpeakerLabel.Interviewer, vad);

        TrackSystemSpeech(chunk, vad);
        if (SendFluxChunk(SpeakerLabel.Interviewer, chunk, vad)) return;
        ProcessBatchChunk(SpeakerLabel.Interviewer, chunk, vad);
    }

    private bool SendFluxChunk(SpeakerLabel speaker, AudioChunk chunk, VADResult vad)
    {
        // Per lane: a lane that is not live (not streamed in this mode, still
        // connecting, or fallen back) goes to the batch engine without affecting
        // the other lane.
        if (!IsFluxLaneLive(speaker)) return false;

        // The local VAD runs on every chunk regardless of which engine owns the
        // lane, so it stays accurate while a lane is suspended. Speech both
        // resets the idle clock and reopens a lane that was closed to stop the
        // provider meter; the chunk below still lands, in the engine's pre-roll
        // ring, while the socket is reopening.
        if (vad.IsSpeech)
        {
            NoteFluxLaneSpeech(speaker);
        }

        if (speaker == SpeakerLabel.Candidate)
        {
            if (vad.IsSpeech)
            {
                _candidateTurnPeakRms = Math.Max(_candidateTurnPeakRms, chunk.RMSEnergy);
            }
            _candidateFlux.Send(chunk.Samples);
            return true;
        }
        if (vad.IsSpeech)
        {
            _speakerTurnPeakRms = Math.Max(_speakerTurnPeakRms, chunk.RMSEnergy);
        }
        _speakerFlux.Send(chunk.Samples);
        return true;
    }

    private void ProcessBatchChunk(SpeakerLabel speaker, AudioChunk chunk, VADResult vad)
    {
        if (!vad.IsSpeech)
        {
            FinishSegmentIfEnded(speaker, vad);
            return;
        }
        var buffer = speaker == SpeakerLabel.Candidate ? _micBuffer : _systemBuffer;
        var partialState = PartialStateFor(speaker);
        lock (_bufferLock)
        {
            buffer.AddRange(chunk.Samples);
            partialState.RecordSamples(chunk);
            TrimBuffer(buffer);
        }
        SchedulePartial(speaker);
    }

    private void TrackSystemSpeech(AudioChunk chunk, VADResult vad)
    {
        if (!vad.IsSpeech)
        {
            _isSpeakerSpeechActive = false;
            return;
        }

        _lastSystemSpeechAt = DateTime.UtcNow;
        _systemAudioLevel = chunk.RMSEnergy;
        if (_isSpeakerSpeechActive) return;
        _isSpeakerSpeechActive = true;
        EventBus.Shared.PublishSpeechDetection(
            new SpeechDetectionEvent(true, SpeakerLabel.Interviewer, vad.Energy));
    }

    private void FinishSegmentIfEnded(SpeakerLabel speaker, VADResult vad)
    {
        if (vad.Event == VADEvent.SpeechEnded) FinishSpeechSegment(speaker);
    }

    // ── IsSpeakerSpeechActive ─────────────────────────────────────────────
    // True while the interviewer VAD reports active speech; mirrors macOS
    // STTService.isSpeakerSpeechActive published Bool.
    private bool _isSpeakerSpeechActive;

    private bool IsSystemAudioDominant(float micEnergy)
    {
        if (!_systemAudioEnabled)
        {
            return false;
        }

        bool activeRecently = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromSeconds(AppConfig.SystemAudioActiveWindowForSuppression);
        return ShouldDropMicrophoneChunkDuringSystemSpeech(new MicrophoneSuppressionContext(
            micEnergy,
            _systemAudioLevel,
            _systemAudioEnabled,
            activeRecently,
            HasBufferedAudio(SpeakerLabel.Candidate)));
    }

    internal static bool IsMicDominantForSpeakerPriority(float micEnergy, float systemAudioLevel)
    {
        bool micHasAbsoluteSpeech = micEnergy > AppConfig.VadThreshold * 2.0f;
        bool micIsDominant = micEnergy > systemAudioLevel * 1.2f;
        return micHasAbsoluteSpeech || micIsDominant;
    }

    internal static bool ShouldDropMicrophoneChunkDuringSystemSpeech(
        MicrophoneSuppressionContext context)
    {
        if (!context.systemAudioEnabled) return false;
        if (!context.systemSpeechActive) return false;
        if (context.micHasSpeechInProgress) return false;

        return !IsMicDominantForSpeakerPriority(
            context.micEnergy,
            context.systemAudioLevel);
    }

    private static void TrimBuffer(List<float> buffer)
    {
        int maxSamples = (int)(AppConfig.MaxWhisperContextSeconds * AppConfig.AudioSampleRate);
        if (buffer.Count > maxSamples)
        {
            buffer.RemoveRange(0, buffer.Count - maxSamples);
        }
    }

    private void UpdateSpeechState(SpeakerLabel speaker, VADResult vad)
    {
        var turn = TurnFor(speaker);
        turn.SetSpeechActive(vad.IsSpeech);

        if (vad.Event == VADEvent.SpeechStarted)
        {
            CancelCommitTimer(speaker);
            CommitPendingTurn(speaker);
            if (speaker == SpeakerLabel.Candidate && _candidateTurnStartedAt is null)
            {
                // Keep this window narrow: the normal reply immediately after a
                // speaker turn must remain Candidate, while true overlap/bleed is
                // held for system-source reconciliation.
                _candidateStartedDuringSystemAudio = _systemAudioEnabled &&
                    DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
                _candidateTurnStartedAt ??= DateTime.UtcNow;
            }
            else if (speaker == SpeakerLabel.Interviewer)
                _speakerTurnStartedAt ??= DateTime.UtcNow;
            AppLogger.STT.Debug($"{speaker}: speech started; pending turn commit cancelled");
        }
    }

}
