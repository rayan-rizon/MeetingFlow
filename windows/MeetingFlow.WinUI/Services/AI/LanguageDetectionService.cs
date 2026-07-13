using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Heuristic language detection for transcription routing.
/// Thin façade over the shared Rust core (language_detection.rs).
/// </summary>
public static class LanguageDetectionService
{
    public static string DetectLanguage(string text) =>
        CoreMethods.DetectLanguage(text ?? string.Empty);
}
