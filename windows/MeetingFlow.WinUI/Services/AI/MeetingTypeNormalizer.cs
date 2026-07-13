using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Normalizes the many human-readable meeting-type strings (macOS picker labels,
/// legacy WinUI labels, onboarding values) down to a small set of canonical keys.
/// Thin façade over the shared Rust core (meeting_type_normalizer.rs) so both
/// platforms bucket labels identically.
///
/// Canonical keys mirror the macOS <c>MeetingType</c> enum cases:
/// interview, meeting, clientcall, presentation, casual, brainstorming, unknown.
/// </summary>
internal static class MeetingTypeNormalizer
{
    /// <summary>Canonical meeting-type key matching the macOS MeetingType enum cases.</summary>
    public static string ToKey(string? meetingType) =>
        CoreMethods.NormalizeMeetingType(meetingType ?? string.Empty);

    /// <summary>True when the meeting type resolves to the client/support-call context.</summary>
    public static bool IsClientCall(string? meetingType) =>
        CoreMethods.IsClientCallMeeting(meetingType ?? string.Empty);

    /// <summary>True when the meeting type resolves to a job interview.</summary>
    public static bool IsInterview(string? meetingType) =>
        CoreMethods.IsInterviewMeeting(meetingType ?? string.Empty);
}
