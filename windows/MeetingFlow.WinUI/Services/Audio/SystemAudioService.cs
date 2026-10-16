using System;
using System.Collections.Generic;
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

    /// <summary>
    /// Raised when capture ended without <see cref="Stop"/> being called: the render
    /// endpoint was invalidated, or the user's default speaker changed (plugging in
    /// headphones). The loopback tap is bound to one endpoint, so it must be rebuilt
    /// to hear the new output. macOS recovers the same way in
    /// <c>AppDelegate.handleUnexpectedSystemAudioStop</c>.
    /// </summary>
    public event Action<string>? OnUnexpectedStop;

    private IWaveIn? _loopback;
    private DefaultRenderDeviceWatcher? _deviceWatcher;
    private const int TargetChunkSamples = AppConfig.AudioSampleRate * 3 / 10;
    private static readonly TimeSpan ChunkDuration = TimeSpan.FromMilliseconds(300);
    private static readonly TimeSpan IdleThreshold = TimeSpan.FromMilliseconds(250);
    private readonly object _sampleBufferLock = new();
    private readonly List<float> _pendingSamples = new(TargetChunkSamples * 2);

    // ── Silence synthesis ───────────────────────────────────
    // WASAPI loopback is a *rendered-audio* tap: while nothing is playing it hands back
    // empty packets, so the pipeline downstream simply stops receiving chunks. The VAD
    // therefore never observes the silence that ends an utterance, the interviewer turn
    // never finalizes, and the transcript only lands when the meeting is stopped.
    // macOS gets this for free — ScreenCaptureKit delivers continuous silent buffers —
    // so the Windows tap has to manufacture the same steady cadence itself.
    private System.Threading.Timer? _silenceTimer;
    private DateTime _lastRealDataAt;
    private DateTime _lastChunkAt;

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
            ClearPendingSamples();
            _loopback = new WasapiLoopbackCapture();
            _loopback.DataAvailable += OnDataAvailable;
            _loopback.RecordingStopped += OnRecordingStopped;
            _loopback.StartRecording();
            IsCapturing = true;
            _lastRealDataAt = _lastChunkAt = DateTime.UtcNow;
            _silenceTimer = new System.Threading.Timer(
                _ => EmitSilenceWhileIdle(), null, 100, 100);
            StartDeviceWatcher();
            AppLogger.Audio.Info($"System audio capture started (format: {_loopback.WaveFormat})");
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Error("System audio capture failed to start", ex);
            OnError?.Invoke("Speaker audio could not start. Check the selected output device and Windows audio settings, then retry.");
        }

        return Task.CompletedTask;
    }

    /// <summary>Stop system audio capture.</summary>
    public void Stop()
    {
        if (!IsCapturing) return;
        IsCapturing = false;
        StopDeviceWatcher();
        _silenceTimer?.Dispose();
        _silenceTimer = null;
        _loopback?.StopRecording();
        ClearPendingSamples();
        AppLogger.Audio.Info("System audio capture stopped");
    }

    // ── Default-device tracking ─────────────────────────────

    private void StartDeviceWatcher()
    {
        StopDeviceWatcher();
        try
        {
            _deviceWatcher = new DefaultRenderDeviceWatcher(HandleDefaultRenderDeviceChanged);
        }
        catch (Exception ex)
        {
            // Without the watcher capture still works; it just cannot follow a device switch.
            AppLogger.Audio.Warning($"Default speaker change tracking unavailable: {ex.Message}");
        }
    }

    private void StopDeviceWatcher()
    {
        _deviceWatcher?.Dispose();
        _deviceWatcher = null;
    }

    private void HandleDefaultRenderDeviceChanged()
    {
        if (!IsCapturing) return;
        AppLogger.Audio.Info("Default speaker changed; system audio capture needs to be rebuilt");
        OnUnexpectedStop?.Invoke("The default speaker changed");
    }

    /// <summary>Notifies when Windows switches the default output device.</summary>
    private sealed class DefaultRenderDeviceWatcher : NAudio.CoreAudioApi.Interfaces.IMMNotificationClient, IDisposable
    {
        private readonly NAudio.CoreAudioApi.MMDeviceEnumerator _enumerator = new();
        private readonly Action _changed;
        private DateTime _lastNotification = DateTime.MinValue;
        private bool _disposed;

        public DefaultRenderDeviceWatcher(Action changed)
        {
            _changed = changed;
            _enumerator.RegisterEndpointNotificationCallback(this);
        }

        public void OnDefaultDeviceChanged(NAudio.CoreAudioApi.DataFlow flow, NAudio.CoreAudioApi.Role role, string defaultDeviceId)
        {
            if (_disposed || flow != NAudio.CoreAudioApi.DataFlow.Render || role != NAudio.CoreAudioApi.Role.Multimedia) return;

            // Windows announces each role separately and sometimes repeats it.
            var now = DateTime.UtcNow;
            lock (this)
            {
                if (now - _lastNotification < TimeSpan.FromSeconds(1)) return;
                _lastNotification = now;
            }
            _changed();
        }

        public void OnDeviceStateChanged(string deviceId, NAudio.CoreAudioApi.DeviceState newState) { }
        public void OnDeviceAdded(string pwstrDeviceId) { }
        public void OnDeviceRemoved(string deviceId) { }
        public void OnPropertyValueChanged(string pwstrDeviceId, NAudio.CoreAudioApi.PropertyKey key) { }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            try { _enumerator.UnregisterEndpointNotificationCallback(this); } catch { /* shutting down */ }
            _enumerator.Dispose();
        }
    }

    // ── Private Helpers ─────────────────────────────────────

    private void OnDataAvailable(object? sender, WaveInEventArgs e)
    {
        if (!IsCapturing || e.BytesRecorded == 0 || _loopback is null) return;
        if (sender is not null && !ReferenceEquals(sender, _loopback)) return;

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

        // WASAPI commonly delivers ~10 ms buffers. Coalesce them before crossing
        // into the speech pipeline so consumers receive a stable 300 ms cadence.
        var readyChunks = new List<float[]>();
        lock (_sampleBufferLock)
        {
            _pendingSamples.AddRange(resampled);
            while (_pendingSamples.Count >= TargetChunkSamples)
            {
                readyChunks.Add(_pendingSamples.GetRange(0, TargetChunkSamples).ToArray());
                _pendingSamples.RemoveRange(0, TargetChunkSamples);
            }
        }

        _lastRealDataAt = DateTime.UtcNow;
        foreach (var samples in readyChunks)
        {
            var chunkRms = VADProcessor.ComputeRMS(samples);
            _lastChunkAt = DateTime.UtcNow;
            OnAudioChunk?.Invoke(new AudioChunk(samples, chunkRms, SpeakerLabel.Interviewer));
        }
    }

    /// <summary>
    /// Feeds the pipeline silent chunks at the normal 300 ms cadence while the loopback tap
    /// is idle, so downstream VAD sees the end of an utterance instead of an abrupt gap.
    /// </summary>
    internal static int SilentChunksToEmit(TimeSpan sinceLastChunk, TimeSpan chunkDuration)
    {
        if (chunkDuration <= TimeSpan.Zero) return 0;
        int due = (int)(sinceLastChunk.TotalMilliseconds / chunkDuration.TotalMilliseconds);
        // A suspended or descheduled timer must not dump a backlog of silence into the VAD.
        return Math.Clamp(due, 0, 4);
    }

    private void EmitSilenceWhileIdle()
    {
        if (!IsCapturing) return;

        var now = DateTime.UtcNow;
        if (now - _lastRealDataAt < IdleThreshold) return;

        int count = SilentChunksToEmit(now - _lastChunkAt, ChunkDuration);
        if (count == 0) return;

        CurrentLevel = 0f;
        _lastChunkAt = now;
        ClearPendingSamples();
        for (int index = 0; index < count; index++)
        {
            OnAudioChunk?.Invoke(new AudioChunk(
                new float[TargetChunkSamples], 0f, SpeakerLabel.Interviewer));
        }
    }

    private void OnRecordingStopped(object? sender, StoppedEventArgs e)
    {
        // A tap that was already replaced (a restart overlaps the old tap's
        // shutdown) must not tear down its successor.
        if (sender is not null && !ReferenceEquals(sender, _loopback))
        {
            if (sender is IWaveIn stale)
            {
                stale.DataAvailable -= OnDataAvailable;
                stale.RecordingStopped -= OnRecordingStopped;
                stale.Dispose();
            }
            return;
        }

        bool wasCapturing = IsCapturing;
        StopDeviceWatcher();
        if (e.Exception is not null)
        {
            AppLogger.Audio.Error("System audio capture stopped", e.Exception);
            OnError?.Invoke("Speaker audio stopped. Reconnect your output device and check Windows audio settings, then retry.");
        }
        IsCapturing = false;
        _silenceTimer?.Dispose();
        _silenceTimer = null;
        ClearPendingSamples();

        // Detach handlers and dispose the capture device so a subsequent Start
        // doesn't accumulate stale subscriptions on a reused object.
        if (_loopback is not null)
        {
            _loopback.DataAvailable -= OnDataAvailable;
            _loopback.RecordingStopped -= OnRecordingStopped;
            _loopback.Dispose();
            _loopback = null;
        }

        // Capture ended on its own while the caller still wanted it.
        if (wasCapturing)
        {
            OnUnexpectedStop?.Invoke(e.Exception?.Message ?? "The speaker stream stopped unexpectedly");
        }
    }

    private void ClearPendingSamples()
    {
        lock (_sampleBufferLock)
        {
            _pendingSamples.Clear();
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
