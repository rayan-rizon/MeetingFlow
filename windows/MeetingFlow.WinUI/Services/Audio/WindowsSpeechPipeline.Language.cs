using System;
using System.Threading.Tasks;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using LanguageDecision = uniffi.meeting_flow_core.TranscriptLanguageDecision;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsSpeechPipeline
{
    private async Task<(string Text, float Confidence, string Language)> ReconcileLanguageAsync(
        (string Text, float Confidence, string Language) result,
        float[] audio,
        bool isFinal,
        bool pinnedLocal,
        (string Text, float Confidence, string Language)? pinnedFallback = null)
    {
        string configured = WhisperService.GetCurrentLanguageCode();
        var fallback = pinnedFallback ?? (string.Empty, 0f, configured);
        var decision = CoreMethods.DecideTranscriptLanguage(configured, result.Language, result.Text,
            pinnedLocal, pinnedFallback is { } pinned && !string.IsNullOrWhiteSpace(pinned.Text));
        if (decision == LanguageDecision.Accept) return result;
        if (decision == LanguageDecision.Reject || !isFinal) return fallback;
        try
        {
            var translated = await _whisper.TranscribeAsync(audio, translateToEnglish: true);
            if (!string.IsNullOrWhiteSpace(translated.Text) && !CoreMethods.TranscriptScriptMismatch(configured, translated.Text))
                return (translated.Text, translated.Confidence, configured);
        }
        catch (Exception ex)
        {
            AppLogger.STT.Warning($"Local translation unavailable: {ex.Message}");
        }
        return fallback;
    }
}
