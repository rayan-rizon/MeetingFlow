using System;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Energy-based Voice Activity Detection (VAD) processor.
/// Port of VADProcessor.swift (macOS).
///
/// Determines whether an audio chunk contains speech based on:
/// - Signal energy (RMS standard deviation)
/// - Speech onset: requires consecutive energetic chunks before declaring speech
/// - Silence hangover: maintains speech state briefly during pauses
///
/// Used by the STT pipeline to avoid sending silence/noise to Whisper.
/// </summary>
public sealed class VADProcessor
{
    // ── State ─────────────────────────────────────────────────
    private bool _isSpeechActive;
    private int _consecutiveSpeechChunks;
    private int _consecutiveSilenceChunks;
    private DateTime _lastSpeechTime = DateTime.MinValue;

    // ── Thresholds (from AppConfig) ───────────────────────────
    private readonly float _energyThreshold;
    private readonly int _onsetChunks;    // How many energetic chunks to start
    private readonly int _hangoverChunks; // How many silent chunks before stopping

    /// <summary>Whether speech is currently detected.</summary>
    public bool IsSpeechActive => _isSpeechActive;

    /// <summary>Time of last detected speech.</summary>
    public DateTime LastSpeechTime => _lastSpeechTime;

    public VADProcessor(
        float? energyThreshold = null,
        int? speechOnsetMs = null,
        int? silenceHangoverMs = null)
    {
        _energyThreshold = energyThreshold ?? AppConfig.VadThreshold;

        // Convert ms to chunk counts.
        // At 0.3s (300ms) chunk duration:
        //   onsetMs=100  → max(1, 100/300) = 1 chunk
        //   hangoverMs=1200 → 1200/300 = 4 chunks
        int chunkDurationMs = (int)(AppConfig.AudioChunkDuration * 1000);
        _onsetChunks = Math.Max(1, (speechOnsetMs ?? AppConfig.VadSpeechOnsetMs) / chunkDurationMs);
        _hangoverChunks = Math.Max(1, (silenceHangoverMs ?? AppConfig.VadSilenceHangoverMs) / chunkDurationMs);
    }

    /// <summary>
    /// Process an audio chunk and return whether speech is detected.
    /// Call this for each audio chunk from the capture pipeline.
    /// </summary>
    /// <param name="samples">16kHz mono float32 audio samples.</param>
    /// <returns>
    /// A result indicating the current VAD state and energy level.
    /// </returns>
    public VADResult Process(float[] samples)
    {
        float energy = ComputeRMS(samples);
        bool isEnergetic = energy > _energyThreshold;

        if (isEnergetic)
        {
            _consecutiveSpeechChunks++;
            _consecutiveSilenceChunks = 0;
            _lastSpeechTime = DateTime.UtcNow;

            if (!_isSpeechActive && _consecutiveSpeechChunks >= _onsetChunks)
            {
                _isSpeechActive = true;
                return new VADResult(VADEvent.SpeechStarted, energy, true);
            }
        }
        else
        {
            _consecutiveSilenceChunks++;
            _consecutiveSpeechChunks = 0;

            if (_isSpeechActive && _consecutiveSilenceChunks >= _hangoverChunks)
            {
                _isSpeechActive = false;
                return new VADResult(VADEvent.SpeechEnded, energy, false);
            }
        }

        return new VADResult(
            _isSpeechActive ? VADEvent.SpeechContinuing : VADEvent.Silence,
            energy,
            _isSpeechActive);
    }

    /// <summary>Reset VAD state (new session).</summary>
    public void Reset()
    {
        _isSpeechActive = false;
        _consecutiveSpeechChunks = 0;
        _consecutiveSilenceChunks = 0;
        _lastSpeechTime = DateTime.MinValue;
    }

    // ── Helpers ───────────────────────────────────────────────

    /// <summary>
    /// Compute Root Mean Square (RMS) energy of an audio buffer.
    /// Matches the macOS implementation which uses standard deviation.
    /// </summary>
    public static float ComputeRMS(float[] samples)
    {
        if (samples.Length == 0) return 0f;

        double sum = 0;
        for (int i = 0; i < samples.Length; i++)
        {
            sum += (double)samples[i] * samples[i];
        }
        return (float)Math.Sqrt(sum / samples.Length);
    }

    /// <summary>
    /// Compute RMS for a span (avoids array allocation for sub-segments).
    /// </summary>
    public static float ComputeRMS(ReadOnlySpan<float> samples)
    {
        if (samples.Length == 0) return 0f;

        double sum = 0;
        for (int i = 0; i < samples.Length; i++)
        {
            sum += (double)samples[i] * samples[i];
        }
        return (float)Math.Sqrt(sum / samples.Length);
    }
}

/// <summary>VAD processing result.</summary>
public readonly record struct VADResult(VADEvent Event, float Energy, bool IsSpeech);

/// <summary>VAD state transitions.</summary>
public enum VADEvent
{
    /// No speech detected.
    Silence,
    /// Speech just started (onset threshold crossed).
    SpeechStarted,
    /// Speech is ongoing.
    SpeechContinuing,
    /// Speech just ended (silence hangover expired).
    SpeechEnded
}
