using System;
using System.Collections.Generic;
using System.Linq;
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

    /// <summary>
    /// macOS: neural echo cancellation follows the lanes. A cloud streaming mic
    /// lane that hears captured playback gets it; the on-device mic path keeps its
    /// own echo handling. Repeating this is cheap: the worker resets only when
    /// cancellation becomes possible or impossible (system audio lost or back).
    /// </summary>
    private void ConfigureEchoCancellation() => _acousticEcho.Configure(
        MeetingEchoFrontEnd.PreferenceFrom(AppPreferences.Shared.AcousticEchoCancellationOverride),
        _systemAudioEnabled, UsesFluxFor(SpeakerLabel.Candidate));

    private void ProcessMicrophoneChunk(AudioChunk chunk)
    {
        ConfigureEchoCancellation();
        // The room-echo judge reads the raw mic: once echo is cancelled the
        // processed level no longer follows the speaker and would read as
        // headphones. VAD, drafts and recognizers get the processed samples.
        float rawLevel = chunk.RMSEnergy;
        chunk = _acousticEcho.Capture(chunk);
        _lastMicLevel = chunk.RMSEnergy;
        var vad = _micVad.Process(chunk.Samples);
        if (vad.IsSpeech) _fluxLanes.NoteLocalMicrophoneSpeech();
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Candidate, vad.Energy));
        NoteSpeechBurst(SpeakerLabel.Candidate, vad.IsSpeech);
        NoteMicSpeakerOverlap(vad.IsSpeech);
        // Echo is told from the user by the audio: how far the mic rode above the
        // speaker's share of it (AttributionArbiter.HearMicChunk).
        _attribution.HearMicChunk(rawLevel, vad.IsSpeech, DateTime.UtcNow);
        _acousticEcho.SetRoomEchoes(_attribution.EchoVerdictForCancellation);
        UpdateSpeechState(SpeakerLabel.Candidate, vad);

        // Drop only fresh bleed-through chunks. Never flush an in-progress mic turn:
        // that permanently loses candidate speech and made live transcripts vanish.
        bool speakerDominates = IsSystemAudioDominant(chunk.RMSEnergy);
        if (SpeakerAttributionPolicy.ShouldSuppressMicrophoneAudio(
            UsesFluxFor(SpeakerLabel.Candidate), chunk.EchoProcessed,
            speakerDominates))
        {
            AppLogger.STT.Debug("Mic chunk suppressed while speaker owns the turn");
            lock (_bufferLock) _micPreRoll = [];
            return;
        }

        // Tone feedback for the speaking metronome (macOS publishes a pitch reading
        // per microphone buffer). Only the candidate's own speech is analysed.
        if (vad.IsSpeech && (chunk.EchoProcessed || !speakerDominates))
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

        if (!chunk.EchoReferenceProvided) _acousticEcho.Render(chunk);
        var vad = _systemVad.Process(chunk.Samples);
        if (chunk.RMSEnergy > AppConfig.SystemAudioEnergyThreshold)
        {
            _lastSystemEnergyAt = DateTime.UtcNow;
            _attribution.HearSpeakerSound(_lastSystemEnergyAt, chunk.RMSEnergy);
            SpeakerLaneActivity.NoteSound();
        }
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Interviewer, vad.Energy));
        NoteSpeechBurst(SpeakerLabel.Interviewer, vad.IsSpeech);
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
            // The last chunk the VAD called silence opens the next segment. A word
            // that starts late in a 0.3s chunk leaves too little energy for that
            // chunk to count as speech, so it was discarded and the segment began
            // mid-word: "My biggest weakness is…" was transcribed as "biggest
            // weaknesses…". Mirrors macOS STTPipelineState.preRoll, which keeps
            // AppConfig.SpeechPreRollSeconds (two chunks).
            lock (_bufferLock)
            {
                var kept = PreRollFor(speaker).Concat(chunk.Samples).ToArray();
                int max = (int)(AppConfig.SpeechPreRollSeconds * AppConfig.AudioSampleRate);
                SetPreRoll(speaker, kept.Length > max ? kept[^max..] : kept);
            }
            return;
        }
        var buffer = speaker == SpeakerLabel.Candidate ? _micBuffer : _systemBuffer;
        var levels = SegmentLevelsFor(speaker);
        var partialState = PartialStateFor(speaker);
        float[]? head = null;
        bool headAtSegmentEnd = false;
        DateTime headAudioEnd = default;
        lock (_bufferLock)
        {
            if (buffer.Count == 0) buffer.AddRange(PreRollFor(speaker));
            SetPreRoll(speaker, []);
            buffer.AddRange(chunk.Samples);
            var chunkAt = DateTime.UtcNow;
            levels.Add((buffer.Count, chunk.RMSEnergy, chunkAt));
            if (speaker == SpeakerLabel.Candidate) _micSegmentAudioEnd = chunkAt;
            else _systemSegmentAudioEnd = chunkAt;
            partialState.RecordSamples(chunk);

            int? cut = SpeechSegmentPolicy.LongSegmentCutIndex(
                levels.ConvertAll(level => level.Rms),
                buffer.Count / (double)AppConfig.AudioSampleRate);
            if (cut is { } index)
            {
                int end = levels[index].End;
                head = buffer.GetRange(0, end).ToArray();
                headAudioEnd = levels[index].At;
                buffer.RemoveRange(0, end);
                headAtSegmentEnd = index == levels.Count - 1;
                var remaining = levels.Skip(index + 1).Select(level => (level.End - end, level.Rms, level.At)).ToList();
                levels.Clear();
                levels.AddRange(remaining);
            }
            // Backstop only: a segment is cut long before it reaches this.
            if (TrimBuffer(buffer)) levels.Clear();
        }
        if (head is not null) CutLongSpeechSegment(speaker, head, headAtSegmentEnd, headAudioEnd);
        SchedulePartial(speaker);
    }

    /// <summary>
    /// Transcribe the head of a long unbroken segment while the person keeps talking.
    ///
    /// The segment used to grow until a long-enough silence, and past 30s the buffer
    /// kept only the newest audio: a 39s answer was committed without its first three
    /// sentences (macOS replay, 2026-10-28). It also left all of the transcription for
    /// after the person stopped. Cutting at a pause keeps every word; finals apply in
    /// capture order, so the pieces join the same turn, and the turn cannot commit
    /// while speech is still active. Mirrors macOS cutLongSpeechSegment.
    /// </summary>
    private void CutLongSpeechSegment(SpeakerLabel speaker, float[] head, bool atSegmentEnd, DateTime audioEnd)
    {
        var state = PartialStateFor(speaker);
        // The live hypothesis covers the head exactly only when the cut is at the
        // newest chunk; otherwise it already includes words after the cut.
        string hypothesis = atSegmentEnd ? state.LastHypothesis : string.Empty;
        // A draft of the pre-cut window would show the head twice, and the
        // stabilizer cannot bridge from the head's words to the tail's.
        state.Reset();
        DraftFor(speaker).Reset();
        AppLogger.STT.Info(
            $"{speaker}: long segment cut at {head.Length / (double)AppConfig.AudioSampleRate:F1}s — transcribing it while speech continues");
        QueueFinalTranscription(speaker, head, audioEnd, hypothesis);
    }

    // ── Segment state ─────────────────────────────────────────────────────
    // Pre-roll and per-chunk loudness are guarded by _bufferLock; the live
    // hypotheses of cut segment heads belong to the lane's finalization module.
    private float[] _micPreRoll = [];
    private float[] _systemPreRoll = [];
    private readonly List<(int End, float Rms, DateTime At)> _micSegmentLevels = [];
    private readonly List<(int End, float Rms, DateTime At)> _systemSegmentLevels = [];
    // When the newest buffered chunk ran. Chunks carry no capture time, and a
    // slow transcriber returns a segment long after its audio.
    private DateTime? _micSegmentAudioEnd;
    private DateTime? _systemSegmentAudioEnd;

    private float[] PreRollFor(SpeakerLabel speaker) =>
        speaker == SpeakerLabel.Candidate ? _micPreRoll : _systemPreRoll;

    private void SetPreRoll(SpeakerLabel speaker, float[] samples)
    {
        if (speaker == SpeakerLabel.Candidate) _micPreRoll = samples;
        else _systemPreRoll = samples;
    }

    private List<(int End, float Rms, DateTime At)> SegmentLevelsFor(SpeakerLabel speaker) =>
        speaker == SpeakerLabel.Candidate ? _micSegmentLevels : _systemSegmentLevels;

    private DateTime? SegmentAudioEnd(SpeakerLabel speaker)
    {
        lock (_bufferLock) return speaker == SpeakerLabel.Candidate ? _micSegmentAudioEnd : _systemSegmentAudioEnd;
    }

    private void ClearSegmentState(SpeakerLabel speaker)
    {
        lock (_bufferLock)
        {
            SetPreRoll(speaker, []);
            SegmentLevelsFor(speaker).Clear();
        }
        TurnFor(speaker).ClearHeads();
    }

    /// <summary>
    /// Confirmed text plus the hypotheses of segment heads still being transcribed,
    /// ready to prefix the live hypothesis of the newest audio. Keeps the opening
    /// words on the live line while a cut head's final is in flight.
    /// </summary>
    private string LiveTextPrefix(SpeakerLabel speaker)
    {
        var parts = new List<string> { TurnFor(speaker).ConfirmedText };
        parts.AddRange(TurnFor(speaker).PendingHeads);
        string text = string.Join(' ', parts.Where(part => !string.IsNullOrWhiteSpace(part)).Select(part => part.Trim()));
        return text.Length == 0 ? string.Empty : text + " ";
    }

    /// <summary>
    /// Track when each side's current burst of speech began. A gap beyond
    /// <see cref="AppConfig.SpeakerBurstGapSeconds"/> starts a new burst, so a new
    /// question is not mistaken for speech that overlapped the candidate's last reply.
    /// </summary>
    /// <summary>
    /// Mic speech in consecutive chunks while the speaker lane has sound is the
    /// speaker's echo (macOS handleVADDecision). An answer given right after the
    /// question overlaps it by one chunk at most.
    /// </summary>
    private void NoteMicSpeakerOverlap(bool isSpeech)
    {
        var now = DateTime.UtcNow;
        bool speakerSounding = now - _lastSystemEnergyAt < TimeSpan.FromSeconds(AppConfig.AudioChunkDuration * 1.2);
        _micSpeakerOverlapRun = isSpeech && speakerSounding ? _micSpeakerOverlapRun + 1 : 0;
        if (_micSpeakerOverlapRun >= SpeakerAttributionPolicy.MicSpeakerOverlapChunks)
        {
            if (_micSpeakerOverlapRun == SpeakerAttributionPolicy.MicSpeakerOverlapChunks)
                AppLogger.STT.Info("Mic hears speech while the speaker talks — treating it as possible echo");
            _micSpeakerOverlapAt = now;
        }
    }

    private void NoteSpeechBurst(SpeakerLabel speaker, bool isSpeech)
    {
        if (!isSpeech) return;
        var now = DateTime.UtcNow;
        var gap = TimeSpan.FromSeconds(AppConfig.SpeakerBurstGapSeconds);
        if (speaker == SpeakerLabel.Interviewer)
        {
            if (now - _lastSystemVadSpeechAt > gap)
            {
                _systemSpeechBurstStartedAt = now;
                _attribution.HearSpeakerBurst(now);
            }
            _lastSystemVadSpeechAt = now;
        }
        else
        {
            if (now - _lastMicSpeechHeardAt > gap) _micSpeechBurstStartedAt = now;
            _lastMicSpeechHeardAt = now;
        }
    }

    /// <summary>
    /// When a streamed turn actually began. The provider's StartOfTurn lags the
    /// audio, and after an idle lane resumes it lagged by up to 9s (macOS, measured
    /// 2026-10-28), so the speaker's question was stamped after the candidate's reply
    /// and sorted below it. The local VAD heard the onset on time; it is used when it
    /// falls after the lane's previous commit, so two turns from one continuous burst
    /// still keep their own order. A speaker lane that is a whole sentence behind is
    /// on its oldest unclaimed burst. Mirrors macOS streamedTurnOnset.
    /// </summary>
    private DateTime StreamedTurnOnset(SpeakerLabel source)
    {
        var now = DateTime.UtcNow;
        if (source == SpeakerLabel.Interviewer &&
            _attribution.OldestUnclaimedBurst(now, _systemSpeechBurstStartedAt) is { } pending)
        {
            return pending;
        }
        var burst = source == SpeakerLabel.Interviewer ? _systemSpeechBurstStartedAt : _micSpeechBurstStartedAt;
        if (burst == DateTime.MinValue) return now;
        var lastCommit = source == SpeakerLabel.Interviewer ? _speakerLastCommitAt : _candidateLastCommitAt;
        // The microphone is clamped by when its previous turn's words ended, by the
        // lane's own clock, when known: a lane that reports a turn late must not push
        // the next one past audio that was already playing.
        if (source == SpeakerLabel.Candidate && _candidateWordsEndAt is { } wordsEnd) lastCommit = wordsEnd;
        var onset = burst > lastCommit ? burst : lastCommit;
        return onset < now ? onset : now;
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

    private static bool TrimBuffer(List<float> buffer)
    {
        int maxSamples = (int)(AppConfig.MaxWhisperContextSeconds * AppConfig.AudioSampleRate);
        if (buffer.Count <= maxSamples) return false;
        buffer.RemoveRange(0, buffer.Count - maxSamples);
        return true;
    }

    private void UpdateSpeechState(SpeakerLabel speaker, VADResult vad)
    {
        // The streaming provider owns turn start/end. Local echo/noise VAD
        // must not reopen a provider-final turn awaiting attribution.
        if (IsFluxLaneLive(speaker)) return;
        var turn = TurnFor(speaker);
        turn.SetSpeechActive(vad.IsSpeech);

        if (vad.Event == VADEvent.SpeechStarted)
        {
            if (speaker != SpeakerLabel.Candidate || string.IsNullOrWhiteSpace(turn.ConfirmedText))
                CancelCommitTimer(speaker);
            CommitPendingTurn(speaker);
            BeginBatchTurn(speaker);
            AppLogger.STT.Debug($"{speaker}: detector speech started");
        }
    }

    private void BeginBatchTurn(SpeakerLabel speaker)
    {
        if (speaker == SpeakerLabel.Interviewer)
        {
            _speakerTurnStartedAt ??= DateTime.UtcNow;
            return;
        }
        if (_candidateTurnStartedAt is not null) return;
        _candidateStartedDuringSystemAudio = _systemAudioEnabled &&
            DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        _candidateTurnStartedAt = DateTime.UtcNow;
    }

}
