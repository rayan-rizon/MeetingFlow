using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Normalizes the many human-readable meeting-type strings (macOS picker labels,
/// legacy WinUI labels, onboarding values) down to a small set of canonical keys.
///
/// macOS uses a typed <c>MeetingType</c> enum with 7 cases. On Windows the meeting
/// type travels as a free-form string through several runtime consumers
/// (ConversationContextManager, AdaptiveResponsePolicy, WindowsResponseManager).
/// Before this normalizer existed, each consumer matched a different convention
/// ("meeting" vs "Business Meeting" vs "business_meeting"), so most meeting types
/// silently fell through to the generic branch. This restores macOS parity by
/// giving every consumer a single source of truth.
///
/// Canonical keys mirror the macOS <c>MeetingType</c> enum cases:
/// interview, meeting, clientcall, presentation, casual, brainstorming, unknown.
/// </summary>
internal static class MeetingTypeNormalizer
{
    /// <summary>Canonical meeting-type key matching the macOS MeetingType enum cases.</summary>
    public static string ToKey(string? meetingType)
    {
        var raw = (meetingType ?? string.Empty).Trim().ToLowerInvariant();

        return raw switch
        {
            "interview" => "interview",

            // macOS .meeting (Business Meeting) absorbs internal working sessions.
            "business meeting"
            or "team sync / standup"
            or "1:1 meeting"
            or "one on one"
            or "1:1"
            or "project planning"
            or "meeting" => "meeting",

            // macOS .clientCall (Client / Support Call) absorbs sales + support.
            "client / support call"
            or "client/support call"
            or "sales / client meeting"
            or "customer support / success"
            or "client call"
            or "client"
            or "clientcall"
            or "sales_call"
            or "salescall"
            or "customer_support"
            or "customersupport" => "clientcall",

            // macOS .presentation (Presentation / Workshop) absorbs training.
            "presentation / workshop"
            or "presentation/workshop"
            or "presentation/speech"
            or "presentation / speech"
            or "training / workshop"
            or "training"
            or "presentation" => "presentation",

            // macOS .casual (Casual Conversation) absorbs networking.
            "casual conversation"
            or "networking event"
            or "networking"
            or "casual" => "casual",

            "brainstorming / ideation"
            or "brainstorming / ideation "
            or "brainstorming" => "brainstorming",

            "general"
            or "unknown"
            or "" => "unknown",

            _ => "unknown"
        };
    }

    /// <summary>True when the meeting type resolves to the client/support-call context.</summary>
    public static bool IsClientCall(string? meetingType) => ToKey(meetingType) == "clientcall";

    /// <summary>True when the meeting type resolves to a job interview.</summary>
    public static bool IsInterview(string? meetingType) => ToKey(meetingType) == "interview";
}
