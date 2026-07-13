using System;
using System.Collections.Generic;
using CoreVad = uniffi.meeting_flow_core.VadProcessor;
using CoreVadEvent = uniffi.meeting_flow_core.VadEvent;

namespace MeetingFlow.WinUI.Services;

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

    // ── Rust core delegate (shared multi-feature detection logic) ──
    // The shared Rust VAD state machine. Detection logic lives here; this class
    // is a thin platform façade that maps types and keeps the public API.
    // Mirrors macOS 9c70b76e.
    private readonly CoreVad _core;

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
        int onsetMs = speechOnsetMs ?? AppConfig.VadSpeechOnsetMs;
        int hangoverMs = silenceHangoverMs ?? AppConfig.VadSilenceHangoverMs;
        _onsetChunks = RequiredChunksForMilliseconds(onsetMs, chunkDurationMs);
        _hangoverChunks = RequiredChunksForMilliseconds(hangoverMs, chunkDurationMs);

        // Config stays platform-owned; the core gets the resolved values.
        _core = new CoreVad(_energyThreshold, hangoverMs, onsetMs);
    }

    internal static int RequiredChunksForMilliseconds(int configuredMilliseconds, int chunkDurationMilliseconds)
    {
        if (chunkDurationMilliseconds <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(chunkDurationMilliseconds));
        }

        return Math.Max(
            1,
            (int)Math.Ceiling(configuredMilliseconds / (double)chunkDurationMilliseconds));
    }

    /// <summary>
    /// Process an audio chunk and return whether speech is detected.
    /// Call this for each audio chunk from the capture pipeline.
    ///
    /// Detection is delegated to the shared Rust core (multi-feature detector).
    /// Energy (RMS) is still computed natively for the result field, which the
    /// core does not expose. Mirrors macOS 9c70b76e. The native state-machine
    /// path is retained as <see cref="ProcessNative"/> for parity tests / fallback.
    /// </summary>
    /// <param name="samples">16kHz mono float32 audio samples.</param>
    public VADResult Process(float[] samples)
    {
        float energy = ComputeRMS(samples);
        var decision = _core.Process(new List<float>(samples));

        // Keep the façade's observable state in sync for IsSpeechActive /
        // LastSpeechTime consumers.
        _isSpeechActive = decision.isSpeech;
        if (decision.isSpeech)
            _lastSpeechTime = DateTime.UtcNow;

        var mapped = MapEvent(decision.@event, decision.isSpeech);
        return new VADResult(mapped, energy, decision.isSpeech);
    }

    /// <summary>
    /// Map the shared Rust VAD event to the app's 4-state <see cref="VADEvent"/>.
    /// The core only emits transition events (SpeechStarted / SpeechEnded); the
    /// steady states (SpeechContinuing / Silence) are derived from isSpeech.
    /// </summary>
    private static VADEvent MapEvent(CoreVadEvent? coreEvent, bool isSpeech)
    {
        return coreEvent switch
        {
            CoreVadEvent.SpeechStarted => VADEvent.SpeechStarted,
            CoreVadEvent.SpeechEnded => VADEvent.SpeechEnded,
            _ => isSpeech ? VADEvent.SpeechContinuing : VADEvent.Silence,
        };
    }

    /// <summary>
    /// Native (pre-Rust) energy-based state machine. Retained for WinUIParityTests
    /// comparison and as a fallback if the core is unavailable.
    /// </summary>
    private VADResult ProcessNative(float[] samples)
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

    /// <summary>Reset VAD state (new session). Delegates to the shared core
    /// (which keeps its learned adaptive noise floor across resets).</summary>
    public void Reset()
    {
        _core.Reset();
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
