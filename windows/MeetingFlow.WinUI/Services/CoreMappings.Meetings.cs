using CoreMeetingType = uniffi.meeting_flow_core.MeetingType;

namespace MeetingFlow.WinUI.Services;

internal static partial class CoreMappings
{
    internal static CoreMeetingType ParseMeetingType(string raw) =>
        uniffi.meeting_flow_core.MeetingFlowCoreMethods.ParseMeetingTypeLabel(raw);
}
