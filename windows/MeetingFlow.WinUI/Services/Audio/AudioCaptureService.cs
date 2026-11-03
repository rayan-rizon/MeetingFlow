using System;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;
using NAudio.CoreAudioApi;
using NAudio.Dmo;
using NAudio.Wave;

namespace MeetingFlow.WinUI.Services;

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
    private readonly SemaphoreSlim _bufferSignal = new(0, int.MaxValue);

    private static readonly int SampleRate = AppConfig.AudioSampleRate;
    private static readonly int ChunkMs = (int)(AppConfig.AudioChunkDuration * 1000); // 300ms

    public bool IsCapturing { get; private set; }

    public AudioCaptureService()
    {
        // A microphone picked in Settings mid-meeting is reopened at once (macOS
        // pickedMicrophoneChanged).
        AppPreferences.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName != nameof(AppPreferences.PickedMicrophoneId) || !IsCapturing) return;
            AppLogger.Audio.Info("Picked microphone changed; reopening capture");
            Stop();
            try { _ = StartAsync(); }
            catch (Exception ex) { AppLogger.Audio.Warning($"Reopening the microphone failed: {ex.Message}"); }
        };
    }

    /// <summary>Latest RMS energy level (for UI meters).</summary>
    public float CurrentLevel { get; private set; }

    // ── Public API ──────────────────────────────────────────

    /// <summary>Start capturing from the default microphone.</summary>
    public Task StartAsync()
    {
        if (IsCapturing) return Task.CompletedTask;

        IWaveIn? capture = null;
        try
        {
            try
            {
                // A Bluetooth headset's mic would drop its playback into call mode.
                using (var enumerator = new MMDeviceEnumerator())
                {
                    var preferred = MicrophoneRouting.PreferredCaptureDevice(enumerator);
                    capture = preferred is null ? new WasapiCapture() : new WasapiCapture(preferred);
                }
                AppLogger.Audio.Info($"Using WASAPI microphone capture (format: {capture.WaveFormat})");
            }
            catch (Exception wasapiException) when (WaveIn.DeviceCount > 0)
            {
                AppLogger.Audio.Warning($"WASAPI microphone unavailable, falling back to WaveIn: {wasapiException.Message}");
                capture = new WaveInEvent
                {
                    DeviceNumber = 0,
                    WaveFormat = new WaveFormat(SampleRate, 16, 1),
                    BufferMilliseconds = ChunkMs
                };
            }

            _buffer = new BufferedWaveProvider(capture.WaveFormat)
            {
                DiscardOnBufferOverflow = true
            };

            capture.DataAvailable += OnDataAvailable;
            capture.RecordingStopped += OnRecordingStopped;
            capture.StartRecording();

            _capture = capture;
            _cts = new CancellationTokenSource();
            _ = DeliverChunksAsync(_cts.Token);

            IsCapturing = true;
            AppLogger.Audio.Info("Microphone capture started");
        }
        catch (Exception ex)
        {
            if (capture is not null)
            {
                capture.DataAvailable -= OnDataAvailable;
                capture.RecordingStopped -= OnRecordingStopped;
                capture.Dispose();
            }
            _buffer = null;
            AppLogger.Audio.Error("Microphone start failed", ex);
            OnError?.Invoke($"Microphone start failed: {ex.Message}");
            throw; // Re-throw so upstream can handle UI state changes
        }

        return Task.CompletedTask;
    }

    /// <summary>Stop microphone capture.</summary>
    public void Stop()
    {
        var capture = _capture;
        _capture = null;
        IsCapturing = false;

        // DeliverChunksAsync owns the token for its full lifetime. Cancelling
        // wakes the wait; disposing it here can race its cancellation callback.
        _cts?.Cancel();
        _bufferSignal.Release();
        _cts = null;

        if (capture is not null)
        {
            capture.DataAvailable -= OnDataAvailable;
            capture.RecordingStopped -= OnRecordingStopped;
            try { capture.StopRecording(); }
            catch (Exception ex) { AppLogger.Audio.Warning($"Microphone stop warning: {ex.Message}"); }
            capture.Dispose();
        }

        _buffer = null;
        AppLogger.Audio.Info("Microphone capture stopped");
    }

    // ── Private Helpers ─────────────────────────────────────

    private long _lastCaptureEndMs;

    private void OnDataAvailable(object? sender, WaveInEventArgs e)
    {
        Interlocked.Exchange(ref _lastCaptureEndMs, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
        _buffer?.AddSamples(e.Buffer, 0, e.BytesRecorded);
        _bufferSignal.Release();
    }

    private void OnRecordingStopped(object? sender, StoppedEventArgs e)
    {
        if (e.Exception is not null)
        {
            AppLogger.Audio.Error("Mic recording stopped unexpectedly", e.Exception);
            OnError?.Invoke("Microphone recording stopped. Reconnect your microphone and check Windows microphone access, then retry.");
        }
        IsCapturing = false;
    }

    /// <summary>Reads from the shared buffer and delivers float32 chunks with RMS energy.</summary>
    private async Task DeliverChunksAsync(CancellationToken ct)
    {
        var waveFormat = _buffer?.WaveFormat;
        if (waveFormat is null)
        {
            return;
        }

        int bytesPerChunk = waveFormat.AverageBytesPerSecond * ChunkMs / 1000;
        bytesPerChunk -= bytesPerChunk % Math.Max(1, waveFormat.BlockAlign);
        var pcmBytes = new byte[bytesPerChunk];

        while (!ct.IsCancellationRequested)
        {
            try
            {
                await _bufferSignal.WaitAsync(ct).ConfigureAwait(false);
            }
            catch (OperationCanceledException) { break; }

            while (_buffer is not null && _buffer.BufferedBytes >= bytesPerChunk)
            {
                int read = _buffer.Read(pcmBytes, 0, bytesPerChunk);
                if (read <= 0) break;
                var samples = ConvertCapturedAudioTo16kMono(pcmBytes, read, waveFormat);
                float rms = VADProcessor.ComputeRMS(samples);
                CurrentLevel = rms;
                long pendingSamples = (long)(_buffer?.BufferedBytes ?? 0) * 16000 / waveFormat.AverageBytesPerSecond;
                var end = AudioCaptureTiming.EndMilliseconds(Interlocked.Read(ref _lastCaptureEndMs), (int)pendingSamples, 0);
                OnAudioChunk?.Invoke(new AudioChunk(samples, rms, SpeakerLabel.Candidate, end));
            }
        }
    }

    internal static float[] ConvertCapturedAudioTo16kMono(byte[] audio, int length, WaveFormat format)
    {
        int channels = Math.Max(1, format.Channels);
        int bytesPerSample = Math.Max(1, format.BitsPerSample / 8);
        int frameBytes = bytesPerSample * channels;
        int frameCount = length / frameBytes;
        var mono = new float[frameCount];

        bool isExtensibleFloat = format is WaveFormatExtensible extensible &&
                                 extensible.SubFormat == AudioMediaSubtypes.MEDIASUBTYPE_IEEE_FLOAT;
        bool isFloat = format.Encoding == WaveFormatEncoding.IeeeFloat || isExtensibleFloat;
        bool isPcm = format.Encoding == WaveFormatEncoding.Pcm ||
                     (format is WaveFormatExtensible pcmExtensible &&
                      pcmExtensible.SubFormat == AudioMediaSubtypes.MEDIASUBTYPE_PCM);

        for (int frame = 0; frame < frameCount; frame++)
        {
            float sum = 0f;
            for (int channel = 0; channel < channels; channel++)
            {
                int offset = frame * frameBytes + channel * bytesPerSample;
                sum += DecodeSample(audio, offset, bytesPerSample, isFloat, isPcm);
            }
            mono[frame] = sum / channels;
        }

        return format.SampleRate == SampleRate
            ? mono
            : Resample(mono, format.SampleRate, SampleRate);
    }

    private static float DecodeSample(
        byte[] audio,
        int offset,
        int bytesPerSample,
        bool isFloat,
        bool isPcm)
    {
        if (isFloat && bytesPerSample == 4)
        {
            return BitConverter.ToSingle(audio, offset);
        }

        if (isPcm && bytesPerSample == 2)
        {
            return BitConverter.ToInt16(audio, offset) / 32768f;
        }

        if (isPcm && bytesPerSample == 3)
        {
            int value = audio[offset] | (audio[offset + 1] << 8) | (audio[offset + 2] << 16);
            if ((value & 0x00800000) != 0)
            {
                value |= unchecked((int)0xFF000000);
            }
            return value / 8388608f;
        }

        if (isPcm && bytesPerSample == 4)
        {
            return BitConverter.ToInt32(audio, offset) / 2147483648f;
        }

        throw new NotSupportedException(
            $"Unsupported microphone format ({bytesPerSample * 8}-bit, float={isFloat}, pcm={isPcm}).");
    }

    private static float[] Resample(float[] input, int fromRate, int toRate)
    {
        double ratio = (double)toRate / fromRate;
        int outputLength = Math.Max(1, (int)Math.Round(input.Length * ratio));
        var output = new float[outputLength];

        for (int i = 0; i < outputLength; i++)
        {
            double sourceIndex = i / ratio;
            int left = (int)sourceIndex;
            int right = Math.Min(left + 1, input.Length - 1);
            double fraction = sourceIndex - left;
            output[i] = (float)(input[left] * (1.0 - fraction) + input[right] * fraction);
        }

        return output;
    }

    public void Dispose()
    {
        Stop();
    }
}
