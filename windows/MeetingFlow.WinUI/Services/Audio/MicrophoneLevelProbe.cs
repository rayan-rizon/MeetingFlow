using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// A short, self-contained microphone level read for setup: which input Windows will use and how
/// loud the person is above the room. It runs its own capture only while no meeting is listening,
/// reads channel 0 of whatever format the device delivers (no conversion, so a multi-channel input
/// cannot zero it), and reports sound above the room's background through the shared core meter
/// (<c>level_meter.rs</c>), so a fan reads empty. macOS parity: <c>MicrophoneTestMeter</c>.
/// </summary>
public sealed class MicrophoneLevelProbe : IDisposable
{
    private NAudio.CoreAudioApi.WasapiCapture? _capture;

    /// <summary>Raised on the capture thread: the level in [0, 1] and whether speech was heard.</summary>
    public event Action<float, bool>? Level;

    public bool IsRunning => _capture is not null;

    public bool Start()
    {
        if (_capture is not null) return true;
        if (App.Current?.IsMicrophoneCapturing == true) return false;
        try
        {
            NAudio.CoreAudioApi.WasapiCapture capture;
            using (var enumerator = new NAudio.CoreAudioApi.MMDeviceEnumerator())
            {
                var preferred = MicrophoneRouting.PreferredCaptureDevice(enumerator);
                capture = preferred is null ? new NAudio.CoreAudioApi.WasapiCapture() : new NAudio.CoreAudioApi.WasapiCapture(preferred);
            }
            var meter = new uniffi.meeting_flow_core.SpeechLevelMeter();
            var format = capture.WaveFormat;
            capture.DataAvailable += (_, args) =>
            {
                var (rms, seconds) = ChannelZeroRms(args.Buffer, args.BytesRecorded, format);
                var reading = meter.Push(rms, seconds);
                Level?.Invoke(reading.level, reading.isSpeech);
            };
            _capture = capture;
            capture.StartRecording();
            return true;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Setup microphone level read failed: {ex.Message}");
            Stop();
            return false;
        }
    }

    public void Stop()
    {
        var capture = _capture;
        _capture = null;
        if (capture is null) return;
        try { capture.StopRecording(); } catch { /* already stopped */ }
        try { capture.Dispose(); } catch { /* device went away */ }
    }

    public void Dispose() => Stop();

    /// <summary>RMS of channel 0 and the seconds the buffer covers.</summary>
    internal static (float Rms, float Seconds) ChannelZeroRms(byte[] buffer, int bytes, NAudio.Wave.WaveFormat format)
    {
        var isFloat = format.Encoding == NAudio.Wave.WaveFormatEncoding.IeeeFloat
            || (format is NAudio.Wave.WaveFormatExtensible ext && ext.SubFormat == NAudio.Dmo.AudioMediaSubtypes.MEDIASUBTYPE_IEEE_FLOAT);
        var bytesPerSample = Math.Max(1, format.BitsPerSample / 8);
        var frame = bytesPerSample * Math.Max(1, format.Channels);
        double sum = 0;
        var count = 0;
        for (var offset = 0; offset + bytesPerSample <= bytes; offset += frame)
        {
            double sample = isFloat && bytesPerSample == 4
                ? BitConverter.ToSingle(buffer, offset)
                : bytesPerSample == 2 ? BitConverter.ToInt16(buffer, offset) / 32768.0 : 0;
            sum += sample * sample;
            count++;
        }
        var rms = count == 0 ? 0 : (float)Math.Sqrt(sum / count);
        var seconds = format.SampleRate > 0 ? (float)count / format.SampleRate : 0f;
        return (rms, seconds);
    }
}
