using System;
using System.Collections.Generic;
using System.Linq;
using NAudio.CoreAudioApi;

namespace MeetingFlow.WinUI.Services;

/// <summary>Applies <see cref="MicrophoneRoutingPolicy"/> to the real capture endpoints.</summary>
public static class MicrophoneRouting
{
    // PKEY_Device_EnumeratorName: "BTHENUM" / "BTHHFENUM" / "BTHLEDEVICE" for Bluetooth.
    private static readonly PropertyKey EnumeratorNameKey =
        new(new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"), 24);

    /// <summary>The capture device to open: a non-Bluetooth microphone when the default is a headset.</summary>
    public static MMDevice? PreferredCaptureDevice(MMDeviceEnumerator enumerator)
    {
        try
        {
            using var current = enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Communications);
            var devices = enumerator.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active).ToList();
            var choice = MicrophoneRoutingPolicy.PreferredInput(
                Describe(current), devices.Select(Describe), AppPreferences.Shared.AvoidBluetoothMicrophone);
            MMDevice? picked = null;
            foreach (var device in devices)
            {
                if (picked is null && choice is not null && device.ID == choice.Id) picked = device;
                else device.Dispose();
            }
            if (picked is not null)
                AppLogger.Audio.Info($"Recording from {picked.FriendlyName} so {current.FriendlyName} keeps full-quality playback");
            return picked;
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"Microphone routing skipped: {ex.Message}");
            return null;
        }
    }

    /// <summary>The microphone name Settings shows.</summary>
    public static string? EffectiveInputName()
    {
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            using var preferred = PreferredCaptureDevice(enumerator);
            if (preferred is not null) return preferred.FriendlyName;
            using var current = enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Communications);
            return current.FriendlyName;
        }
        catch
        {
            return null;
        }
    }

    private static MicrophoneEndpoint Describe(MMDevice device)
    {
        string? enumerator = null;
        try
        {
            if (device.Properties.Contains(EnumeratorNameKey))
                enumerator = device.Properties[EnumeratorNameKey].Value as string;
        }
        catch
        {
            // Some drivers refuse property reads; treat them as wired.
        }
        return new MicrophoneEndpoint(device.ID, device.FriendlyName,
            MicrophoneRoutingPolicy.IsBluetoothEnumerator(enumerator));
    }
}
