using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;
namespace MeetingFlow.Tests;
public sealed class HistoryTranscriptTests
{
    [Fact] public void LegacyAttachedAnswerIsDisplayedWithoutChangingSession()
    {
        var turns = new[] { new ConversationTurn { Speaker = "interviewer", Text = "Question", AiResponse = "Answer" }, new ConversationTurn { Speaker = "candidate", Text = "My answer" } };
        var display = HistoryTranscript.Expand(turns);
        Assert.Equal(new[] { "interviewer", "ai", "candidate" }, display.Select(t => t.Speaker));
        Assert.Equal("Answer", display[1].Text); Assert.Equal(2, turns.Length);
    }
    [Fact] public void ExplicitAiTurnIsNotDuplicated()
    {
        var display = HistoryTranscript.Expand([new() { Speaker = "interviewer", Text = "Question", AiResponse = "Answer" }, new() { Speaker = "ai", Text = "Answer" }]);
        Assert.Equal(2, display.Count);
    }
}
