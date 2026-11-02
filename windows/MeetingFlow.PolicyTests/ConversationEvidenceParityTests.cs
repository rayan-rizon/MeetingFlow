using System.Text.Json;
using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class ConversationEvidenceParityTests
{
    [Fact]
    public void ScenarioEvidenceSurvivesTheTwentyTurnDisplayWindowAcrossLanguages()
    {
        using var json = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "conversation-context.json")));
        foreach (var scenario in json.RootElement.EnumerateArray())
        {
            using var context = new ContextManager();
            var history = new List<ConversationTurn>();
            var constraint = scenario.GetProperty("constraint").GetString()!;
            for (int index = 0; index < 32; index++)
            {
                var turn = Turn(index == 0 ? constraint : scenario.GetProperty("detail").GetString()!, index);
                context.ObserveTurn(turn);
                history.Add(turn);
            }
            context.SetHistorySnapshot(history.Skip(12).ToList(), null);
            var snapshot = context.ConversationSnapshot(Turn(scenario.GetProperty("question").GetString()!, 40), 4_000);
            Assert.Contains(snapshot.turns, turn => turn.text == constraint);
            Assert.False(snapshot.incomplete);
        }
    }

    [Fact]
    public void ChangedInterviewerEvidenceInvalidatesButCandidateAnswerDoesNot()
    {
        using var context = new ContextManager();
        var question = Turn("What approach would you recommend?", 1);
        context.ObserveTurn(question);
        var snapshot = context.ConversationSnapshot(question, 4_000);
        context.ObserveTurn(Turn("I would begin with a prototype.", 2) with { speaker = SpeakerLabel.Candidate });
        Assert.True(context.SnapshotIsCurrent(question, snapshot));
        context.ObserveTurn(Turn("Assume the device is offline.", 3));
        Assert.False(context.SnapshotIsCurrent(question, snapshot));
    }

    private static ConversationTurn Turn(string text, int index) => new(index.ToString(), SpeakerLabel.Interviewer,
        text, index * 1_000, 0.95f, "en", QuestionCategory.Unknown, UtteranceIntent.Statement);
}
