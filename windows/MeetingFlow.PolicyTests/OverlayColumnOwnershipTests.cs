using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class OverlayColumnOwnershipTests
{
    private static readonly XNamespace X = "http://schemas.microsoft.com/winfx/2006/xaml";
    private static XDocument Load() => XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));

    [Fact]
    public void PauseIsASeparateLiveMeetingActionAndFooterHasCornerClearance()
    {
        var document = Load();
        var pause = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "PauseMeetingButton");
        Assert.Equal("{Binding TogglePauseCommand}", pause.Attribute("Command")?.Value);
        Assert.Equal("{Binding IsListening, Converter={StaticResource BoolToVisibilityConverter}}", pause.Attribute("Visibility")?.Value);
        var footer = document.Descendants().Single(e => e.Attribute("Visibility")?.Value == "{Binding ShowFooter, Converter={StaticResource BoolToVisibilityConverter}}");
        Assert.Equal("14,4,18,10", footer.Attribute("Margin")?.Value);
    }

    [Fact]
    public void EmptyTranscriptDoesNotDisableStartingANewSession()
    {
        var document = Load();
        var newSession = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "NewSessionButton");
        Assert.Null(newSession.Attribute("IsEnabled"));
        var clear = document.Descendants().Single(e => e.Attribute("ToolTipService.ToolTip")?.Value == "Clear session (you can undo)");
        Assert.Equal("{Binding CanClearSession}", clear.Attribute("IsEnabled")?.Value);
    }

    [Fact]
    public void AnswerActionsAndGuidanceBelongToTheResponseScrollSurface()
    {
        var document = Load();
        var actions = document.Descendants().Where(e => e.Attribute("Click")?.Value == "MeetingAction_Click").ToArray();
        Assert.Single(actions);
        Assert.Equal("{Binding Key}", actions[0].Attribute("Tag")?.Value);
        // A chip's content is its number badge plus the label, so the name is stated explicitly.
        Assert.Equal("{Binding Label}", actions[0].Attribute("AutomationProperties.Name")?.Value);
        Assert.Contains(actions[0].Ancestors(), e => e.Attribute("ItemsSource")?.Value == "{Binding MeetingActionChips}");
        Assert.All(actions, e => Assert.Contains(e.Ancestors(), a => a.Attribute(X + "Name")?.Value == "ResponseScrollViewer"));
        Assert.All(actions, e => Assert.Contains(e.Ancestors(), a => a.Name.LocalName == "ScrollViewer" && a.Attribute("HorizontalScrollMode")?.Value == "Enabled" && a.Attribute("VerticalScrollMode")?.Value == "Disabled"));
        var history = document.Descendants().Single(e => e.Attribute("ItemsSource")?.Value == "{Binding EarlierResponses}");
        Assert.DoesNotContain(history.Ancestors(), e => e.Attribute(X + "Name")?.Value == "ActiveResponseContent");
    }

    [Fact]
    public void ScreenCaptureIsOneButtonWithOptionsNotAWindowList()
    {
        // The window-list flyout and the separate area drag were merged into one picker
        // (macOS parity): the camera opens it directly, and the options flyout holds the
        // other ways in. A list of windows must not come back.
        var document = Load();
        Assert.DoesNotContain(document.Descendants(), e => e.Attribute(X + "Name")?.Value == "CaptureTargetFlyout");
        var camera = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "CaptureWindowButton");
        Assert.Equal("CaptureWindow_Click", camera.Attribute("Click")?.Value);
        var options = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "CaptureOptionsFlyout");
        Assert.Equal("CaptureOptionsFlyout_Opening", options.Attribute("Opening")?.Value);
        Assert.DoesNotContain(options.Descendants(), e => e.Name.LocalName is "ListView" or "ComboBox");
        foreach (var handler in new[] { "CaptureOptionRead_Click", "CaptureOptionStack_Click", "CaptureOptionRecapture_Click", "CaptureOptionReadStack_Click" })
            Assert.Contains(options.Descendants(), e => e.Attribute("Click")?.Value == handler);
        // The stack count sits in its own layer above the button, not inside it.
        var badge = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "CaptureStackBadge");
        Assert.Equal("CaptureOptionsHost", badge.Parent?.Attribute(X + "Name")?.Value);
    }

    [Fact]
    public void ScreenInsightSelectionFollowsTheDisplayedContent()
    {
        var document = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "CodePanelView.xaml"));
        foreach (var (name, state) in new[] { ("ProblemTab", "IsProblemTab"), ("SolutionTab", "IsSolutionTab") })
        {
            var tab = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == name);
            Assert.Equal("RadioButton", tab.Name.LocalName);
            Assert.Equal("CapturePanelTabs", tab.Attribute("GroupName")?.Value);
            Assert.Equal("TabChanged", tab.Attribute("Checked")?.Value);
            Assert.Equal($"{{x:Bind {state}, Mode=OneWay}}", tab.Attribute("IsChecked")?.Value);
        }
    }
}
