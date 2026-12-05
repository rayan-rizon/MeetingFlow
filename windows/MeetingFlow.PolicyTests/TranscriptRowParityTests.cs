using System.Globalization;
using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// The live transcript rows and their tags follow macOS TranscriptRowHeader / liveTag. The Windows rows
/// once carried three always-visible default-style text buttons ("Name speaker", "Ask AI", "Fix") that
/// drew as tall ovals, and a "LIVE" tag whose corner radius was larger than half its height.
public sealed class TranscriptRowParityTests
{
    private static readonly XNamespace X = "http://schemas.microsoft.com/winfx/2006/xaml";
    private static XDocument Overlay() => XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));

    private static XElement Named(XDocument document, string name) =>
        document.Descendants().Single(e => e.Attribute(X + "Name")?.Value == name);

    [Fact]
    public void RowToolsAreHoverIconsNotTextButtons()
    {
        var document = Overlay();
        var actions = Named(document, "TranscriptActions");
        Assert.Equal("0", actions.Attribute("Opacity")?.Value);   // shown on hover, like macOS
        var buttons = actions.Elements().Where(e => e.Name.LocalName == "Button").ToArray();
        Assert.Equal(new[] { "FixTranscriptLine_Click", "NameSpeaker_Click", "AskAI_Click", "TogglePinLine_Click" },
            buttons.Select(b => b.Attribute("Click")?.Value).ToArray());
        foreach (var button in buttons)
        {
            Assert.Null(button.Attribute("Content"));               // icon only
            Assert.Equal("{StaticResource CircleHoverButtonStyle}", button.Attribute("Style")?.Value);
            Assert.Equal("22", button.Attribute("Width")?.Value);    // macOS actionButton frame 22x20
            Assert.Equal("20", button.Attribute("Height")?.Value);
            Assert.False(string.IsNullOrEmpty(button.Attribute("AutomationProperties.Name")?.Value));
        }
        // No row button anywhere else in the transcript template still shows a text label.
        var identity = Named(document, "TranscriptIdentity");
        Assert.DoesNotContain(identity.Descendants(), e => e.Name.LocalName == "Button" && e.Attribute("Content") is not null);
    }

    [Fact]
    public void RowNameIsTheMacTitleNotAnUppercaseCaption()
    {
        var caption = Named(Overlay(), "SpeakerCaption");
        Assert.Equal("11", caption.Attribute("FontSize")?.Value);
        Assert.Equal("SemiBold", caption.Attribute("FontWeight")?.Value);
        Assert.Null(caption.Attribute("CharacterSpacing"));
        var time = Named(Overlay(), "TranscriptTimestamp");
        Assert.Equal("10", time.Attribute("FontSize")?.Value);
    }

    [Fact]
    public void LiveTagsSayListeningInATrueCapsule()
    {
        var document = Overlay();
        Assert.DoesNotContain(document.Descendants(), e => e.Attribute("Text")?.Value is "LIVE" or "SPEAKER" or "YOU");
        var tags = document.Descendants().Where(e => e.Attribute("Text")?.Value == "LISTENING").ToArray();
        Assert.Equal(2, tags.Length);   // speaker and candidate live rows
    }

    [Fact]
    public void FixedHeightBordersNeverHaveRadiusPastHalfTheirHeight()
    {
        // A uniform CornerRadius larger than half the height draws elliptical ends instead of a capsule.
        foreach (var border in Overlay().Descendants().Where(e => e.Name.LocalName == "Border"))
        {
            if (!double.TryParse(border.Attribute("Height")?.Value, NumberStyles.Float, CultureInfo.InvariantCulture, out var height)) continue;
            var radius = border.Attribute("CornerRadius")?.Value;
            if (radius is null || radius.Contains(',') || radius.StartsWith('{')) continue;
            var r = double.Parse(radius, CultureInfo.InvariantCulture);
            Assert.True(r <= height / 2 + 0.001,
                $"Border {border.Attribute(X + "Name")?.Value ?? "(unnamed)"} has CornerRadius {r} on Height {height}");
        }
    }

    [Fact]
    public void ScreenContextChipMatchesMacBadge()
    {
        var chip = Named(Overlay(), "ScreenContextChip");
        Assert.Contains("ScreenCapture.HasScreenContext", chip.Attribute("Visibility")?.Value);
        Assert.Contains("ScreenCapture.ScreenContext", chip.Attribute("ToolTipService.ToolTip")?.Value);
        Assert.Equal("Screen", chip.Descendants().Single(e => e.Name.LocalName == "TextBlock").Attribute("Text")?.Value);
        var pill = chip.Elements().First(e => e.Name.LocalName == "Border");
        Assert.Equal(double.Parse(chip.Attribute("Height")!.Value, CultureInfo.InvariantCulture) / 2,
            double.Parse(pill.Attribute("CornerRadius")!.Value, CultureInfo.InvariantCulture));   // capsule
    }
}
