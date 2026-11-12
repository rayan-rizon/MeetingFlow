using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>The answer-first overlay (macOS OverlayAnswerFocusTests parity).</summary>
public sealed class OverlayAnswerFocusTests
{
    [Fact]
    public void MeetingBarAndOverlayFollowTheMoment()
    {
        var xaml = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var bindings = xaml.Descendants().Attributes().Select(attribute => attribute.Value).ToArray();
        // In a meeting the header row returns only when something needs attention.
        Assert.Contains("{Binding ShowHeaderStatus, Converter={StaticResource BoolToVisibilityConverter}}", bindings);
        Assert.Contains("{Binding ShowTranscriptTicker, Converter={StaticResource BoolToVisibilityConverter}}", bindings);
        // The coverage line lists every part with its state (Context, Action, Result).
        Assert.Contains("{Binding LiveAssist.CoverageItems}", bindings);
        Assert.Contains("{Binding LiveDotOpacity}", bindings);
        // Every refine chip stays on the row: no "More" menu.
        Assert.DoesNotContain(bindings, value => value.Contains("MoreMeetingActionChips"));
        XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        // Large text and Glance sit on the live bar.
        var toggles = xaml.Descendants().Single(element => element.Attribute(x + "Name")?.Value == "LiveReadingToggles");
        Assert.Contains(toggles.Descendants(), element => element.Attribute("Command")?.Value == "{Binding ToggleFocusCommand}");
        Assert.Contains(toggles.Descendants(), element => element.Attribute("Command")?.Value == "{Binding ToggleGlanceCommand}");
        // The live capsule no longer carries a level meter next to the dot.
        var capsule = xaml.Descendants().Single(element => element.Attribute(x + "Name")?.Value == "LiveStatusCapsule");
        Assert.DoesNotContain(capsule.Descendants(), element => element.Name.LocalName == "AudioLevelBars");
        // Outside a meeting Screen sits on the bar with the toggles, and the old toolbar capsule
        // (the one holding search) is collapsed.
        Assert.Contains(toggles.Descendants(), element => element.Attribute(x + "Name")?.Value == "IdleScreenButton");
        var searchButton = xaml.Descendants().Single(element => element.Attribute("Command")?.Value == "{Binding ToggleSearchCommand}");
        Assert.Contains(searchButton.Ancestors(), element => element.Attribute("Visibility")?.Value == "Collapsed");
        // The composer's side buttons fade (OpacityTransition) instead of collapsing.
        Assert.Contains(xaml.Descendants(), element => element.Name.LocalName == "Button.OpacityTransition");
        // "···" holds no Search row.
        Assert.DoesNotContain(xaml.Descendants(), element => element.Attribute("AutomationProperties.Name")?.Value == "Search Transcript");
    }

    [Fact]
    public void MeetingHintStripListsOnlyTheKeysThatMatter()
    {
        var titles = MeetingFlow.WinUI.Services.ShortcutCatalog.HintStrip(isMeeting: true, isWriting: false).Select(hint => hint.Title).ToArray();
        foreach (var title in new[] { "Read screen", "Show / hide", "Pause" })
            Assert.Contains(title, titles);
        // Scroll, earlier answers and Key points are in the cheat sheet, not over the composer.
        Assert.DoesNotContain("Key points", titles);
    }
}
