using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>The answer controls added with macOS AnswerControls.swift.</summary>
public sealed class AnswerControlsParityTests
{
    [Fact]
    public void OverlayOffersEveryAnswerControl()
    {
        var xaml = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        var names = xaml.Descendants().Select(element => element.Attribute(x + "Name")?.Value).Where(name => name is not null).ToHashSet();
        Assert.Contains("QuestionCorrectionBox", names);
        Assert.Contains("AnswerNoteBox", names);
        // One line (macOS AnswerComposer): the input, a screenshot button, quick settings, Send.
        // Answer now lives on the control bar.
        Assert.DoesNotContain("AnswerNowButton", names);
        Assert.Contains("SelectAreaButton", names);
        Assert.Contains("LiveAnswerButton", names);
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
