using System;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Calls back when the default microphone changes or a capture endpoint is added,
/// removed or changes state: a headset connecting, a USB or wired mic plugged in
/// or pulled out. WASAPI capture does not follow the default once open, and a
/// removed endpoint only ends the stream, so without this a headset connected
/// mid-meeting was never noticed (macOS <c>InputRouteWatcher</c>).
///
/// Notifications arrive on a Windows thread, in bursts, and repeat per role. The
/// callback is only a nudge; the owner debounces and checks what is actually stale.
/// </summary>
internal sealed class MicrophoneRouteWatcher : IMMNotificationClient, IDisposable
{
    private readonly MMDeviceEnumerator _enumerator = new();
    private readonly Action _changed;
    private readonly bool _includesOutput;
    private bool _disposed;

    /// <param name="includesOutput">Also report a change of the default playback device, for a screen that shows whether headphones are on.</param>
    public MicrophoneRouteWatcher(Action changed, bool includesOutput = false)
    {
        _changed = changed;
        _includesOutput = includesOutput;
        _enumerator.RegisterEndpointNotificationCallback(this);
    }

    public void OnDefaultDeviceChanged(DataFlow flow, Role role, string defaultDeviceId)
    {
        if (flow == DataFlow.Capture || (_includesOutput && flow == DataFlow.Render)) Notify();
    }

    // These carry no data flow, so any endpoint change is a nudge; the staleness
    // check ignores the ones that do not matter (a speaker added, say).
    public void OnDeviceAdded(string pwstrDeviceId) => Notify();
    public void OnDeviceRemoved(string deviceId) => Notify();
    public void OnDeviceStateChanged(string deviceId, DeviceState newState) => Notify();
    public void OnPropertyValueChanged(string pwstrDeviceId, PropertyKey key) { }

    private void Notify()
    {
        if (_disposed) return;
        try { _changed(); }
        catch (Exception ex) { AppLogger.Audio.Warning($"Microphone route change handler failed: {ex.Message}"); }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        try { _enumerator.UnregisterEndpointNotificationCallback(this); } catch { /* shutting down */ }
        _enumerator.Dispose();
    }
}
