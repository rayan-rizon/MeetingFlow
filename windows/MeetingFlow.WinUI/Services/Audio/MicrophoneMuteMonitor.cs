using System;
using System.Threading;
using Microsoft.UI.Dispatching;
using NAudio.CoreAudioApi;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Polls the default Windows capture endpoint's system mute state.
///
/// This mirrors macOS MicrophoneMuteMonitor: a positive mute reading is
/// reliable, while false only means that Windows itself is not reporting the
/// endpoint as muted. In-app mute in Zoom, Teams, or Meet is intentionally not
/// inferred from this signal.
/// </summary>
public sealed class MicrophoneMuteMonitor : IDisposable
{
    public static readonly MicrophoneMuteMonitor Shared = new();

    private readonly object _gate = new();
    private Timer? _timer;
    private DispatcherQueue? _dispatcherQueue;
    private bool _isMuted;

    private MicrophoneMuteMonitor() { }

    public event Action<bool>? MuteChanged;

    public bool IsMuted
    {
        get { lock (_gate) return _isMuted; }
        private set
        {
            bool changed;
            lock (_gate)
            {
                changed = _isMuted != value;
                _isMuted = value;
            }

            if (!changed) return;
            var handler = MuteChanged;
            if (handler is null) return;

            if (_dispatcherQueue is { } dispatcher)
                dispatcher.TryEnqueue(() => handler(value));
            else
                handler(value);
        }
    }

    public void Start(DispatcherQueue? dispatcherQueue = null)
    {
        lock (_gate)
        {
            if (_timer is not null) return;
            _dispatcherQueue = dispatcherQueue;
            _timer = new Timer(_ => Refresh(), null, TimeSpan.Zero, TimeSpan.FromSeconds(1));
        }
    }

    public void Stop()
    {
        Timer? timer;
        lock (_gate)
        {
            timer = _timer;
            _timer = null;
            _dispatcherQueue = null;
        }

        timer?.Dispose();
        IsMuted = false;
    }

    private void Refresh()
    {
        bool muted = false;
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            using var device = enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Communications);
            muted = device.AudioEndpointVolume.Mute;
        }
        catch (Exception ex)
        {
            // Endpoint enumeration can briefly fail while a headset is being
            // unplugged. Treat that as "not definitively muted" and keep the
            // monitor alive for the next poll.
            AppLogger.Audio.Debug($"System mute refresh skipped: {ex.Message}");
        }

        IsMuted = muted;
    }

    public void Dispose() => Stop();
}
