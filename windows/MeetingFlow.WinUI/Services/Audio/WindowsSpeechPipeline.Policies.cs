using System;
using MeetingFlow.WinUI.Models;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsSpeechPipeline
{
    internal readonly record struct CommitTimingContext(
        bool IsInterviewerTurn,
        string Text,
        UtteranceIntent Intent);
    private readonly record struct FinalTextInput(string Text);
    private readonly record struct AttributionContext(
        bool AnyLaneStreaming,
        float LastMicrophoneLevel,
        float LastSystemLevel,
        float CandidatePeakLevel,
        float SpeakerPeakLevel);

    internal static double PostFinalCommitDelaySeconds(CommitTimingContext context)
    {
        if (!context.IsInterviewerTurn || context.Intent != UtteranceIntent.Question)
        {
            return AppConfig.PostTranscriptionCommitDelay;
        }

        string trimmed = context.Text.Trim();
        int wordCount = trimmed.Split(
            (char[]?)null,
            StringSplitOptions.RemoveEmptyEntries).Length;
        return trimmed.EndsWith('?') && wordCount >= 2
            ? AppConfig.CompletedQuestionCommitDelay
            : AppConfig.PostTranscriptionCommitDelay;
    }

    private static string ProcessFinalText(FinalTextInput input)
    {
        string normalized = (input.Text ?? string.Empty).Trim();
        if (normalized.Length == 0) return string.Empty;

        string meetingLanguage = WhisperService.GetCurrentLanguageCode();
        if (string.Equals(meetingLanguage, "en", StringComparison.OrdinalIgnoreCase))
        {
            normalized = CoreMethods.PostProcessTranscript(
                normalized,
                ProfileManager.Shared.ActiveProfile.ToCoreProfile());
        }

        if (!CoreMethods.IsBlockedWhisperHallucination(normalized, meetingLanguage))
        {
            // Every engine, streaming or batch: the free stand-in for provider
            // keyterms (SttVocabulary). Mirrors macOS processedTranscriptionText.
            return SttVocabulary.Correct(normalized);
        }

        AppLogger.STT.Info($"Filtered Whisper hallucination ({normalized.Length} chars)");
        return string.Empty;
    }

    private static (float Mic, float System) AttributionLevels(AttributionContext context)
    {
        if (!context.AnyLaneStreaming)
        {
            return (context.LastMicrophoneLevel, context.LastSystemLevel);
        }
        return (
            Math.Max(context.CandidatePeakLevel, context.LastMicrophoneLevel),
            Math.Max(context.SpeakerPeakLevel, context.LastSystemLevel));
    }
}
