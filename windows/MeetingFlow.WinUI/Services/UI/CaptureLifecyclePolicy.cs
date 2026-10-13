using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

internal static class CaptureLifecyclePolicy
{
    // Pause changes listening, not the meeting's manual screen-context capability.
    public static bool IsMeetingActive(bool active, SessionEventType transition) => transition switch
    {
        SessionEventType.Started or SessionEventType.Resumed => true,
        SessionEventType.Stopped => false,
        _ => active,
    };
}
