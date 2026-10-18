using System.Text.RegularExpressions;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>macOS ReplyModePolicy.swift parity: the same modes, words and limits.</summary>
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

    [Fact]
    public void LimitsMatchMacOS()
    {
        int Limit(string name) => int.Parse(Regex.Match(Swift, $"{name} = (\\d+)").Groups[1].Value);
        Assert.Equal(Limit("minimumWordsForEverything"), ReplyModePolicy.MinimumWordsForEverything);
        Assert.Equal(Limit("minimumWordsForPauseAnswer"), ReplyModePolicy.MinimumWordsForPauseAnswer);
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
    }

    [Fact]
    public void NoticesMatchMacOS()
    {
        foreach (var notice in new[]
                 {
                     ReplyModePolicy.SkippedNotice(true, 3), ReplyModePolicy.SkippedNotice(false, null),
                 })
            Assert.Contains(notice, Swift);
        Assert.Contains("Answering in 3s if they stay quiet.", ReplyModePolicy.SkippedNotice(false, 3));
    }
}
