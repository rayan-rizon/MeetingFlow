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
    public void AnswerCarriesTheMacQuestionLineAboveIt()
    {
        // macOS activeQuestionLine: an 11pt heavy "Q" and the 11.5pt regular question caption on one line above the
        // answer, or "CURRENT ANSWER" when the question is unknown. The legacy hidden placeholder stays
        // empty so nothing else writes a second copy of the question.
        var document = Overlay();
        var placeholder = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "QuestionLine");
        Assert.Equal("Collapsed", placeholder.Attribute("Visibility")?.Value);
        Assert.Empty(placeholder.Elements());

        var question = document.Descendants().Single(e => e.Attribute("Text")?.Value == "{Binding ActiveQuestionLine}");
        Assert.Equal("11.5", question.Attribute("FontSize")?.Value);   // a caption above the answer card
        Assert.Equal("Normal", question.Attribute("FontWeight")?.Value);
        Assert.Equal("2", question.Attribute("MaxLines")?.Value);   // up to two lines directly above the answer
        var marker = document.Descendants().Single(e => e.Attribute("Text")?.Value == "Q" && e.Name.LocalName == "TextBlock");
        Assert.Equal("11", marker.Attribute("FontSize")?.Value);
        Assert.Equal("ExtraBold", marker.Attribute("FontWeight")?.Value);
        var fallback = document.Descendants().Single(e => e.Attribute("Text")?.Value == "CURRENT ANSWER");
        Assert.Equal("{Binding ShowCurrentAnswerLabel, Converter={StaticResource BoolToVisibilityConverter}}", fallback.Attribute("Visibility")?.Value);
    }

    [Fact]
    public void QuestionAndCoverageSitOutsideTheAnswerCardLikeOnMac()
    {
        // macOS activeResponseSection: the question caption is above the raised card, the card holds only the answer,
        // and the coverage footnote follows below it.
        var document = Overlay();
        var card = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "ActiveResponseContent")
            .Ancestors().First(a => a.Name.LocalName == "Border");
        var question = document.Descendants().Single(e => e.Attribute("Text")?.Value == "{Binding ActiveQuestionLine}");
        var covers = document.Descendants().Single(e => e.Attribute("Text")?.Value == "Covers");
        Assert.DoesNotContain(card.Descendants(), e => e == question);
        Assert.DoesNotContain(card.Descendants(), e => e == covers);
        var column = card.Parent!;
        Assert.Same(column, question.Ancestors().First(a => a.Parent == column).Parent);
        var order = column.Elements().ToList();
        var questionIndex = order.IndexOf(question.Ancestors().First(a => a.Parent == column));
        var coversIndex = order.IndexOf(covers.Ancestors().First(a => a.Parent == column));
        Assert.True(questionIndex < order.IndexOf(card) && order.IndexOf(card) < coversIndex);
    }

    [Fact]
    public void StartButtonIsLitFromAboveWithARimAndAShadowLikeMac()
    {
        // macOS Start capsule: state colour + white@0.16 -> clear -> black@0.10 gradient, a 1pt rim of white@0.42 ->
        // white@0.06 -> black@0.18, and a soft shadow in the state colour.
        var document = Overlay();
        var capsule = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "MeetingButtonCapsule");
        var fill = capsule.Descendants().First(e => e.Name.LocalName == "LinearGradientBrush");
        Assert.Equal(new[] { "MeetingButtonBgTop", "MeetingButtonBgMid", "MeetingButtonBgBottom" },
            fill.Elements().Select(e => e.Attribute(X + "Name")?.Value).ToArray());
        var rim = capsule.Elements().Single(e => e.Name.LocalName == "Border.BorderBrush").Elements().Single();
        var stops = rim.Elements().Select(e => e.Attribute("Color")!.Value).ToArray();
        Assert.Equal("#6BFFFFFF", stops[0]);   // white@0.42
        Assert.Equal("#0FFFFFFF", stops[1]);   // white@0.06
        Assert.Equal("#2E000000", stops[2]);   // black@0.18
        Assert.Contains(document.Descendants(), e => e.Attribute(X + "Name")?.Value == "MeetingButtonShadowHost");
    }

    [Fact]
    public void StartAndTranscriptShortcutsAreDrawnAsTwoKeys()
    {
        // Modifiers on one cap and the key on the next ("Ctrl+Alt" "G"), not one long "Ctrl+Alt+G" label.
        var document = Overlay();
        var start = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "MeetingButtonKeycap");
        var transcript = document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == "TranscriptKeycap");
        Assert.Equal("KeycapPair", start.Name.LocalName);
        Assert.Equal("KeycapPair", transcript.Name.LocalName);
        Assert.Equal("{Binding StartStopKeyLabel}", start.Attribute("Label")?.Value);
        Assert.Equal("{Binding ToggleKeyLabel}", transcript.Attribute("Label")?.Value);
    }

    [Fact]
    public void RefineChipsUseTheMacCapsuleFillAndStroke()
    {
        // macOS InteractionBubblesView chip: Capsule fill primary@0.07 (0.12 hovered), stroke primary@0.16.
        var style = Overlay().Descendants().Single(e => e.Attribute(X + "Key")?.Value == "OverlayIntentChipStyle");
        var setters = style.Elements().Where(e => e.Name.LocalName == "Setter")
            .ToDictionary(e => e.Attribute("Property")!.Value, e => e.Attribute("Value")?.Value);
        Assert.Equal("#12FFFFFF", setters["Background"]);
        Assert.Equal("#29FFFFFF", setters["BorderBrush"]);
    }

    [Fact]
    public void RefineChipsUseMacDimensionsAndSwapIconForShortcutInOneSlot()
    {
        var document = Overlay();
        var style = document.Descendants().Single(e => e.Attribute(X + "Key")?.Value == "OverlayIntentChipStyle");
        var setters = style.Elements().Where(e => e.Name.LocalName == "Setter")
            .ToDictionary(e => e.Attribute("Property")!.Value, e => e.Attribute("Value")?.Value);
        Assert.Equal("22", setters["Height"]);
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
