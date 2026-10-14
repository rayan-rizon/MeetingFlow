using System.Reflection;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

[CollectionDefinition("HistoryUndo", DisableParallelization = true)]
public sealed class HistoryUndoCollection { }

[Collection("HistoryUndo")]
public sealed class HistoryUndoTests
{
    [Fact]
    public void ClearAndUndoRestoresConversationGroundingAndReportAnswers()
    {
        using var manager = new WindowsResponseManager(null!, null!);
        var context = ConversationContextManager.Shared;
        var existing = context.History.ToArray();
        try
        {
            context.Clear();
            var question = new ConversationTurn { Text = "How do two payment workers share an idempotency key?", Category = "Technical", AiResponse = "Use a transaction and a unique constraint." };
            var candidate = new ConversationTurn { Speaker = "candidate", Text = "I would store the key in the same transaction." };
            var turns = (List<ConversationTurn>)typeof(WindowsResponseManager).GetField("_sessionTurns", BindingFlags.NonPublic | BindingFlags.Instance)!.GetValue(manager)!;
            turns.Add(question);
            turns.Add(candidate);
            context.RestoreHistory(turns);
            var undo = manager.CaptureHistoryUndo();
            manager.Clear();
            Assert.Empty(context.History);
            Assert.Empty(turns);
            context.AddTurn(new ConversationTurn { Text = "A different question after clear." });
            undo();
            Assert.Equal(new[] { question.Text, candidate.Text }, context.History.Select(t => t.Text));
            Assert.Equal(question.AiResponse, turns[0].AiResponse);
            Assert.Equal("candidate", turns[1].Speaker);
            Assert.Equal(question.Id, context.History[0].Id);
        }
        finally { context.RestoreHistory(existing); }
    }
}
