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
        /// <summary>The newest raw hypothesis for the segment in progress.</summary>
        internal string LastHypothesis = string.Empty;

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
                LastHypothesis = string.Empty;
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

    /// <summary>
    /// Which lane transcribes a *draft*. Must agree with
    /// <see cref="ResolveStreamingPartialPolicy"/>: that method hands back the metered
    /// Nova policy on exactly this condition, so if the two disagree the speaker gets the
    /// unmetered 0.3 s cadence applied to a lane that is capped at four requests per
    /// segment — the live transcript then freezes mid-question until the turn ends.
    /// </summary>
    internal static bool ShouldDraftWithNova(DraftLaneContext context) =>
        context.UsesBatchNova && !context.IsLocalDraftLaneAvailable;

    internal static StreamingPartialPolicy ResolveStreamingPartialPolicy(DraftLaneContext context)
    {
        if (ShouldDraftWithNova(context))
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
            var started = DateTime.UtcNow;
            string text = await TranscribePartialTextAsync(request.Speaker, new(request.Audio));
            double elapsedMs = (DateTime.UtcNow - started).TotalMilliseconds;
            if (string.IsNullOrWhiteSpace(text))
            {
                AppLogger.STT.Debug(
                    $"Partial dropped ({request.Speaker}): no text after {elapsedMs:F0} ms");
                return;
            }
            lock (request.State.Gate)
            {
                if (request.State.Generation != request.Generation)
                {
                    AppLogger.STT.Debug($"Partial dropped ({request.Speaker}): stale generation");
                    return;
                }
                request.State.LastHypothesis = text;
            }

            string stableDraft = DraftFor(request.Speaker).Ingest(text);
            if (string.IsNullOrWhiteSpace(stableDraft))
            {
                // The stabilizer withholds text until consecutive hypotheses agree. If this is
                // the only line that ever appears, the draft lane is running but consensus never
                // settles — which looks identical, from the UI, to partials not running at all.
                AppLogger.STT.Debug(
                    $"Partial withheld ({request.Speaker}): draft unstable, " +
                    $"{text.Length} chars in {elapsedMs:F0} ms");
                return;
            }

            string displayText = LiveTextPrefix(request.Speaker) + stableDraft;
            if (!AcceptPartial(new(displayText, request.Speaker))) return;

            // Success is logged as well as failure. Without this the log could not distinguish
            // "partials never ran" from "partials ran and produced nothing", which is exactly
            // the ambiguity that makes a not-streaming report hard to diagnose.
            AppLogger.STT.Debug(
                $"Partial published ({request.Speaker}, {displayText.Length} chars, {elapsedMs:F0} ms)");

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
        // Nova is the *batch* lane: it transcribes the final turn. Drafts belong to the local
        // lane while it works, which is what ResolveStreamingPartialPolicy already assumes when
        // it hands back the unmetered 0.3 s policy. Sending every draft to Nova instead capped
        // the speaker at OnlineNovaMaximumPartialRequestsPerSegment (4) partials per segment, so
        // a long uninterrupted question froze its live text after a few seconds and did not move
        // again until the turn ended — and it billed cloud credits for each of those drafts.
        if (ShouldDraftWithNova(new(UsesBatchNovaFor(speaker), _isLocalDraftLaneAvailable)))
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
        bool hasWords = !string.IsNullOrWhiteSpace(partial.Value);
        if (hasWords) _lastSpeakerTextAt = DateTime.UtcNow;
        SpeakerLaneActivity.SetNewWords(hasWords);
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
        // Nothing but their echo, whether or not their lane has delivered these words.
        if (CandidateTurnLooksLikeEchoOnly()) return true;

        bool awaitingSpeakerText = _isSpeakerSpeechActive && string.IsNullOrEmpty(_lastSpeakerPartial);
        bool systemSpeechRecent = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        if (!awaitingSpeakerText && !systemSpeechRecent) return false;
        // Echo can only begin while the speaker is audible; hiding a reply that
        // began after they stopped blanked the candidate's own live line.
        if (!CandidateCouldBeBleed(systemSpeechRecent)) return false;

        float micRms = ComputeRms(SnapshotBuffer(SpeakerLabel.Candidate));
        return !IsMicDominantForSpeakerPriority(micRms, _systemAudioLevel);
    }

}
