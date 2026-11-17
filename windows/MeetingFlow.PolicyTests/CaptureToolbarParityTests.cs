using Xunit;

namespace MeetingFlow.PolicyTests;

// macOS CodePanelView.solutionToolbar: a language chip that names the solution's own language (the menu holds
// "Match the screen", the languages and the examples switch), a Type chip, Copy, and Regenerate. Windows had a
// ComboBox that read "Match the screen", a separate blue run-examples button and a Copy icon in the header.
public sealed class CaptureToolbarParityTests
{
    private static string Read(string name)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Controls"))) dir = dir.Parent;
        return File.ReadAllText(Path.Combine(dir!.FullName, "MeetingFlow.WinUI", "Controls", name));
    }

    [Fact]
    public void LanguageControl_IsAChipThatShowsTheSolutionLanguage_NotAComboBox()
    {
        var xaml = Read("CodePanelView.xaml");
        Assert.DoesNotContain("<ComboBox", xaml);
        Assert.Contains("x:Name=\"LanguageButton\"", xaml);
        Assert.Contains("{x:Bind SolutionLanguageLabel", xaml);
    }

    [Fact]
    public void MatchTheScreen_LivesOnlyInTheMenu_AndNeverInTheChipLabel()
    {
        var code = Read("CodePanelView.xaml.cs");
        Assert.Contains("Choice(\"Match the screen\", \"auto\")", code);
        Assert.DoesNotContain("Match the screen ({", code);
        Assert.Contains("Run Python / JavaScript examples to check the code", code);
    }

    [Fact]
    public void Toolbar_HasNoSeparateRunExamplesButton_AndCopyIsNotInTheHeader()
    {
        var xaml = Read("CodePanelView.xaml");
        Assert.DoesNotContain("RunExamplesToggle", xaml);
        Assert.DoesNotContain("CopyButton_Click", xaml);
        Assert.Contains("CopyCapsule", xaml);
    }

    [Fact]
    public void SolutionCodeBlock_DoesNotRepeatTheLanguageTag()
    {
        var xaml = Read("CodePanelView.xaml");
        Assert.Contains("ShowsLanguageTag=\"False\"", xaml);
    }

    [Fact]
    public void ScreenTab_UsesTheMacCallouts_AndAKindBadgeRow()
    {
        var xaml = Read("CodePanelView.xaml");
        Assert.Contains("<local:InsightCallout", xaml);
        Assert.Contains("Label=\"Say\"", xaml);
        Assert.Contains("Label=\"Ask\"", xaml);
        Assert.Contains("Label=\"Watch\"", xaml);
        Assert.Contains("{x:Bind KindName", xaml);
        Assert.Contains("KeyPointRow", xaml);
    }

    [Fact]
    public void SolutionBadges_AreStadiumShapes_NotEllipses()
    {
        // A Border corner radius larger than half the height draws elliptical ends; the badges are ~25 px tall.
        var xaml = Read("CodePanelView.xaml");
        Assert.DoesNotContain("CornerRadius=\"100\"", xaml);
    }

    [Fact]
    public void FollowUpChips_CarryAnIcon()
    {
        Assert.Contains("\"Brute force first\" => \"hammer\"", Read("CodePanelView.xaml.cs"));
        Assert.Contains("Glyph=\"{Binding Icon}\"", Read("CodePanelView.xaml"));
    }

    // macOS captureLoadingView / errorMessageView / unreadableScreenView / emptyStateView.
    [Fact]
    public void TransientStates_MatchTheMacCopyAndShape()
    {
        var xaml = Read("CodePanelView.xaml");
        var code = Read("CodePanelView.xaml.cs");
        Assert.Contains("Only what you picked is captured; this app's windows never are.", code);
        Assert.Contains("Finding what it says, the numbers on it, and what to say…", code);
        Assert.Contains("MinHeight=\"125\"", xaml);               // the loading card is 125 pt tall at least
        Assert.Contains("Text=\"Solve\"", xaml);                  // Capture / Read / Solve steps, each with its own icon
        Assert.Contains("Couldn't read that", xaml);               // the unreadable reading
        Assert.Contains("Nothing legible was captured. Try a tighter area", xaml);
        Assert.Contains("Nothing captured yet", xaml);
        Assert.Contains("or press F for the whole screen.", code);
        Assert.Contains("PanelPillProminentStyle", xaml);          // Capture again is the tinted pill, Recapture the plain one
    }

    [Fact]
    public void UnreadableReading_IsItsOwnState_NotAnEmptyScreenTab()
    {
        var code = Read("CodePanelView.xaml.cs");
        Assert.Contains("ShowUnreadable => _hasAnalysis && !_hasInsight", code);
        Assert.Contains("!ShowUnreadable && !ShowEmptyState", code);
    }

    [Fact]
    public void Header_UsesTheMacControls()
    {
        var xaml = Read("CodePanelView.xaml");
        Assert.Contains("PanelHeaderButtonStyle", xaml);           // 28 pt circles with a 6% fill, not default buttons
        Assert.Contains("Glyph=\"arrows-vertical\"", xaml);        // the resize handle's arrow
        Assert.Contains("HasStatus", xaml);                        // the status text is a capsule
        Assert.Contains("KindHairline", xaml);                     // the kind-coloured hairline along the top edge
    }

    [Fact]
    public void NoteCard_HasAnActionIcon_AndCopy_AndFlowsArrowsAreAccented()
    {
        var xaml = Read("CodePanelView.xaml");
        Assert.Contains("Glyph=\"{x:Bind NoteIcon", xaml);
        Assert.Contains("CanCopyNote", xaml);
        Assert.Contains("local:FlowTextBlock", xaml);
        Assert.Contains("FontWeights.Bold", Read("FlowTextBlock.cs"));
    }

    [Fact]
    public void ScreenTabLowerSections_MatchMac()
    {
        var xaml = Read("CodePanelView.xaml");
        Assert.Contains("FontFamily=\"Consolas\" Foreground=\"{ThemeResource BrandOrangeSoft}\" Opacity=\"0.8\"", xaml); // constraints
        Assert.Contains("LineHeight=\"20\"", xaml);                                      // problem text, 13 pt + 4 pt line spacing
        Assert.Contains("x:Name=\"MoreBelowCue\"", xaml);                                 // macOS moreBelowCue
    }

    [Fact]
    public void KindBrush_IsChosenBeforeAnythingIsBuiltFromIt()
    {
        // The rail, hairline, kind badge and note border once used the previous reading's colour.
        var code = Read("CodePanelView.xaml.cs");
        var brush = code.IndexOf("KindBrush = new SolidColorBrush(analysis.ScreenKind", StringComparison.Ordinal);
        Assert.True(brush > 0);
        Assert.True(brush < code.IndexOf("ApplyKind(analysis);", StringComparison.Ordinal));
        Assert.True(brush < code.IndexOf("KeyPointItems = analysis.KeyPoints", StringComparison.Ordinal));
    }
}
