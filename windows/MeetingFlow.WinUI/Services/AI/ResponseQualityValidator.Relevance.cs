using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>Use the same answer acceptance and cleanup rules as macOS.</summary>
public static partial class ResponseQualityValidator
{
    public static bool IsLikelyGenericOffTopic(string responseText, string question, string? expectedLanguage) =>
        CoreMethods.IsLikelyGenericOffTopic(responseText, question, expectedLanguage);

    public static bool HasUnpromptedClientCallJargon(string responseText, string question) =>
        CoreMethods.HasUnpromptedClientCallJargon(responseText, question);

    public static bool HasSelfFocusedClientCallOpening(string responseText) =>
        CoreMethods.HasSelfFocusedClientCallOpening(responseText);

    public static bool HasTextIntegrityIssues(string responseText) =>
        CoreMethods.HasTextIntegrityIssues(responseText);

    public static string AutoFix(string responseText) => CoreMethods.QualityAutoFix(responseText);
}
