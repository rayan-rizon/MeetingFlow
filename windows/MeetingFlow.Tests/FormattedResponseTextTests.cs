using MeetingFlow.WinUI.Controls;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class FormattedResponseTextTests : IClassFixture<WindowsAppRuntimeFixture>
{
    [Theory]
    [InlineData("- First", "First", true)]
    [InlineData("  • First  ", "First", true)]
    [InlineData("12. First", "First", true)]
    [InlineData("* First", "* First", false)]
    [InlineData("  Plain  ", "  Plain", false)]
    [InlineData("state-of-the-art", "state-of-the-art", false)]
    public void DisplayTextPreservesCurrentMarkersAndWhitespace(string input, string expected, bool bullet)
    {
        Assert.Equal(expected, FormattedResponseText.DisplayText(input, out var actual));
        Assert.Equal(bullet, actual);
    }

    [Theory]
    [InlineData("Start with containment.", 0)]
    [InlineData("- Start with containment.", -1)]
    [InlineData("• Start with containment.", -1)]
    [InlineData("* Start with containment.", -1)]
    [InlineData("1. Start with containment.", -1)]
    [InlineData("**Already bold**", -1)]
    [InlineData("Use `code` here", -1)]
    [InlineData("", -1)]
    public void LeadEmphasisRespectsModelFormatting(string lead, int expected)
    {
        Assert.Equal(expected, FormattedResponseText.LeadLineIndex([lead, "Supporting detail."]));
    }

    [Fact]
    public void LeadEmphasisWaitsForRealFollowingTextAndKeepsTheLengthBoundary()
    {
        Assert.Equal(-1, FormattedResponseText.LeadLineIndex(["Short opening."]));
        Assert.Equal(-1, FormattedResponseText.LeadLineIndex(["Short opening.", " ", ""]));
        Assert.Equal(0, FormattedResponseText.LeadLineIndex([new string('a', 120), "Detail"]));
        Assert.Equal(-1, FormattedResponseText.LeadLineIndex([new string('a', 121), "Detail"]));
    }

    [Fact]
    public void KeyLineOffsetsExcludeLeadingSpacesAndSelectTheFirstExample()
    {
        var lines = new[] { "", "  Start with containment. More supporting information gives the caller enough detail.", "- For example, isolate the host.", "For instance, stop the worker." };
        var result = FormattedResponseText.KeyLines(lines);
        Assert.Equal(2, result.Count);
        Assert.Equal(new FormattedResponseText.KeyLine(1, 2, "Start with containment.".Length, false), result[0]);
        Assert.Equal(new FormattedResponseText.KeyLine(2, 0, "For example, isolate the host.".Length, true), result[1]);
    }

    [Fact]
    public void ExampleOverlappingTheLeadIsSkipped()
    {
        var result = FormattedResponseText.KeyLines(["One example is containment. This explanation provides at least forty more characters of context.", "For example, isolate the host."]);
        Assert.Equal(2, result.Count);
        Assert.False(result[0].IsExample);
        Assert.Equal(1, result[1].Line);
        Assert.True(result[1].IsExample);
    }

    [Fact]
    public void EmptySingleSentenceAndBulletAnswersDoNotInventALead()
    {
        Assert.Empty(FormattedResponseText.KeyLines(["", " "]));
        Assert.Empty(FormattedResponseText.KeyLines(["Just one sentence."]));
        Assert.Empty(FormattedResponseText.KeyLines(["- A bullet.", new string('a', 50)]));
    }
}
