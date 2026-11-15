using System.Text.RegularExpressions;
using System.Xml.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class MacPresentationContractTests
{
    private static readonly XNamespace Xaml = "http://schemas.microsoft.com/winfx/2006/xaml";
    private static XDocument Load(string file) => XDocument.Load(Path.Combine(AppContext.BaseDirectory, file));

    [Theory]
    [InlineData("\n")]
    [InlineData("\r\n")]
    public void OverlayGeometryTracksCurrentMacSource(string lineEnding)
    {
        var source = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "MacSource/UnifiedWindowController.swift")).ReplaceLineEndings(lineEnding);
        source = source[source.IndexOf("enum OverlayWindowLayout", StringComparison.Ordinal)..];
        var actual = new Dictionary<string, int>
        {
            ["defaultWidth"] = OverlayLayoutPolicy.DefaultWidth,
            ["minWidth"] = OverlayLayoutPolicy.MinWidth,
            ["maxWidth"] = OverlayLayoutPolicy.MaxWidth,
            ["defaultHeight"] = OverlayLayoutPolicy.DefaultHeight,
            ["minHeight"] = OverlayLayoutPolicy.MinHeight,
            ["maxHeight"] = OverlayLayoutPolicy.MaxHeight,
            ["barHeight"] = OverlayLayoutPolicy.BarHeight,
            ["minimizedBarHeight"] = OverlayLayoutPolicy.MinimizedBarHeight,
            ["minimizedWidth"] = OverlayLayoutPolicy.MinimizedWidth,
            ["minimizedLiveWidth"] = OverlayLayoutPolicy.MinimizedLiveWidth,
            ["bannerHeight"] = OverlayLayoutPolicy.BannerHeight,
            ["screenMargin"] = OverlayLayoutPolicy.ScreenMargin,
            ["idleHeight"] = OverlayLayoutPolicy.IdleHeight,
            ["transcriptOnlyHeight"] = OverlayLayoutPolicy.TranscriptOnlyHeight,
            ["transcriptOnlyMaximumHeight"] = OverlayLayoutPolicy.TranscriptOnlyMaximumHeight,
            ["codeLoadingHeight"] = OverlayLayoutPolicy.CodeLoadingHeight,
            ["codeLoadingWithTranscriptHeight"] = OverlayLayoutPolicy.CodeLoadingWithTranscriptHeight,
            ["codeExpandedHeight"] = OverlayLayoutPolicy.CodeExpandedHeight,
        };
        foreach (var (name, value) in actual)
        {
            // A constant may be a sum (minimizedWidth is two circles plus their insets), so read the
            // whole expression; reading only its first number made the check compare against 4.
            var match = Regex.Match(source, $@"static let {name}: CGFloat = ([\d_]+(?:\s*\+\s*[\d_]+)*)[ \t]*(?://.*)?\r?$", RegexOptions.Multiline);
            if (!match.Success)
                match = Regex.Match(source, $@"static var {name}: CGFloat\s*\{{[\s\S]*?\breturn\s+([\d_]+(?:\s*\+\s*[\d_]+)*)[ \t]*(?://.*)?\s*\}}");
            Assert.True(match.Success, $"Missing macOS layout constant: {name}");
            Assert.Equal(match.Groups[1].Value.Split('+').Sum(term => int.Parse(term.Trim().Replace("_", ""))), value);
        }
    }

    [Theory]
    [InlineData("AppearanceSettingsView.swift", 3)]
    [InlineData("AudioModelSettingsView.swift", 2)]
    public void SettingsSectionsFollowMacNavigationOrder(string macFile, int tab)
    {
        var source = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "MacSource", macFile));
        var expected = Regex.Matches(source, "ModernSettingsSection\\(\"([^\"]+)\"")
            .Select(match => match.Groups[1].Value).ToArray();
        var document = Load("SettingsWindow.xaml");
        var page = document.Descendants().Single(element =>
            element.Attribute("Visibility")?.Value.Contains($"SelectedTabIndex, {tab})", StringComparison.Ordinal) == true);
        var actual = page.Descendants().Where(element => element.Name.LocalName == "ModernSettingsSection")
            .Select(element => element.Attribute("Title")!.Value).Where(title => title != "Windows").ToArray();
        Assert.Equal(expected, actual);
    }

    [Theory]
    [InlineData(true, false, 3, false, true)]
    [InlineData(true, true, 3, false, false)]
    [InlineData(true, false, 0, false, false)]
    [InlineData(false, false, 3, false, false)]
    [InlineData(true, false, 3, true, false)]
    public void GlanceModeRestoresFullAnswerWhenMutedOrGenerating(bool enabled, bool muted, int count, bool generating, bool expected) =>
        Assert.Equal(expected, OverlayLayoutPolicy.ShowGlance(enabled, muted, count, generating));

    [Fact]
    public void GlanceBulletsShareAnswerScrollSurfaceAndReplaceFullText()
    {
        var document = Load("OverlayWindow.xaml");
        var responseScroll = document.Descendants().Single(element => element.Attribute(Xaml + "Name")?.Value == "ResponseScrollViewer");
        Assert.Contains(responseScroll.Descendants(), element => element.Attribute("ItemsSource")?.Value == "{Binding LiveAssist.GlanceBullets}");
        var completed = responseScroll.Descendants().Single(element => element.Attribute(Xaml + "Name")?.Value == "CompletedText");
        Assert.Contains("ShowFullResponse", completed.Attribute("Visibility")!.Value);
    }

    [Fact]
    public void FeedbackRemainsOutsideCollapsibleTranscript()
    {
        var document = Load("OverlayWindow.xaml");
        var feedback = document.Descendants().Single(element => element.Attribute(Xaml + "Name")?.Value == "FeedbackBanners");
        Assert.DoesNotContain(feedback.Ancestors(), element => element.Attribute(Xaml + "Name")?.Value == "OverlayContentBorder");
        Assert.Contains(feedback.Descendants(), element => element.Attribute(Xaml + "Name")?.Value == "ErrorBanner");
        Assert.Equal(OverlayLayoutPolicy.BarHeight + OverlayLayoutPolicy.BannerHeight, OverlayLayoutPolicy.CollapsedHeight(false, true));
        Assert.Equal(36, OverlayLayoutPolicy.CollapsedHeight(true, true));
    }

    [Fact]
    public void PauseHelpDescribesAudioCapture()
    {
        Assert.Equal($"Pause audio capture ({ShortcutCatalog.Label("pause")})", ShortcutCatalog.PauseHelp(false));
        Assert.DoesNotContain("credits", ShortcutCatalog.PauseHelp(false), StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void BannerTimingAndHeightTrackMac()
    {
        var vmSource = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "ControlSources/OverlayViewModel.cs.txt"));
        Assert.Contains("IsUserPaused ? \"Audio paused\" :", vmSource);
        Assert.Contains("BannerAutoDismissDelay = TimeSpan.FromSeconds(6)", vmSource);
        var document = Load("OverlayWindow.xaml");
        var feedback = document.Descendants().Single(element => element.Attribute(Xaml + "Name")?.Value == "FeedbackBanners");
        Assert.Equal("50", feedback.Attribute("Height")?.Value);
    }

    [Theory]
    [InlineData("WarningBanner")]
    [InlineData("ErrorBanner")]
    public void FeedbackCardsTrackMacInsetsAndCorners(string name)
    {
        var document = Load("OverlayWindow.xaml");
        var banner = document.Descendants().Single(element => element.Attribute(Xaml + "Name")?.Value == name);
        Assert.Equal("12", banner.Attribute("CornerRadius")?.Value);
        Assert.Equal("10,6", banner.Attribute("Padding")?.Value);
    }

    [Theory]
    [InlineData("TranscriptPanel")]
    [InlineData("ResponsePanel")]
    public void ReadingCardsTrackMacCornersAndBorder(string name)
    {
        var document = Load("OverlayWindow.xaml");
        var panel = document.Descendants().Single(element => element.Attribute(Xaml + "Name")?.Value == name);
        Assert.Equal("20", panel.Attribute("CornerRadius")?.Value);
        Assert.Equal("0", panel.Attribute("BorderThickness")?.Value);
    }

    [Fact]
    public void AnswerNoteUsesTheOverlayFocusTreatment()
    {
        var document = Load("OverlayWindow.xaml");
        var noteBox = document.Descendants().Single(element => element.Attribute(Xaml + "Name")?.Value == "AnswerNoteBox");
        Assert.Equal("False", noteBox.Attribute("UseSystemFocusVisuals")?.Value);
        Assert.Contains(document.Descendants(), element => element.Attribute(Xaml + "Name")?.Value == "AnswerNoteFocusHalo");
        Assert.Contains(document.Descendants(), element => element.Attribute(Xaml + "Name")?.Value == "PanelInnerBevelLayer");
    }

    // The standard width is also the smallest, and macOS reads the 820 its old resets wrote as
    // "no saved width"; OverlayGeometryTracksCurrentMacSource pins DefaultWidth to the Mac value.
    [Theory]
    [InlineData(0)]
    [InlineData(639)]
    [InlineData(820)]
    [InlineData(860)]
    [InlineData(1041)]
    [InlineData(2000)]
    [InlineData(double.NaN)]
    public void InvalidSavedWidthUsesMacDefault(double saved) =>
        Assert.Equal(OverlayLayoutPolicy.DefaultWidth, OverlayLayoutPolicy.PreferredWidth(saved));

    [Theory]
    [InlineData(880)]
    [InlineData(900)]
    [InlineData(1040)]
    public void ValidSavedWidthsAreRestoredAsTheyAre(double saved) =>
        Assert.Equal((int)saved, OverlayLayoutPolicy.PreferredWidth(saved));

    [Fact]
    public void SmallWorkAreaBoundsWindowWithoutLosingValidUserSizes()
    {
        var size = OverlayLayoutPolicy.Fit(920, 580, 800, 600);
        Assert.Equal((760, 540), size);
        Assert.Equal(1000, OverlayLayoutPolicy.PreferredWidth(1000));
        Assert.Equal(400, OverlayLayoutPolicy.PreferredHeight(400));
    }

    [Fact]
    public void ShortcutCatalogueHasUniqueChordsAndSafeDefault()
    {
        Assert.Equal(OverlayShortcut.Options.Count, OverlayShortcut.Options.Select(option => (option.Modifiers, option.Key)).Distinct().Count());
        Assert.Equal(OverlayShortcut.DefaultId, OverlayShortcut.Resolve("unknown").Id);
        Assert.All(OverlayShortcut.Options, option => Assert.NotEqual(0u, option.Modifiers & 0x0002));
    }

    [Theory]
    [InlineData(false, false, false, false, 260)]
    [InlineData(true, false, false, false, 260)]   // transcript only: macOS floor 220, clamped to the 260 minimum outside one column
    [InlineData(false, true, false, false, 260)]
    [InlineData(false, false, true, false, 320)]
    [InlineData(true, false, true, false, 540)]
    [InlineData(false, false, true, true, 520)]
    [InlineData(true, false, true, true, 860)]
    public void ContentHeightFollowsMacIdleTranscriptAndCaptureStates(bool transcript, bool response, bool screen, bool ready, int expected) =>
        Assert.Equal(expected, OverlayLayoutPolicy.ContentHeight(0, transcript, response, screen, ready, 340));

    [Fact]
    public void TheWindowGrowsToHostALongSolutionInsteadOfCappingTheBodyAt700()
    {
        // No transcript: the body plus the toolbar and header around it.
        Assert.Equal(780, OverlayLayoutPolicy.ContentHeight(0, false, false, true, true, 600));
        Assert.Equal(900, OverlayLayoutPolicy.ContentHeight(0, false, false, true, true, 720));
        Assert.Equal(330, OverlayLayoutPolicy.ContentHeight(0, false, false, true, true, 100));
        // With a transcript the conversation keeps its room; only a body that
        // needs more than that grows the window.
        Assert.Equal(860, OverlayLayoutPolicy.ContentHeight(0, true, false, true, true, 400));
        Assert.Equal(1040, OverlayLayoutPolicy.ContentHeight(0, true, false, true, true, 700));
    }
}
