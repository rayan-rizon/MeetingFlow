using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// macOS ReplyModePolicy.swift parity: the same modes and titles, and both platforms take
/// the decisions from the shared core (<c>reply_mode.rs</c>) rather than a copy.
/// </summary>
public sealed class ReplyModeParityTests
{
    private static readonly string Swift = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "MacSource", "ReplyModePolicy.swift"));

    [Fact]
    public void TitlesAndStoredValuesMatchMacOS()
    {
        foreach (var mode in ReplyModePolicy.Modes)
        {
            Assert.Contains($"\"{ReplyModePolicy.Title(mode)}\"", Swift);
            Assert.Equal(mode, ReplyModePolicy.Parse(ReplyModePolicy.Key(mode)));
        }
        Assert.Contains("case questions", Swift);
        Assert.Contains("case everything", Swift);
        Assert.Contains("case onRequest", Swift);
        Assert.Equal(ReplyMode.Questions, ReplyModePolicy.Parse("nonsense"));
        Assert.Equal(ReplyMode.Questions, ReplyModePolicy.Parse(null));
    }

    [Theory]
    [InlineData("autoReplyAnswersAutomatically")]
    [InlineData("autoReplyAllowsSpeculation")]
    [InlineData("autoReplyBypassesRouting")]
    [InlineData("autoReplyWaitsForPause")]
    [InlineData("autoReplyPauseAnswerStillValid")]
    [InlineData("autoReplySkippedNotice")]
    public void MacOSTakesEachDecisionFromTheSharedCore(string function)
        => Assert.Contains($"MeetingFlowCore.{function}(", Swift);

    [Fact]
    public void LimitsAreTheSharedCoresBoundaries()
    {
        // Everything: three words or more; Answer after a pause: four or more.
        Assert.True(ReplyModePolicy.BypassesRouting(ReplyMode.Everything, true, false, 3));
        Assert.False(ReplyModePolicy.BypassesRouting(ReplyMode.Everything, true, false, 2));
        Assert.True(ReplyModePolicy.WaitsForPause(ReplyMode.Questions, true, true, 4));
        Assert.False(ReplyModePolicy.WaitsForPause(ReplyMode.Questions, true, true, 3));
        Assert.Equal(new[] { 2.0, 3.0, 5.0 }, ReplyModePolicy.PauseChoices);
        Assert.Equal(3, ReplyModePolicy.ValidPauseSeconds(7));
        Assert.Equal(5, ReplyModePolicy.ValidPauseSeconds(5));
    }

    [Fact]
    public void OnlyWhenIAskAnswersNothingOnItsOwn()
    {
        Assert.False(ReplyModePolicy.AnswersAutomatically(ReplyMode.OnRequest));
        Assert.False(ReplyModePolicy.AllowsSpeculation(ReplyMode.OnRequest));
        Assert.True(ReplyModePolicy.AnswersAutomatically(ReplyMode.Questions));
    }

    [Fact]
    public void EverythingSkipsAcknowledgementsAndUnattributedMicrophone()
    {
        Assert.True(ReplyModePolicy.BypassesRouting(ReplyMode.Everything, true, false, 12));
        Assert.False(ReplyModePolicy.BypassesRouting(ReplyMode.Everything, true, false, 2));
        Assert.False(ReplyModePolicy.BypassesRouting(ReplyMode.Everything, true, true, 12));
        Assert.False(ReplyModePolicy.BypassesRouting(ReplyMode.Everything, false, false, 12));
        Assert.False(ReplyModePolicy.BypassesRouting(ReplyMode.Questions, true, false, 12));
    }

    [Fact]
    public void PauseAnswerRules()
    {
        Assert.True(ReplyModePolicy.WaitsForPause(ReplyMode.Questions, true, true, 8));
        Assert.False(ReplyModePolicy.WaitsForPause(ReplyMode.Questions, false, true, 8));
        Assert.False(ReplyModePolicy.WaitsForPause(ReplyMode.Everything, true, true, 8));
        const string skipped = "So walk me through your last project";
        Assert.True(ReplyModePolicy.PauseAnswerStillValid(skipped, "Okay. " + skipped, true, false, false));
        Assert.False(ReplyModePolicy.PauseAnswerStillValid(skipped, "Something new", true, false, false));
        Assert.False(ReplyModePolicy.PauseAnswerStillValid(skipped, skipped, false, false, false));
        Assert.False(ReplyModePolicy.PauseAnswerStillValid(skipped, skipped, true, true, false));
        Assert.False(ReplyModePolicy.PauseAnswerStillValid(skipped, skipped, true, false, true));
        // macOS rule, now shared: the same turn still counts after its words were rewritten.
        var turn = Guid.NewGuid();
        Assert.True(ReplyModePolicy.PauseAnswerStillValid(skipped, "So walk me through it", true, false, false, turn, turn));
        Assert.False(ReplyModePolicy.PauseAnswerStillValid(skipped, "So walk me through it", true, false, false, turn, Guid.NewGuid()));
    }

    [Fact]
    public void NoticesComeFromTheSharedCore()
    {
        Assert.Equal("Waiting for them to finish the question…", ReplyModePolicy.SkippedNotice(true, 3));
        Assert.Equal("Not a question, so no answer. Press Answer now if you want one.", ReplyModePolicy.SkippedNotice(false, null));
        Assert.Equal("Not a question. Answering in 3s if they stay quiet.", ReplyModePolicy.SkippedNotice(false, 3));
    }
}
