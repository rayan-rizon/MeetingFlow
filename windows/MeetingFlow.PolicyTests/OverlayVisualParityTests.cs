using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class OverlayVisualParityTests
{
    private static readonly XNamespace X = "http://schemas.microsoft.com/winfx/2006/xaml";
    private static XDocument Overlay() => XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));

    [Fact]
    public void RequestedToolbarHasNoSearchOrDestructiveClearIcons()
    {
        var buttons = Overlay().Descendants().Where(e => e.Name.LocalName == "Button").ToArray();
        Assert.DoesNotContain(buttons, e => e.Attribute("AutomationProperties.Name")?.Value == "Clear session");
        Assert.DoesNotContain(buttons, e => e.Attribute("Command")?.Value == "{Binding ToggleSearchCommand}"
            && e.Attribute("IsEnabled")?.Value == "{Binding HasTranscriptContent}");
        Assert.Contains(buttons, e => e.Attribute(X + "Name")?.Value == "NewSessionButton");
    }

    [Fact]
    public void AnswerHasNoDuplicatedQuestionOrInventedPanelTitle()
    {
        var document = Overlay();
        Assert.DoesNotContain(document.Descendants(), e => e.Attribute("Text")?.Value == "CURRENT ANSWER");
        var question = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "QuestionLine");
        Assert.Equal("Collapsed", question.Attribute("Visibility")?.Value);
        Assert.Empty(question.Elements());
    }

    [Fact]
    public void RefineChipsUseMacDimensionsAndSwapIconForShortcutInOneSlot()
    {
        var document = Overlay();
        var style = document.Descendants().Single(e => e.Attribute(X + "Key")?.Value == "OverlayIntentChipStyle");
        var setters = style.Elements().Where(e => e.Name.LocalName == "Setter")
            .ToDictionary(e => e.Attribute("Property")!.Value, e => e.Attribute("Value")?.Value);
        Assert.Equal("26", setters["Height"]);
        Assert.Equal("11,0", setters["Padding"]);
        Assert.Equal("11", setters["FontSize"]);
        var chips = document.Descendants().Single(e => e.Attribute("ItemsSource")?.Value == "{Binding MeetingActionChips}");
        var icon = chips.Descendants().Single(e => e.Attribute("Glyph")?.Value == "{Binding Icon}");
        Assert.Equal("9.5", icon.Attribute("FontSize")?.Value);
        Assert.Equal("{Binding IconOpacity}", icon.Attribute("Opacity")?.Value);
        Assert.Equal("14", icon.Parent!.Attribute("Width")?.Value);
        Assert.Contains(icon.Parent.Descendants(), e => e.Attribute("Opacity")?.Value == "{Binding NumberOpacity}");
    }
}
