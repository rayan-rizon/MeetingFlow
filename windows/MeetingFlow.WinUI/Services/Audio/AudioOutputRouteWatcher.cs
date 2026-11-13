using System;
using System.Threading.Tasks;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Reads the default render endpoint's form factor now and again whenever the
/// default device or an endpoint's state changes (macOS AudioOutputRouteObserver).
/// </summary>
internal sealed class AudioOutputRouteWatcher : IMMNotificationClient, IDisposable
{
    private readonly Action<AudioOutputReading> _onChange;
    private readonly object _gate = new();
    private MMDeviceEnumerator? _enumerator;

    internal AudioOutputRouteWatcher(Action<AudioOutputReading> onChange) => _onChange = onChange;

    internal void Start()
    {
        lock (_gate)
        {
            if (_enumerator is not null) return;
            try
            {
                _enumerator = new MMDeviceEnumerator();
                _enumerator.RegisterEndpointNotificationCallback(this);
            }
            catch (Exception ex)
            {
                AppLogger.STT.Warning($"AEC output route watcher unavailable: {ex.Message}");
            }
        }
        Refresh();
    }

    internal static AudioOutputReading Read()
    {
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            using var device = enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            uint? formFactor = null;
            var store = device.Properties;
            if (store.Contains(PropertyKeys.PKEY_AudioEndpoint_FormFactor)
                && store[PropertyKeys.PKEY_AudioEndpoint_FormFactor].Value is uint value)
            {
                formFactor = value;
            }
            return new AudioOutputReading(AudioOutputRoute.Classify(formFactor), $"formFactor={formFactor?.ToString() ?? "none"}");
        }
        catch (Exception ex)
        {
            return new AudioOutputReading(uniffi.meeting_flow_core.AudioOutputKind.Unknown, $"error={ex.GetType().Name}");
        }
    }

    // Callbacks arrive on a COM thread that must not block: read elsewhere.
    private void Refresh() => Task.Run(() => _onChange(Read()));

    public void OnDefaultDeviceChanged(DataFlow flow, Role role, string defaultDeviceId)
    {
        if (flow == DataFlow.Render && role == Role.Multimedia) Refresh();
    }

    public void OnDeviceStateChanged(string deviceId, DeviceState newState) => Refresh();
    public void OnDeviceAdded(string pwstrDeviceId) { }
    public void OnDeviceRemoved(string deviceId) => Refresh();
    public void OnPropertyValueChanged(string pwstrDeviceId, PropertyKey key) { }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_enumerator is null) return;
            try { _enumerator.UnregisterEndpointNotificationCallback(this); } catch { }
            _enumerator.Dispose();
            _enumerator = null;
        }
    }
}
