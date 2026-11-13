using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>The OS default render endpoint, as the echo canceller sees it (macOS AudioOutputRoute.Reading).</summary>
internal readonly record struct AudioOutputReading(AudioOutputKind Kind, string Detail)
{
    internal static readonly AudioOutputReading Unread = new(AudioOutputKind.Unknown, "unread");
}

/// <summary>
/// Echo cancellation stands aside only for an output Windows itself names as
/// headphones. Mic-level guesses read laptop speakers as headphones and let the
/// speaker's words into the user's transcript (2026-11-13, macOS).
/// </summary>
internal static class AudioOutputRoute
{
    // EndpointFormFactor (mmdeviceapi.h), the value of PKEY_AudioEndpoint_FormFactor.
    internal const uint Speakers = 1;
    internal const uint Headphones = 3;
    internal const uint Headset = 5;

    /// <summary>
    /// Headphones and headsets are headphones; speakers are speakers; anything
    /// else (line out, S/PDIF, HDMI display, unknown, a failed read) is unknown
    /// and keeps cancellation on.
    /// </summary>
    internal static AudioOutputKind Classify(uint? formFactor) => formFactor switch
    {
        Headphones or Headset => AudioOutputKind.Headphones,
        Speakers => AudioOutputKind.Speakers,
        _ => AudioOutputKind.Unknown,
    };

    internal static string Name(AudioOutputKind kind) => kind switch
    {
        AudioOutputKind.Headphones => "headphones",
        AudioOutputKind.Speakers => "speakers",
        _ => "unknown",
    };
}
