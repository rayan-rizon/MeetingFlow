using System;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;
using NAudio.Wave;

namespace MeetingFlow.WinUI.Services;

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
            _loopback = new WasapiLoopbackCapture();
            _loopback.DataAvailable += OnDataAvailable;
            _loopback.RecordingStopped += OnRecordingStopped;
            _loopback.StartRecording();
            IsCapturing = true;
            AppLogger.Audio.Info($"System audio capture started (format: {_loopback.WaveFormat})");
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
        int channels = Math.Max(1, wf.Channels);
        int bytesPerSample = Math.Max(1, wf.BitsPerSample / 8);
        int frameBytes = bytesPerSample * channels;
        int frameCount = e.BytesRecorded / frameBytes;
        var mono = new float[frameCount];

        bool isFloat = wf.Encoding == WaveFormatEncoding.IeeeFloat;
        bool isPcm16 = wf.Encoding == WaveFormatEncoding.Pcm && wf.BitsPerSample == 16;
        bool isPcm32 = wf.Encoding == WaveFormatEncoding.Pcm && wf.BitsPerSample == 32;

        // Mix all channels down to mono, decoding per the negotiated sample format.
        // WASAPI loopback is usually 32-bit IEEE float, but can negotiate 16-bit PCM.
        for (int frame = 0; frame < frameCount; frame++)
        {
            float sum = 0;
            for (int ch = 0; ch < channels; ch++)
            {
                int offset = (frame * channels + ch) * bytesPerSample;
                if (offset + bytesPerSample > e.BytesRecorded) break;

                if (isFloat)
                    sum += BitConverter.ToSingle(e.Buffer, offset);
                else if (isPcm16)
                    sum += BitConverter.ToInt16(e.Buffer, offset) / 32768f;
                else if (isPcm32)
                    sum += BitConverter.ToInt32(e.Buffer, offset) / 2147483648f;
                else if (bytesPerSample == 4) // unknown 32-bit → assume float
                    sum += BitConverter.ToSingle(e.Buffer, offset);
            }
            mono[frame] = sum / channels;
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

        // Detach handlers and dispose the capture device so a subsequent Start
        // doesn't accumulate stale subscriptions on a reused object.
        if (_loopback is not null)
        {
            _loopback.DataAvailable -= OnDataAvailable;
            _loopback.RecordingStopped -= OnRecordingStopped;
            _loopback.Dispose();
            _loopback = null;
        }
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
