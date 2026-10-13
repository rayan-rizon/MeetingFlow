using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class OverlayColumnOwnershipTests
{
    private static readonly XNamespace X = "http://schemas.microsoft.com/winfx/2006/xaml";
    private static XDocument Load() => XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));

    [Fact]
    public void AnswerActionsAndGuidanceBelongToTheResponseScrollSurface()
    {
        var document = Load();
        var actions = document.Descendants().Where(e => e.Attribute("CommandParameter") is not null
            && e.Attribute("Command")?.Value.Contains("RequestIntentResponse") == true).ToArray();
        Assert.Equal(5, actions.Length);
        Assert.All(actions, e => Assert.Contains(e.Ancestors(), a => a.Attribute(X + "Name")?.Value == "ResponseScrollViewer"));
        Assert.All(actions, e => Assert.Contains(e.Ancestors(), a => a.Name.LocalName == "FlowLayoutPanel"));
        var history = document.Descendants().Single(e => e.Attribute("ItemsSource")?.Value == "{Binding EarlierResponses}");
        Assert.DoesNotContain(history.Ancestors(), e => e.Attribute(X + "Name")?.Value == "ActiveResponseContent");
    }

    [Fact]
    public void CaptureListRefreshesAtOpeningAndDoesNotNestAnotherDropdown()
    {
        var capture = Load().Descendants().Single(e => e.Attribute(X + "Name")?.Value == "CaptureTargetFlyout");
        Assert.Equal("CaptureFlyout_Opening", capture.Attribute("Opening")?.Value);
        Assert.Contains(capture.Descendants(), e => e.Name.LocalName == "ListView");
        Assert.DoesNotContain(capture.Descendants(), e => e.Name.LocalName.Contains("ComboBox"));
        Assert.Contains(capture.Descendants(), e => e.Attribute("Click")?.Value == "CaptureSelectedTarget_Click");
    }

    [Fact]
    public void ScreenInsightSelectionFollowsTheDisplayedContent()
    {
        var document = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "CodePanelView.xaml"));
        foreach (var (name, state) in new[] { ("ProblemTab", "IsProblemTab"), ("SolutionTab", "IsSolutionTab") })
        {
            var tab = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == name);
            Assert.Equal("ToggleButton", tab.Name.LocalName);
            Assert.Equal($"{{x:Bind {state}, Mode=OneWay}}", tab.Attribute("IsChecked")?.Value);
        }
    }
}
