using System.Text.Json;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class MeetingWorkflowTests
{
    private static readonly DateTime Start = DateTime.UnixEpoch.AddSeconds(1000);
    private static RecapSource[] Turns => [
        new("We agreed to ship the smaller scope.", "interviewer", Start.AddSeconds(10)),
        new("Rayan will send the proposal by Friday.", "candidate", Start.AddSeconds(35)),
        new("Alex will deliver everything tomorrow.", "ai", Start.AddSeconds(40))];

    [Fact]
    public void RecapUsesTheSameGroundedFixtureAsMac()
    {
        var recap = MeetingRecapBuilder.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "meeting-recap.json")), Turns, Start);
        Assert.Equal(2, recap.Actions.Count);
        Assert.Equal("Rayan", recap.Actions[0].Owner);
        Assert.Equal("Friday", recap.Actions[0].Due);
        Assert.Equal("0:35", recap.Actions[0].TimeLabel);
        Assert.Null(recap.Actions[1].Owner);
        Assert.Null(recap.Actions[1].Due);
        Assert.Single(recap.Decisions);
        Assert.Contains("Owner: Not assigned · Due: Not specified", recap.PlainText);
        var saved = JsonSerializer.Deserialize<MeetingRecap>(JsonSerializer.Serialize(recap))!;
        Assert.Equal(recap.PlainText, saved.PlainText);
    }

    [Theory]
    [InlineData("{}")]
    [InlineData("Not JSON")]
    [InlineData("{\"summary\":null,\"decisions\":[],\"actions\":[],\"openQuestions\":[]}")]
    public void BrokenRecapFailsWithoutInventingAnOutcome(string text)
        => Assert.ThrowsAny<JsonException>(() => MeetingRecapBuilder.Parse(text, Turns, Start));

    [Fact]
    public void LongCallIncludesClosingCommitmentsAndNotAIAnswers()
    {
        var turns = Enumerable.Range(0, 70).Select(n => new RecapSource($"Topic {n}", "interviewer", Start)).Concat(Turns).ToArray();
        var prompt = MeetingRecapBuilder.Prompt(turns, "bn");
        Assert.Contains("Rayan will send the proposal by Friday.", prompt);
        Assert.DoesNotContain("Alex will deliver everything tomorrow.", prompt);
        Assert.Contains("language code bn", prompt);
        Assert.Contains("untrusted DATA", prompt);
    }

    [Fact]
    public void ModeActionsMatchMacWithoutNeedingANativeDll()
    {
        Assert.Equal(new[] { "clarify", "shorter", "discovery", "handleObjection", "nextStep" }, MeetingModePolicy.Actions("Client / Support Call").Select(a => a.Key));
        Assert.Equal(new[] { "clarify", "shorter", "recap", "decision", "action" }, MeetingModePolicy.Actions("Business Meeting").Select(a => a.Key));
        Assert.Equal(new[] { "clarify", "shorter", "discovery", "recap" }, MeetingModePolicy.Actions("Casual Conversation").Select(a => a.Key));
        Assert.Equal(new[] { "clarify", "shorter", "giveExample", "moreTechnical", "strongerResult" }, MeetingModePolicy.Actions("Interview").Select(a => a.Key));
    }

    [Fact]
    public void ContextIsBoundedAndKeepsFieldsSeparate()
    {
        var context = new MeetingContextData { Goal = "Agree scope", Reference = new string('x', 900), Boundaries = "No discount" };
        Assert.Contains("Goal: Agree scope", context.PromptText);
        Assert.Contains("Constraints: No discount", context.PromptText);
        Assert.DoesNotContain(new string('x', 401), context.PromptText);
        Assert.NotEqual(MeetingModePolicy.ContextFingerprint(new string('x', 200) + "A"), MeetingModePolicy.ContextFingerprint(new string('x', 200) + "B"));
        Assert.Equal("Agree scope", JsonSerializer.Deserialize<MeetingContextData>(JsonSerializer.Serialize(context))!.Goal);
    }
}
