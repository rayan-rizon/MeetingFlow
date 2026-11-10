using System.Text.Json;
using MeetingFlow.WinUI.Services;
using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class AnswerLifecycleParityTests
{
    [Fact]
    public async Task RefinementUsesTheMacOSContractFixtures()
    {
        using var json = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "answer-lifecycle.json")));
        var turn = new RefinementTurn("When should we ship the migration?", "en", MeetingType.BusinessMeeting,
            UtteranceIntent.Question, QuestionCategory.Technical, ResponseBand.Short, 10);
        foreach (var scenario in json.RootElement.EnumerateArray())
        {
            var lifecycle = new AnswerLifecycle(); var id = Guid.NewGuid(); lifecycle.Begin(id);
            if (scenario.GetProperty("spent").GetBoolean()) await lifecycle.RetryAsync(id, () => Task.FromResult<string?>("already spent"));
            bool[] flags = [];
            bool shown = scenario.TryGetProperty("shown", out var shownValue) && shownValue.GetBoolean();
            var result = await lifecycle.RefineAsync(id, new(
                Assess(scenario.GetProperty("text").GetString()!, scenario.GetProperty("penalty").GetSingle(), shown), turn,
                text => Assess(text, shown: shown), retry => {
                    flags = [retry.forceRelevance, retry.forcePlainLanguage, retry.forceTextCleanup, retry.forceContinuation, retry.forceFactAccuracy];
                    return Task.FromResult(scenario.GetProperty("retry").GetString());
                }));
            Assert.Equal(scenario.GetProperty("expected").GetString(), result?.Text);
            Assert.Equal(scenario.GetProperty("flags").EnumerateArray().Select(value => value.GetBoolean()), flags);
        }
    }

    private static RefinementAnswer Assess(string text, float penalty = 0, bool shown = false) => new(text,
        new ResponseQualityScore(0.85f, 0, 0, 0, 0, penalty, 0, 0, 0), false, text.Contains("59%"), shown);
}
