using System;
using System.Threading;
using System.Threading.Tasks;
using NAudio.Wave;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Captures microphone audio using NAudio (WaveInEvent → WASAPI fallback).
/// Delivers 16kHz mono float32 chunks to the STT pipeline.
/// Mirrors AudioCaptureService.swift (AVAudioEngine, 16kHz) on macOS.
///
/// Changes from original:
/// - Chunk duration matches AppConfig.AudioChunkDuration (300ms) instead of 100ms
/// - Exposes AudioLevel event for UI meters
/// - Uses AppConfig constants instead of hardcoded values
/// </summary>
public sealed class AudioCaptureService : IDisposable
{
    /// <summary>Raw float32 audio chunk from microphone.</summary>
    public event Action<AudioChunk>? OnAudioChunk;
    public event Action<string>? OnError;

    private IWaveIn? _capture;
    private BufferedWaveProvider? _buffer;
    private CancellationTokenSource? _cts;

    private static readonly int SampleRate = AppConfig.AudioSampleRate;
    private static readonly int ChunkMs = (int)(AppConfig.AudioChunkDuration * 1000); // 300ms

    public bool IsCapturing { get; private set; }

    /// <summary>Latest RMS energy level (for UI meters).</summary>
    public float CurrentLevel { get; private set; }

    // ── Public API ──────────────────────────────────────────

    /// <summary>Start capturing from the default microphone.</summary>
    public Task StartAsync()
    {
        if (IsCapturing) return Task.CompletedTask;

        try
        {
            if (WaveIn.DeviceCount == 0)
            {
                throw new InvalidOperationException("No recording devices (microphones) found on this system.");
            }

            var waveIn = new WaveInEvent
            {
                DeviceNumber = 0, // Default to first device
                WaveFormat = new WaveFormat(SampleRate, 16, 1), // 16kHz mono 16-bit
                BufferMilliseconds = ChunkMs
            };

            _buffer = new BufferedWaveProvider(waveIn.WaveFormat)
            {
                DiscardOnBufferOverflow = true
            };

            waveIn.DataAvailable += OnDataAvailable;
            waveIn.RecordingStopped += OnRecordingStopped;
            waveIn.StartRecording();

            _capture = waveIn;
            _cts = new CancellationTokenSource();
            _ = DeliverChunksAsync(_cts.Token);

            IsCapturing = true;
            AppLogger.Audio.Info("Microphone capture started");
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Error("Microphone start failed", ex);
            OnError?.Invoke($"Microphone start failed: {ex.Message}");
            throw; // Re-throw so upstream can handle UI state changes
        }

        return Task.CompletedTask;
    }

    /// <summary>Stop microphone capture.</summary>
    public void Stop()
    {
        if (!IsCapturing) return;
        _cts?.Cancel();
        _capture?.StopRecording();
        IsCapturing = false;
        AppLogger.Audio.Info("Microphone capture stopped");
    }

    // ── Private Helpers ─────────────────────────────────────

    private void OnDataAvailable(object? sender, WaveInEventArgs e)
    {
        _buffer?.AddSamples(e.Buffer, 0, e.BytesRecorded);
    }

    private void OnRecordingStopped(object? sender, StoppedEventArgs e)
    {
        if (e.Exception is not null)
        {
            AppLogger.Audio.Error("Mic recording stopped unexpectedly", e.Exception);
            OnError?.Invoke($"Recording stopped unexpectedly: {e.Exception.Message}");
        }
        IsCapturing = false;
    }

    /// <summary>Reads from the shared buffer and delivers float32 chunks with RMS energy.</summary>
    private async Task DeliverChunksAsync(CancellationToken ct)
    {
        int bytesPerChunk = SampleRate * 1 * 2 * ChunkMs / 1000; // 16-bit = 2 bytes/sample
        var pcmBytes = new byte[bytesPerChunk];

        while (!ct.IsCancellationRequested)
        {
            try
            {
                await Task.Delay(ChunkMs, ct).ConfigureAwait(false);
            }
            catch (OperationCanceledException) { break; }

            if (_buffer is null || _buffer.BufferedBytes < bytesPerChunk) continue;

            int read = _buffer.Read(pcmBytes, 0, bytesPerChunk);
            if (read <= 0) continue;

            var samples = PcmToFloat32(pcmBytes, read);
            float rms = VADProcessor.ComputeRMS(samples);
            CurrentLevel = rms;

            OnAudioChunk?.Invoke(new AudioChunk(samples, rms, SpeakerLabel.Candidate));
        }
    }

    /// <summary>Convert 16-bit little-endian PCM to normalized float32 [-1, 1].</summary>
    private static float[] PcmToFloat32(byte[] pcm, int length)
    {
        int count = length / 2;
        var samples = new float[count];
        for (int i = 0; i < count; i++)
        {
            short s = (short)(pcm[i * 2] | (pcm[i * 2 + 1] << 8));
            samples[i] = s / 32768f;
        }
        return samples;
    }

    public void Dispose()
    {
        Stop();
        _capture?.Dispose();
        _cts?.Dispose();
    }
}

/// <summary>
/// A chunk of audio with pre-computed metadata.
/// </summary>
public readonly record struct AudioChunk(
    float[] Samples,
    float RMSEnergy,
    SpeakerLabel Speaker);
