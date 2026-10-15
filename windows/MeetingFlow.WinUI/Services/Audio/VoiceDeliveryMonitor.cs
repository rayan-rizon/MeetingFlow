using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

public enum VoiceDeliveryState
{
    Good,
    TooFast,
    Monotone,
}

/// <summary>
/// The "speaking metronome": tells the candidate to slow down or vary their tone
/// while they speak (macOS <c>STTService+SilenceAndDelivery</c>). The setting and
/// the indicator existed on Windows, but nothing ever fed them, so enabling
/// "Speaking Metronome" did nothing.
///
/// Pace comes from the live draft text against elapsed speaking time
/// (<see cref="SpeechPaceTracker"/>); monotone comes from the variance of the
/// microphone's zero-crossing rate over the last few seconds.
/// </summary>
internal sealed class VoiceDeliveryMonitor
{
    /// <summary>The pitch window needs this many readings before a tone verdict.</summary>
    private const int MinimumPitchReadings = 10;

    private readonly SpeechPaceTracker _pace = new();
    private readonly List<float> _pitchHistory = [];
    private DateTime? _turnStartedAt;

    /// <summary>
    /// macOS receives one pitch reading per ~4096-frame tap buffer (~85 ms); the
    /// analysis window is that many readings, not seconds of samples.
    /// </summary>
    internal static int PitchWindowReadings => (int)(AppConfig.MetronomeAnalysisWindow / AppConfig.AudioChunkDuration);

    /// <summary>Samples (16 kHz) per pitch reading, matching macOS's ~85 ms cadence.</summary>
    internal const int PitchBlockSamples = 1365;

    public VoiceDeliveryState State { get; private set; } = VoiceDeliveryState.Good;
    public double WordsPerMinute { get; private set; }

    /// <summary>Zero crossings per sample over a block (macOS AudioCaptureService).</summary>
    internal static float ZeroCrossingRate(ReadOnlySpan<float> samples)
    {
        if (samples.Length < 2) return 0;
        int crossings = 0;
        for (int i = 1; i < samples.Length; i++)
        {
            if ((samples[i - 1] >= 0 && samples[i] < 0) || (samples[i - 1] < 0 && samples[i] >= 0)) crossings++;
        }
        return (float)crossings / samples.Length;
    }

    /// <summary>Feed the speech-bearing microphone audio; one pitch reading per block.</summary>
    public static IEnumerable<float> PitchReadings(float[] samples)
    {
        for (int offset = 0; offset < samples.Length; offset += PitchBlockSamples)
        {
            int length = Math.Min(PitchBlockSamples, samples.Length - offset);
            if (length < 2) yield break;
            yield return ZeroCrossingRate(samples.AsSpan(offset, length));
        }
    }

    public void RecordPitch(float pitch, DateTime now)
    {
        _pitchHistory.Add(pitch);
        if (_pitchHistory.Count > PitchWindowReadings) _pitchHistory.RemoveAt(0);
        Update(now);
    }

    /// <summary>
    /// A live draft of the candidate's current turn. Drafts are cumulative from the
    /// start of the turn, so pace is measured over a recent window of them.
    /// </summary>
    public void RecordDraft(string text, DateTime now)
    {
        _turnStartedAt ??= now;
        WordsPerMinute = _pace.RecordCumulative(text, (now - _turnStartedAt.Value).TotalSeconds, now).WordsPerMinute;
        Update(now);
    }

    /// <summary>Re-evaluate from audio ticks so a stalled recognizer cannot leave a stale warning up.</summary>
    public void Refresh(DateTime now) => Update(now);

    /// <summary>The candidate stopped talking: keep the baseline, require a fresh sample next time.</summary>
    public void Suspend()
    {
        _pace.ClearFeedback();
        _pitchHistory.Clear();
        WordsPerMinute = 0;
        State = VoiceDeliveryState.Good;
    }

    /// <summary>A turn ended or the session changed.</summary>
    public void Reset()
    {
        _pace.Reset();
        _pitchHistory.Clear();
        _turnStartedAt = null;
        WordsPerMinute = 0;
        State = VoiceDeliveryState.Good;
    }

    private void Update(DateTime now)
    {
        var pace = _pace.CurrentAt(now);
        WordsPerMinute = pace.WordsPerMinute;
        if (pace.IsTooFast)
        {
            State = VoiceDeliveryState.TooFast;
            return;
        }

        if (_pitchHistory.Count >= MinimumPitchReadings)
        {
            float mean = _pitchHistory.Average();
            float variance = _pitchHistory.Sum(value => (value - mean) * (value - mean)) / _pitchHistory.Count;
            if (MathF.Sqrt(variance) < AppConfig.MetronomeMonotoneThreshold)
            {
                State = VoiceDeliveryState.Monotone;
                return;
            }
        }

        State = VoiceDeliveryState.Good;
    }
}
