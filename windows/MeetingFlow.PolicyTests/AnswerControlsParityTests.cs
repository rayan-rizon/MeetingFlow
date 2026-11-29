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

        // Refined Copy button mirrors macOS hasCopyableResponse gate and "Copied" confirmation label.
        var copyButton = xaml.Descendants().Single(e => e.Attribute(x + "Name")?.Value == "RefinedCopyButton");
        Assert.Equal("{Binding HasCopyableResponse, Converter={StaticResource BoolToVisibilityConverter}}",
            copyButton.Attribute("Visibility")?.Value);
        Assert.Contains(copyButton.Descendants(), e => e.Attribute(x + "Name")?.Value == "RefinedCopyLabel");

        // QuickSettingsFlyout opens explicitly via QuickSettingsButton_Click anchored to AnswerNoteBorder (never overlapping).
        var quickSettings = xaml.Descendants().Single(e => e.Attribute(x + "Name")?.Value == "QuickSettingsButton");
        Assert.Equal("QuickSettingsButton_Click", quickSettings.Attribute("Click")?.Value);
    }

    [Fact]
    public void PausedStateShowsPausedNotListeningAcrossBothPlatforms()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Components", "TranscriptPanelView.swift")))
            root = root.Parent;
        Assert.NotNull(root);

        var vmSource = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "ViewModels", "OverlayViewModel.cs"));
        var tickerCs = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.TranscriptTicker.cs"));
        var macPanel = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Components", "TranscriptPanelView.swift"));

        Assert.Contains("TranscriptTickerEmptyText", vmSource);
        Assert.Contains("IsUserPaused ? \"Paused\" :", vmSource);
        Assert.Contains("ViewModel.TranscriptTickerEmptyText", tickerCs);
        Assert.Contains("if isPaused { return \"Paused\" }", macPanel);
        Assert.Contains("stt.isListening && !stt.isPaused", macPanel);
    }
}
