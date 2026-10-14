using System;
using System.Collections.Generic;
using MeetingFlow.WinUI.Services;
namespace MeetingFlow.WinUI.Models;
public static class HistoryTranscript
{
    /// <summary>Older Windows sessions store AI text on the question; show it without mutating saved history.</summary>
    public static IReadOnlyList<ConversationTurn> Expand(IReadOnlyList<ConversationTurn> turns)
    {
        var result = new List<ConversationTurn>();
        for (int i = 0; i < turns.Count; i++)
        {
            var turn = turns[i]; result.Add(turn);
            if (string.IsNullOrWhiteSpace(turn.AiResponse) || turn.Speaker == "ai") continue;
            if (i + 1 < turns.Count && turns[i + 1].Speaker == "ai" && turns[i + 1].Text.Trim() == turn.AiResponse.Trim()) continue;
            result.Add(new ConversationTurn { Speaker = "ai", Text = turn.AiResponse, Timestamp = turn.Timestamp,
                Category = turn.Category, DetectedLanguage = turn.DetectedLanguage });
        }
        return result;
    }
}
