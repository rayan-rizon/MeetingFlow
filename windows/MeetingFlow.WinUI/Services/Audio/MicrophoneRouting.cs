using System;
using System.Collections.Generic;
using System.Linq;
using NAudio.CoreAudioApi;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using CoreInputDevice = uniffi.meeting_flow_core.InputDeviceInfo;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Which microphone a meeting records from: the one picked in Settings while it
/// is connected, otherwise the default with the Bluetooth swap. The rule is the
/// shared core's <c>choose_input_device</c> (macOS MicrophoneRouting).
/// </summary>
public static class MicrophoneRouting
{
    // PKEY_Device_EnumeratorName: "BTHENUM" / "BTHHFENUM" / "BTHLEDEVICE" for Bluetooth.
    private static readonly PropertyKey EnumeratorNameKey =
        new(new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"), 24);

    /// <summary>The capture device to open instead of the default, or null for the default.</summary>
    public static MMDevice? PreferredCaptureDevice(MMDeviceEnumerator enumerator)
    {
        try
        {
            using var current = enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Communications);
            var devices = enumerator.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active).ToList();
            var choiceId = ChooseId(current.ID, devices.Select(Describe));
            MMDevice? picked = null;
            foreach (var device in devices)
            {
                if (picked is null && choiceId is not null && device.ID == choiceId) picked = device;
                else device.Dispose();
            }
            if (picked is not null)
                AppLogger.Audio.Info($"Recording from {picked.FriendlyName} instead of the default {current.FriendlyName}");
            return picked;
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"Microphone routing skipped: {ex.Message}");
            return null;
        }
    }

    /// <summary>
    /// The endpoint an unpinned WASAPI capture opens (the Console default), or null
    /// when Windows has no capture device at the moment, as mid-switch.
    /// </summary>
    public static string? DefaultCaptureId(MMDeviceEnumerator enumerator)
    {
        try
        {
            using var current = enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Console);
            return current.ID;
        }
        catch
        {
            return null;
        }
    }

    /// <summary>
    /// Whether a running capture should be reopened given what the system would
    /// choose now (macOS <c>MicrophoneRouting.isStale</c>). Blocking; call it off the UI thread.
    /// </summary>
    public static bool IsStale(ActiveMicrophone active)
    {
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            var defaultId = DefaultCaptureId(enumerator);
            using var preferred = PreferredCaptureDevice(enumerator);
            return MicrophoneRecoveryPolicy.ShouldReopen(active, defaultId, preferred?.ID);
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"Microphone route check skipped: {ex.Message}");
            return false;
        }
    }

    // PKEY_AudioEndpoint_FormFactor: how Windows classifies the endpoint (headphones, speakers, ...).
    private static readonly PropertyKey FormFactorKey =
        new(new Guid("1da5d803-d492-4edd-8c23-e0c0ffee7f0e"), 0);

    /// <summary>Whether sound is going to headphones, which decides if speakers can echo into the mic.</summary>
    public static bool DefaultOutputIsHeadphones()
    {
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            using var output = enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            uint? formFactor = null;
            string? bus = null;
            try
            {
                if (output.Properties.Contains(FormFactorKey) && output.Properties[FormFactorKey].Value is uint value)
                    formFactor = value;
                if (output.Properties.Contains(EnumeratorNameKey))
                    bus = output.Properties[EnumeratorNameKey].Value as string;
            }
            catch
            {
                // Some drivers refuse property reads; treat the output as speakers.
            }
            return AudioRouteSummaryPolicy.IsHeadphones(formFactor, MicrophoneRoutingPolicy.IsBluetoothEnumerator(bus));
        }
        catch
        {
            return false;
        }
    }

    /// <summary>The id of the microphone the meeting records instead of the selection, or null.</summary>
    public static string? RecordingInsteadId()
    {
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            using var preferred = PreferredCaptureDevice(enumerator);
            return preferred?.ID;
        }
        catch
        {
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

    /// <summary>Active microphones for the Settings picker.</summary>
    public static IReadOnlyList<MicrophoneEndpoint> InputDevices()
    {
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            var endpoints = new List<MicrophoneEndpoint>();
            foreach (var device in enumerator.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active))
            {
                using (device) endpoints.Add(Describe(device));
            }
            return endpoints;
        }
        catch
        {
            return Array.Empty<MicrophoneEndpoint>();
        }
    }

    /// <summary>The default microphone's name, for the picker's first entry.</summary>
    public static string? DefaultInputName()
    {
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            using var current = enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Communications);
            return current.FriendlyName;
        }
        catch
        {
            return null;
        }
    }

    internal static string? ChooseId(string? defaultId, IEnumerable<MicrophoneEndpoint> available) =>
        CoreMethods.ChooseInputDevice(
            available.Select(e => new CoreInputDevice(e.Id, e.Name, e.IsBluetooth, !e.IsBluetooth && e.IsBuiltIn)).ToList(),
            defaultId,
            AppPreferences.Shared.PickedMicrophoneId,
            AppPreferences.Shared.AvoidBluetoothMicrophone);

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
        // Windows has no "built-in" transport flag; a wired, non-USB endpoint
        // (the laptop's array mic) stands in for the Mac's built-in microphone.
        bool builtIn = !string.IsNullOrEmpty(enumerator) &&
            !enumerator.StartsWith("USB", StringComparison.OrdinalIgnoreCase) &&
            !MicrophoneRoutingPolicy.IsBluetoothEnumerator(enumerator);
        return new MicrophoneEndpoint(device.ID, device.FriendlyName,
            MicrophoneRoutingPolicy.IsBluetoothEnumerator(enumerator), builtIn);
    }
}
