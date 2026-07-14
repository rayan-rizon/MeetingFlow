using System;
using System.Collections.Generic;
using System.Linq;
using MeetingFlow.WinUI.Models;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using CoreSilenceKind = uniffi.meeting_flow_core.SilenceSuggestionKind;
using CoreTurn = uniffi.meeting_flow_core.ConversationTurn;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Predicts contextually relevant follow-up questions from the candidate's
/// perspective. Thin façade over the shared Rust core (follow_up_predictor.rs
/// + follow_up_context.rs) — the rule engine is identical on macOS.
/// </summary>
public sealed class FollowUpPredictor
{
    public sealed record SilenceSuggestion(string Text, SilenceSuggestionKind Kind);

    public enum SilenceSuggestionKind
    {
        Question,
        Reply,
        Clarification
    }

    public static readonly FollowUpPredictor Shared = new();

    private FollowUpPredictor()
    {
    }

    /// <summary>Predict the top follow-up questions a candidate might ask.</summary>
    public List<string> Predict(
        IReadOnlyList<ConversationTurn> history,
        string role,
        string meetingType,
        string companyName,
        int maxResults = AppConfig.PrefetchMaxConcurrent)
    {
        var snapshot = CoreMethods.BuildFollowUpSnapshot(ToCoreTurns(history), 0);
        return CoreMethods.PredictFollowUps(
                snapshot,
                categoryHint: null,
                role: role ?? string.Empty,
                meetingType: CoreMethods.ParseMeetingTypeLabel(meetingType ?? string.Empty),
                maxResults: (uint)Math.Max(maxResults, 0))
            .ToList();
    }

    /// <summary>Predict silence-time suggestions (replies, clarifications, questions).</summary>
    public List<SilenceSuggestion> PredictSilence(
        IReadOnlyList<ConversationTurn> history,
        string role,
        string meetingType,
        int maxResults = AppConfig.PrefetchMaxConcurrent)
    {
        var snapshot = CoreMethods.BuildFollowUpSnapshot(ToCoreTurns(history), 0);
        return CoreMethods.PredictSilenceSuggestions(
                snapshot,
                role: role ?? string.Empty,
                meetingType: CoreMethods.ParseMeetingTypeLabel(meetingType ?? string.Empty),
                maxResults: (uint)Math.Max(maxResults, 0))
            .Select(s => new SilenceSuggestion(s.text, ToKind(s.kind)))
            .ToList();
    }

    private static SilenceSuggestionKind ToKind(CoreSilenceKind kind) => kind switch
    {
        CoreSilenceKind.Reply => SilenceSuggestionKind.Reply,
        CoreSilenceKind.Clarification => SilenceSuggestionKind.Clarification,
        _ => SilenceSuggestionKind.Question
    };

    private static List<CoreTurn> ToCoreTurns(IReadOnlyList<ConversationTurn> history) =>
        history
            .Select(turn => CoreMappings.ToCoreTurn(
                turn.Text,
                ParseSpeaker(turn.Speaker),
                turn.Confidence,
                turn.DetectedLanguage,
                turn.Category ?? "unknown",
                turn.UtteranceIntent ?? "unknown"))
            .ToList();

    private static SpeakerLabel ParseSpeaker(string? speaker) => speaker?.ToLowerInvariant() switch
    {
        "interviewer" => SpeakerLabel.Interviewer,
        "candidate" => SpeakerLabel.Candidate,
        "ai" => SpeakerLabel.Ai,
        _ => SpeakerLabel.Unknown
    };
}
