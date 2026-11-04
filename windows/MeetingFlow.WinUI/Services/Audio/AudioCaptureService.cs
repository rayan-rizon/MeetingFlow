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

    // ── Recovery state ──────────────────────────────────────
    // The caller asked for the microphone and has not stopped it. Recovery keeps
    // this true while IsCapturing is briefly false between close and reopen.
    private volatile bool _wanted;
    private readonly object _gate = new();
    private ActiveMicrophone? _active;
    private MicrophoneRouteWatcher? _routeWatcher;
    private Timer? _watchdog;
    private CancellationTokenSource? _recoveryCts;
    private int _recovering;
    private long _lastDataTicks;
    private readonly MicrophoneRestartLimiter _restartLimiter = new();

    private enum RecoveryReason { RouteChanged, PickedChanged, InputFailed, Stalled }

    public AudioCaptureService()
    {
        // A microphone picked in Settings mid-meeting is reopened (macOS
        // pickedMicrophoneChanged), through the same settle-and-retry recovery.
        AppPreferences.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName != nameof(AppPreferences.PickedMicrophoneId) || !_wanted) return;
            AppLogger.Audio.Info("Picked microphone changed; reopening capture");
            ScheduleRecovery(RecoveryReason.PickedChanged);
        };
    }

    /// <summary>Latest RMS energy level (for UI meters).</summary>
    public float CurrentLevel { get; private set; }

    // ── Public API ──────────────────────────────────────────

    /// <summary>Start capturing from the default microphone.</summary>
    public Task StartAsync()
    {
        if (IsCapturing) return Task.CompletedTask;

        _wanted = true;
        try
        {
            OpenMicrophone();
        }
        catch
        {
            _wanted = false;
            throw; // Re-throw so upstream can handle UI state changes
        }
        BeginMonitoring();
        return Task.CompletedTask;
    }

    /// <summary>Stop microphone capture.</summary>
    public void Stop()
    {
        _wanted = false;
        Interlocked.Exchange(ref _recoveryCts, null)?.Cancel();
        EndMonitoring();
        ReleaseHardware();
    }

    // ── Opening and closing the hardware ────────────────────

    private void OpenMicrophone()
    {
        lock (_gate)
        {
            if (IsCapturing) return;
            IWaveIn? capture = null;
            try
            {
                ActiveMicrophone active;
                try
                {
                    // A Bluetooth headset's mic would drop its playback into call mode.
                    using var enumerator = new MMDeviceEnumerator();
                    // Read before opening: if the default moves while it opens, the
                    // recorded value is the stale one and the next route check reopens.
                    var defaultId = MicrophoneRouting.DefaultCaptureId(enumerator);
                    var preferred = MicrophoneRouting.PreferredCaptureDevice(enumerator);
                    capture = preferred is null ? new WasapiCapture() : new WasapiCapture(preferred);
                    active = preferred is not null
                        ? ActiveMicrophone.PinnedTo(preferred.ID)
                        : ActiveMicrophone.FollowingDefault(defaultId ?? "");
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
                    active = ActiveMicrophone.FollowingDefault("");
                }

                _buffer = new BufferedWaveProvider(capture.WaveFormat)
                {
                    DiscardOnBufferOverflow = true
                };

                capture.DataAvailable += OnDataAvailable;
                capture.RecordingStopped += OnRecordingStopped;
                Interlocked.Exchange(ref _lastDataTicks, Environment.TickCount64);
                capture.StartRecording();

                _capture = capture;
                _active = active;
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
                _active = null;
                AppLogger.Audio.Error("Microphone start failed", ex);
                OnError?.Invoke($"Microphone start failed: {ex.Message}");
                throw;
            }
        }
    }

    private void ReleaseHardware()
    {
        lock (_gate)
        {
            var capture = _capture;
            _capture = null;
            _active = null;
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
    }

    // ── Route changes ───────────────────────────────────────

    /// <summary>Watches the system's microphones and the capture's own delivery while it is open.</summary>
    private void BeginMonitoring()
    {
        if (_routeWatcher is null)
        {
            try { _routeWatcher = new MicrophoneRouteWatcher(() => ScheduleRecovery(RecoveryReason.RouteChanged)); }
            catch (Exception ex)
            {
                // Without it the microphone still records; it just cannot follow a headset.
                AppLogger.Audio.Warning($"Microphone route tracking unavailable: {ex.Message}");
            }
        }
        _watchdog ??= new Timer(_ => CheckForStall(), null, TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(2));
        // A route event that arrived while the hardware was opening was not being watched yet.
        ScheduleRecovery(RecoveryReason.RouteChanged);
    }

    private void EndMonitoring()
    {
        _routeWatcher?.Dispose();
        _routeWatcher = null;
        _watchdog?.Dispose();
        _watchdog = null;
    }

    private void CheckForStall()
    {
        if (!_wanted || !IsCapturing || Volatile.Read(ref _recovering) != 0) return;
        var silentSeconds = (Environment.TickCount64 - Interlocked.Read(ref _lastDataTicks)) / 1000.0;
        if (silentSeconds <= MicrophoneRecoveryPolicy.StaleInputSeconds) return;
        AppLogger.Audio.Warning($"Microphone delivered nothing for {MicrophoneRecoveryPolicy.StaleInputSeconds:0}s; reopening");
        ScheduleRecovery(RecoveryReason.Stalled);
    }

    private void ScheduleRecovery(RecoveryReason reason)
    {
        if (!_wanted || Volatile.Read(ref _recovering) != 0) return;
        AppLogger.Audio.Warning($"Microphone route event ({reason}); checking after it settles");

        // A burst of events collapses into one check: the latest wins.
        var cts = new CancellationTokenSource();
        Interlocked.Exchange(ref _recoveryCts, cts)?.Cancel();
        _ = RunRecoveryAsync(reason, cts.Token);
    }

    private async Task RunRecoveryAsync(RecoveryReason reason, CancellationToken ct)
    {
        try
        {
            await Task.Delay(TimeSpan.FromSeconds(MicrophoneRecoveryPolicy.SettleSeconds), ct).ConfigureAwait(false);
            if (!_wanted) return;

            // A route event only matters if the right microphone is not already open.
            if (reason == RecoveryReason.RouteChanged)
            {
                var active = _active;
                if (active is null || !await Task.Run(() => MicrophoneRouting.IsStale(active), ct).ConfigureAwait(false))
                {
                    return;
                }
            }

            if (Interlocked.Exchange(ref _recovering, 1) != 0) return;
            bool recovered = false;
            try
            {
                recovered = await ReopenWithBackoffAsync(reason, ct).ConfigureAwait(false);
            }
            finally
            {
                Interlocked.Exchange(ref _recovering, 0);
            }
            // Route events that arrived while reopening were ignored; make sure
            // what was just opened is still the right microphone.
            if (recovered && !ct.IsCancellationRequested) ScheduleRecovery(RecoveryReason.RouteChanged);
        }
        catch (OperationCanceledException)
        {
            // Stopped, or a newer event replaced this one.
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"Microphone recovery failed: {ex.Message}");
        }
    }

    /// <summary>
    /// Closes the microphone and opens it on the current route, retrying with
    /// backoff: a headset still switching profiles refuses the first attempt, and
    /// giving up there left the meeting without a microphone.
    /// </summary>
    private async Task<bool> ReopenWithBackoffAsync(RecoveryReason reason, CancellationToken ct)
    {
        // Repeated recoveries back off instead of restarting every second:
        // each one is an audible gap in whatever else is playing.
        if (!_restartLimiter.AllowRestart())
        {
            AppLogger.Audio.Warning("Microphone restarting repeatedly; backing off");
            await Task.Delay(TimeSpan.FromSeconds(4), ct).ConfigureAwait(false);
        }
        if (!_wanted) return false;

        ReleaseHardware();
        int failures = 0;
        while (!ct.IsCancellationRequested && _wanted)
        {
            try
            {
                OpenMicrophone();
                AppLogger.Audio.Info($"Microphone capture recovered after {reason}");
                return true;
            }
            catch (Exception ex)
            {
                // Windows privacy access was turned off: retrying only repeats it.
                if (MicrophoneRecoveryPolicy.IsPermanentFailure(ex))
                {
                    AppLogger.Audio.Error($"Microphone recovery stopped: {ex.Message}");
                    return false;
                }
                failures++;
                AppLogger.Audio.Error($"Microphone failed to recover (attempt {failures}): {ex.Message}");
                if (MicrophoneRecoveryPolicy.DelaySeconds(failures) is not { } delay)
                {
                    OnError?.Invoke("Microphone unavailable. Reconnect it and check Windows microphone access.");
                    return false;
                }
                await Task.Delay(TimeSpan.FromSeconds(delay), ct).ConfigureAwait(false);
            }
        }
        return false;
    }

    // ── Private Helpers ─────────────────────────────────────

    private long _lastCaptureEndMs;

    private void OnDataAvailable(object? sender, WaveInEventArgs e)
    {
        Interlocked.Exchange(ref _lastCaptureEndMs, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
        Interlocked.Exchange(ref _lastDataTicks, Environment.TickCount64);
        _buffer?.AddSamples(e.Buffer, 0, e.BytesRecorded);
        _bufferSignal.Release();
    }

    private void OnRecordingStopped(object? sender, StoppedEventArgs e)
    {
        // Not a user stop (those detach this handler first): the device went away
        // or the driver failed, e.g. the headset was switched off.
        if (e.Exception is not null)
        {
            AppLogger.Audio.Error("Mic recording stopped unexpectedly", e.Exception);
        }
        IsCapturing = false;
        ScheduleRecovery(RecoveryReason.InputFailed);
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
