using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>A capture endpoint as the routing choice sees it.</summary>
public sealed record MicrophoneEndpoint(string Id, string Name, bool IsBluetooth, bool IsBuiltIn = false);

/// <summary>
/// Which microphone the meeting records from (MicrophoneRouting.swift).
/// Opening a Bluetooth headset's microphone switches it into hands-free call
/// mode: playback cuts out while it switches and comes back mono and muffled,
/// so videos and music dropped out whenever the microphone started. When the
/// default input is Bluetooth, another microphone is used instead.
/// </summary>
public static class MicrophoneRoutingPolicy
{
    /// <summary>The endpoint to record from, or null to keep the system default.</summary>
    public static MicrophoneEndpoint? PreferredInput(
        MicrophoneEndpoint? current, IEnumerable<MicrophoneEndpoint> available, bool avoidBluetooth)
    {
        if (!avoidBluetooth || current is null || !current.IsBluetooth) return null;
        return available.FirstOrDefault(endpoint => !endpoint.IsBluetooth);
    }

    /// <summary>Windows names Bluetooth audio endpoints by their bus enumerator.</summary>
    public static bool IsBluetoothEnumerator(string? enumeratorName) =>
        !string.IsNullOrEmpty(enumeratorName) &&
        enumeratorName.StartsWith("BTH", System.StringComparison.OrdinalIgnoreCase);
}
