using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsSpeechPipeline
{
    private sealed class PartialTranscriptionState
    {
        internal readonly object Gate = new();
        internal bool IsInFlight;
        internal bool HasQueuedRefresh;
        internal long TotalObservedSampleCount;
        internal long LastSubmittedTotalSampleCount;
        internal int Generation;
        internal int InFlightGeneration;
        internal int StreamingPartialRequestCount;

        internal void RecordSamples(AudioChunk chunk)
        {
            lock (Gate)
            {
                TotalObservedSampleCount += chunk.Samples.Length;
            }
        }

        internal void Reset()
        {
            lock (Gate)
            {
                Generation += 1;
                HasQueuedRefresh = false;
                TotalObservedSampleCount = 0;
                LastSubmittedTotalSampleCount = 0;
                StreamingPartialRequestCount = 0;
            }
        }
    }

    private readonly record struct PartialRequest(
        SpeakerLabel Speaker,
        float[] Audio,
        PartialTranscriptionState State,
        int Generation);
    private readonly record struct PartialWindowRequest(
        SpeakerLabel Speaker,
        double WindowSeconds);
    internal readonly record struct DraftLaneContext(
        bool UsesBatchNova,
        bool IsLocalDraftLaneAvailable);
    internal readonly record struct PartialWindowSelection(
        IReadOnlyList<float> Samples,
        int MaximumSamples);
    private readonly record struct PartialReservation(
        PartialTranscriptionState State,
        StreamingPartialPolicy Policy,
        int MinimumNewSamples);
    private readonly record struct PartialAudio(float[] Samples);
    private readonly record struct PartialText(string Value, SpeakerLabel Speaker);

    internal readonly record struct StreamingPartialPolicy(
        double MinimumAudioSeconds,
        double IntervalSeconds,
        double WindowSeconds,
        int? MaximumRequestsPerSegment);

    private void SchedulePartial(SpeakerLabel speaker)
    {
        PartialRequest? request = TryCreatePartialRequest(speaker);
        if (request is not { } pending) return;
        _ = Task.Run(() => RunPartialAsync(pending));
    }

    private PartialRequest? TryCreatePartialRequest(SpeakerLabel speaker)
    {
        var policy = ResolveStreamingPartialPolicy(new(
            UsesBatchNovaFor(speaker),
            _isLocalDraftLaneAvailable));
        float[] audio = SnapshotPartialBuffer(new(speaker, policy.WindowSeconds));
        if (audio.Length < policy.MinimumAudioSeconds * AppConfig.AudioSampleRate) return null;

        var state = PartialStateFor(speaker);
        int minNewSamples = (int)Math.Ceiling(policy.IntervalSeconds * AppConfig.AudioSampleRate);
        int? generation = ReservePartialRequest(new(state, policy, minNewSamples));
        return generation is { } value
            ? new PartialRequest(speaker, audio, state, value)
            : null;
    }

    private float[] SnapshotPartialBuffer(PartialWindowRequest request)
    {
        lock (_bufferLock)
        {
            var source = request.Speaker == SpeakerLabel.Candidate ? _micBuffer : _systemBuffer;
            int maximumSamples = (int)(request.WindowSeconds * AppConfig.AudioSampleRate);
            return SelectPartialWindow(new(source, maximumSamples));
        }
    }

    internal static StreamingPartialPolicy ResolveStreamingPartialPolicy(DraftLaneContext context)
    {
        if (context.UsesBatchNova && !context.IsLocalDraftLaneAvailable)
        {
            return new StreamingPartialPolicy(
                AppConfig.OnlineNovaPartialMinimumAudioSeconds,
                AppConfig.OnlineNovaPartialIntervalSeconds,
                AppConfig.OnlineNovaPartialWindowSeconds,
                AppConfig.OnlineNovaMaximumPartialRequestsPerSegment);
        }

        return new StreamingPartialPolicy(
            AppConfig.MinPartialAudioSeconds,
            AppConfig.StreamingInterval,
            AppConfig.MaxPartialAudioSeconds,
            null);
    }

    internal static float[] SelectPartialWindow(PartialWindowSelection selection)
    {
        if (selection.MaximumSamples <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(selection.MaximumSamples));
        }
        int count = Math.Min(selection.Samples.Count, selection.MaximumSamples);
        var result = new float[count];
        int start = selection.Samples.Count - count;
        for (int index = 0; index < count; index++)
        {
            result[index] = selection.Samples[start + index];
        }
        return result;
    }

    private static int? ReservePartialRequest(PartialReservation request)
    {
        PartialTranscriptionState state = request.State;
        lock (state.Gate)
        {
            if (request.Policy.MaximumRequestsPerSegment is { } maximum &&
                state.StreamingPartialRequestCount >= maximum)
            {
                return null;
            }

            long observedSampleCount = state.TotalObservedSampleCount;
            long newSamples = Math.Max(0, observedSampleCount - state.LastSubmittedTotalSampleCount);
            if (state.LastSubmittedTotalSampleCount > 0 &&
                newSamples < request.MinimumNewSamples)
            {
                return null;
            }

            if (state.IsInFlight)
            {
                state.HasQueuedRefresh = true;
                return null;
            }

            state.IsInFlight = true;
            state.HasQueuedRefresh = false;
            state.LastSubmittedTotalSampleCount = observedSampleCount;
            state.StreamingPartialRequestCount += 1;
            state.InFlightGeneration = state.Generation;
            return state.Generation;
        }
    }

    private static bool IsStalePartial(PartialTranscriptionState state, int generation)
    {
        lock (state.Gate)
        {
            return state.Generation != generation;
        }
    }

    private async Task RunPartialAsync(PartialRequest request)
    {
        try
        {
            await PublishPartialAsync(request);
        }
        finally
        {
            bool shouldRefresh;
            lock (request.State.Gate)
            {
                if (request.State.InFlightGeneration == request.Generation)
                {
                    request.State.IsInFlight = false;
                }

                shouldRefresh = request.State.HasQueuedRefresh;
                request.State.HasQueuedRefresh = false;
            }

            if (shouldRefresh && IsListening)
            {
                SchedulePartial(request.Speaker);
            }
        }
    }

    private async Task PublishPartialAsync(PartialRequest request)
    {
        try
        {
            string text = await TranscribePartialTextAsync(request.Speaker, new(request.Audio));
            if (string.IsNullOrWhiteSpace(text) ||
                IsStalePartial(request.State, request.Generation)) return;

            string stableDraft = DraftFor(request.Speaker).Ingest(text);
            if (string.IsNullOrWhiteSpace(stableDraft)) return;

            string confirmed = TurnFor(request.Speaker).ConfirmedText;
            string displayText = string.IsNullOrWhiteSpace(confirmed)
                ? stableDraft
                : $"{confirmed} {stableDraft}";
            if (!AcceptPartial(new(displayText, request.Speaker))) return;

            EventBus.Shared.PublishPartialTranscription(new PartialTranscriptionEvent(
                displayText,
                request.Speaker,
                true));
        }
        catch (Exception ex)
        {
            AppLogger.STT.Debug($"Partial transcription skipped: {ex.Message}");
        }
    }

    private async Task<string> TranscribePartialTextAsync(SpeakerLabel speaker, PartialAudio audio)
    {
        if (UsesBatchNovaFor(speaker))
        {
            return await TranscribeNovaPartialAsync(audio);
        }

        try
        {
            var local = await _whisper.TranscribeAsync(audio.Samples);
            var reconciled = await ReconcileLanguageAsync((local.Text, local.Confidence, WhisperService.GetCurrentLanguageCode()),
                audio.Samples, isFinal: false, pinnedLocal: true);
            return reconciled.Text;
        }
        catch (Exception ex) when (UsesCloudTranscriptionFor(speaker))
        {
            // Same contract as macOS: a failed native draft lane falls through
            // to bounded paid Nova partials for the remainder of the segment.
            _isLocalDraftLaneAvailable = false;
            AppLogger.STT.Warning(
                $"Local draft lane unavailable; using bounded Nova partials: {ex.Message}");
            return await TranscribeNovaPartialAsync(audio);
        }
    }

    private async Task<string> TranscribeNovaPartialAsync(PartialAudio audio)
    {
        double duration = audio.Samples.Length / (double)AppConfig.AudioSampleRate;
        if (!ShouldRequestCloudTranscription(
            duration,
            ComputeRms(audio.Samples),
            isFinal: false))
        {
            return string.Empty;
        }

        var cloud = await _cloudTranscription.TranscribeAsync(audio.Samples);
        var reconciled = await ReconcileLanguageAsync(cloud, audio.Samples, isFinal: false, pinnedLocal: false);
        return reconciled.Text;
    }

    private bool AcceptPartial(PartialText partial)
    {
        if (partial.Speaker == SpeakerLabel.Candidate)
        {
            return AcceptCandidatePartial(partial);
        }

        if (partial.Value == _lastSpeakerPartial) return false;
        _lastSpeakerPartial = partial.Value;
        return true;
    }

    private TranscriptDraftStabilizer DraftFor(SpeakerLabel speaker) =>
        speaker == SpeakerLabel.Candidate ? _candidateDraft : _speakerDraft;

    private bool AcceptCandidatePartial(PartialText partial)
    {
        if (partial.Value == _lastCandidatePartial || ShouldSuppressCandidatePartial()) return false;
        _lastCandidatePartial = partial.Value;
        return true;
    }

    private bool ShouldSuppressCandidatePartial()
    {
        if (!_systemAudioEnabled) return false;

        bool awaitingSpeakerText = _isSpeakerSpeechActive && string.IsNullOrEmpty(_lastSpeakerPartial);
        bool systemSpeechRecent = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        if (!awaitingSpeakerText && !systemSpeechRecent) return false;

        float micRms = ComputeRms(SnapshotBuffer(SpeakerLabel.Candidate));
        return !IsMicDominantForSpeakerPriority(micRms, _systemAudioLevel);
    }

}
