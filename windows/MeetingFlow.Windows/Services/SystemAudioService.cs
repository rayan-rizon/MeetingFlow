using System;
using System.Threading.Tasks;
using NAudio.Wave;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Captures system audio (loopback — what plays through the speakers).
/// Uses WasapiLoopbackCapture via NAudio.
/// Mirrors SystemAudioCaptureService.swift (ScreenCaptureKit) on macOS.
///
/// Note: Requires the NAudio.Wasapi package for WasapiLoopbackCapture.
/// If unavailable at runtime, falls back gracefully.
/// </summary>
public sealed class SystemAudioService : IDisposable
{
    /// <summary>System audio chunk with pre-computed RMS and speaker label.</summary>
    public event Action<AudioChunk>? OnAudioChunk;
    public event Action<string>? OnError;

    private IWaveIn? _loopback;

    public bool IsCapturing { get; private set; }

    /// <summary>Latest RMS energy level of system audio.</summary>
    public float CurrentLevel { get; private set; }

    // ── Public API ──────────────────────────────────────────

    /// <summary>Start capturing system audio (loopback).</summary>
    public Task StartAsync()
    {
        if (IsCapturing) return Task.CompletedTask;

        try
        {
            // Dynamically create WasapiLoopbackCapture to avoid hard compile dependency
            var loopbackType = Type.GetType("NAudio.Wave.WasapiLoopbackCapture, NAudio.Wasapi");
            if (loopbackType is null)
            {
                AppLogger.Audio.Warning("WasapiLoopbackCapture unavailable — system audio disabled");
                OnError?.Invoke("WasapiLoopbackCapture unavailable — system audio capture disabled");
                return Task.CompletedTask;
            }

            _loopback = (IWaveIn?)Activator.CreateInstance(loopbackType);
            if (_loopback is null)
            {
                AppLogger.Audio.Error("Failed to create WasapiLoopbackCapture");
                OnError?.Invoke("Failed to create WasapiLoopbackCapture");
                return Task.CompletedTask;
            }

            _loopback.DataAvailable += OnDataAvailable;
            _loopback.RecordingStopped += OnRecordingStopped;
            _loopback.StartRecording();
            IsCapturing = true;
            AppLogger.Audio.Info("System audio capture started");
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Error("System audio capture failed to start", ex);
            OnError?.Invoke($"System audio capture failed to start: {ex.Message}");
        }

        return Task.CompletedTask;
    }

    /// <summary>Stop system audio capture.</summary>
    public void Stop()
    {
        if (!IsCapturing) return;
        _loopback?.StopRecording();
        IsCapturing = false;
        AppLogger.Audio.Info("System audio capture stopped");
    }

    // ── Private Helpers ─────────────────────────────────────

    private void OnDataAvailable(object? sender, WaveInEventArgs e)
    {
        if (e.BytesRecorded == 0 || _loopback is null) return;

        var wf = _loopback.WaveFormat;
        int channels = wf.Channels;
        int bytesPerSample = wf.BitsPerSample / 8;
        int sampleCount = e.BytesRecorded / bytesPerSample;
        int monoCount = sampleCount / channels;
        var mono = new float[monoCount];

        // Convert stereo/multi-channel 32-bit float to mono float
        for (int i = 0; i < sampleCount; i += channels)
        {
            float sum = 0;
            for (int ch = 0; ch < channels; ch++)
            {
                int offset = (i + ch) * bytesPerSample;
                if (offset + 4 <= e.BytesRecorded)
                    sum += BitConverter.ToSingle(e.Buffer, offset);
            }
            int monoIndex = i / channels;
            if (monoIndex < monoCount)
                mono[monoIndex] = sum / channels;
        }

        // Resample to 16kHz if needed (WASAPI loopback is usually 48kHz)
        float[] resampled;
        if (wf.SampleRate != AppConfig.AudioSampleRate)
        {
            resampled = Resample(mono, wf.SampleRate, AppConfig.AudioSampleRate);
        }
        else
        {
            resampled = mono;
        }

        float rms = VADProcessor.ComputeRMS(resampled);
        CurrentLevel = rms;

        OnAudioChunk?.Invoke(new AudioChunk(resampled, rms, SpeakerLabel.Interviewer));
    }

    private void OnRecordingStopped(object? sender, StoppedEventArgs e)
    {
        if (e.Exception is not null)
        {
            AppLogger.Audio.Error("System audio capture stopped", e.Exception);
            OnError?.Invoke($"System audio capture stopped: {e.Exception.Message}");
        }
        IsCapturing = false;
    }

    /// <summary>Simple linear resampling from one sample rate to another.</summary>
    private static float[] Resample(float[] input, int fromRate, int toRate)
    {
        double ratio = (double)toRate / fromRate;
        int outputLength = (int)(input.Length * ratio);
        var output = new float[outputLength];

        for (int i = 0; i < outputLength; i++)
        {
            double srcIndex = i / ratio;
            int idx = (int)srcIndex;
            double frac = srcIndex - idx;

            if (idx + 1 < input.Length)
                output[i] = (float)(input[idx] * (1 - frac) + input[idx + 1] * frac);
            else if (idx < input.Length)
                output[i] = input[idx];
        }

        return output;
    }

    public void Dispose()
    {
        Stop();
        _loopback?.Dispose();
    }
}
