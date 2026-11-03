using System.Text.RegularExpressions;
using System.Xml.Linq;
using MeetingFlow.WinUI.Models;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>The answer controls added with macOS AnswerControls.swift.</summary>
public sealed class AnswerControlsParityTests
{
    private static readonly string[] Tones =
        ["Formal & Professional", "Friendly & Casual", "Highly Technical", "Executive/Strategic", "Balanced"];

    [Fact]
    public void StylePreviewFollowsLengthAndBullets()
    {
        var concise = ResponseStyleSample.Make("Balanced", "Concise & Direct", false, true);
        var full = ResponseStyleSample.Make("Balanced", "Comprehensive", false, true);
        Assert.True(concise.Answer.Length < full.Answer.Length);
        var bulleted = ResponseStyleSample.Make("Balanced", "Detailed & Thorough", true, true);
        Assert.Equal(2, bulleted.Answer.Split('\n').Count(line => line.StartsWith("• ")));
        Assert.NotEqual(concise.Question, ResponseStyleSample.Make("Balanced", "Concise & Direct", false, false).Question);
    }

    [Fact]
    public void EveryToneHasItsOwnPreview()
    {
        var answers = Tones.Select(tone => ResponseStyleSample.Make(tone, "Detailed & Thorough", false, true).Answer).ToHashSet();
        Assert.Equal(Tones.Length, answers.Count);
    }

    [Theory]
    [InlineData("\n")]
    [InlineData("\r\n")]
    public void StylePreviewTextMatchesMacOS(string lineEnding)
    {
        var swift = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "MacSource", "ResponseStylePreview.swift")).ReplaceLineEndings(lineEnding);
        var matches = Regex.Matches(swift, "^\\s+\"([^\"]+)\",\\r?$", RegexOptions.Multiline);
        Assert.Equal(50, matches.Count); // 5 tones × 5 sentences × interview and meeting
        var macSentences = matches.Select(match => match.Groups[1].Value).ToHashSet();
        foreach (var tone in Tones)
            foreach (var interview in new[] { true, false })
                foreach (var sentence in ResponseStyleSample.Make(tone, "Comprehensive", false, interview).Answer.Split(". ", StringSplitOptions.RemoveEmptyEntries))
                    Assert.Contains(macSentences, mac => mac.StartsWith(sentence.TrimEnd('.'), StringComparison.Ordinal));
    }

    [Fact]
    public void OverlayOffersEveryAnswerControl()
    {
        var xaml = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        var names = xaml.Descendants().Select(element => element.Attribute(x + "Name")?.Value).Where(name => name is not null).ToHashSet();
        Assert.Contains("QuestionCorrectionBox", names);
        Assert.Contains("AnswerNoteBox", names);
        // One composer: Answer now and Select area live with the input, not in a bar above the transcript.
        Assert.Contains("AnswerNowButton", names);
        Assert.Contains("SelectAreaButton", names);
        Assert.Contains("QuickSettingsButton", names);
        Assert.DoesNotContain("ReplyModeButton", names);
        var bindings = xaml.Descendants().Attributes().Select(attribute => attribute.Value).ToArray();
        Assert.Contains("{Binding ShowAnswerPager, Converter={StaticResource BoolToVisibilityConverter}}", bindings);
        Assert.Contains("{Binding HighlightKeyLines}", bindings);
        Assert.Contains("{Binding MeetingActionChips}", bindings);
        // The bottom navigation row was collapsed and unreachable; the pager replaced it.
        Assert.DoesNotContain(xaml.Descendants(), element => element.Attribute("Text")?.Value == "{Binding ResponseIndexText}");
    }
}
