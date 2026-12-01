using System.Xml.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class ControlBarParityTests
{
    [Theory]
    [InlineData("classic", false, 16, 26, 26, 26, false)]
    [InlineData("classic", true, 16, 26, 26, 26, false)]
    [InlineData("refined", false, 14, 26, 26, 26, true)]
    [InlineData("refined", true, 14, 26, 26, 26, true)]
    public void ControlDimensionsMatchMac(string style, bool live, int logo, int status, int gear, int stop, bool iconOnly)
    {
        Assert.Equal(logo, OverlayLayoutStyles.LogoSize(style));
        Assert.Equal(status, OverlayLayoutStyles.StatusHeight(style));
        Assert.Equal(gear, OverlayLayoutStyles.SettingsDiameter(style, live));
        Assert.Equal(stop, OverlayLayoutStyles.StopDiameter(style));
        Assert.Equal(iconOnly, OverlayLayoutStyles.IconOnlyScreen(style));
    }

    [Fact]
    public void ScreenButtonDoesNotTurnIntoASecondStartButton()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.CapturePresentation.cs")))
            root = root.Parent;

        var presentation = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.CapturePresentation.cs"));
        var tooltip = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "ViewModels", "OverlayViewModel.Presentation.cs"));
        var macBar = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Main", "ControlBarView.swift"));

        Assert.DoesNotContain("IdleScreenLabel.Text = \"Start a meeting first\"", presentation);
        Assert.Contains("during an active meeting", tooltip);
        Assert.DoesNotContain("let refusal = captureVM.captureStatusIsNotice", macBar);
        Assert.Contains("Read the screen during an active meeting", macBar);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void CompactNoticeUsesOnlyItsOwnHeight(bool refined)
    {
        var bar = OverlayLayoutPolicy.CollapsedHeight(false, false, refined);
        var compact = OverlayLayoutPolicy.CollapsedHeight(false, true, refined, compact: true);
        var full = OverlayLayoutPolicy.CollapsedHeight(false, true, refined);
        Assert.Equal(32, compact - bar);
        Assert.True(compact < full);

        var xaml = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        XElement Named(string name) => xaml.Descendants().Single(e => e.Attribute(Xaml + "Name")?.Value == name);
        Assert.Equal("CompactNoticePill", Named("CompactNoticePill").Attribute(Xaml + "Name")?.Value);
        Assert.Equal("{StaticResource ContentDividerBrush}", Named("ContentDivider").Attribute("Background")?.Value);
        Assert.Equal("1", Named("ContentDivider").Attribute("Opacity")?.Value);

        var settings = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "SettingsWindow.xaml"));
        var account = settings.Descendants().Single(e => e.Attribute(Xaml + "Name")?.Value == "AccountCardButton");
        Assert.Equal("19", account.Attribute("CornerRadius")?.Value);
        Assert.Equal("8,5,10,5", account.Attribute("Padding")?.Value);
        Assert.Contains(settings.Descendants(), e => e.Attribute(Xaml + "Name")?.Value == "AnswerFormatSelection");
        var syncBtn = settings.Descendants().Single(e => e.Attribute(Xaml + "Name")?.Value == "SyncActionButton");
        Assert.Equal("28", syncBtn.Attribute("Height")?.Value);

        var ns = xaml.Root!.Name.Namespace;
        var barSettingsBorder = xaml.Descendants().Single(e => e.Attribute(Xaml + "Name")?.Value == "BarSettingsFlyout")
            .Descendants(ns + "Border").First();
        Assert.Equal("232", barSettingsBorder.Attribute("Width")?.Value);

        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Services", "Preflight", "InterviewPreflightService.cs")))
            root = root.Parent;
        var preflight = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "Services", "Preflight", "InterviewPreflightService.cs"));
        Assert.Contains("\"Permission granted\"", preflight);
        Assert.Contains("\"Allow access in System Settings\"", preflight);
        Assert.Contains("\"Waiting for an internet connection\"", preflight);

        var dismiss = xaml.Descendants().Single(e => e.Attribute("Click")?.Value == "DismissCompactNotice_Click");
        Assert.Equal("{StaticResource CircleHoverButtonStyle}", dismiss.Attribute("Style")?.Value);
        Assert.Equal("Center", dismiss.Attribute("HorizontalContentAlignment")?.Value);

        var collapseBtn = Named("CollapseBarButton");
        Assert.Equal("26", collapseBtn.Attribute("Width")?.Value);
        Assert.Equal("26", collapseBtn.Attribute("Height")?.Value);
        Assert.Equal("ph:caret-right", collapseBtn.Descendants().First().Attribute("Glyph")?.Value);

        var expandBtn = Named("MinimizeBarButton");
        Assert.Equal("28", expandBtn.Attribute("Width")?.Value);
        Assert.Equal("28", expandBtn.Attribute("Height")?.Value);
        Assert.Equal("ph:caret-left", expandBtn.Descendants().First().Attribute("Glyph")?.Value);
        Assert.Equal("Center", dismiss.Attribute("VerticalContentAlignment")?.Value);
    }

    [Fact]
    public void RunScriptStopsExistingAppBeforeBuilding()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "scripts", "run-winui.ps1")))
            root = root.Parent;

        var script = File.ReadAllText(Path.Combine(root!.FullName, "windows", "scripts", "run-winui.ps1"));
        var stopExistingApp = script.IndexOf("Get-Process -Name MeetingFlow.WinUI", StringComparison.Ordinal);
        var build = script.IndexOf("if (-not $NoBuild)", StringComparison.Ordinal);

        Assert.True(stopExistingApp >= 0 && stopExistingApp < build, "The runner must stop the running app before replacing its executable.");
        Assert.Contains("while (Get-Process -Id $runningApp.Id", script);
    }

    private static readonly XNamespace Xaml = "http://schemas.microsoft.com/winfx/2006/xaml";

    [Fact]
    public void StopCountdownFitsItsThirtyTwoUnitArc()
    {
        var doc = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var canvas = doc.Descendants().Single(e => e.Attribute(Xaml + "Name")?.Value == "LiveStopCountdownCanvas");
        // UpdateStopRingProgress draws around (16,16), radius 14.5 plus a 0.9 stroke half-width.
        Assert.True(double.Parse(canvas.Attribute("Width")!.Value) >= 31.4);
        Assert.True(double.Parse(canvas.Attribute("Height")!.Value) >= 31.4);
        Assert.Equal("Viewbox", canvas.Parent!.Name.LocalName);
    }

    [Fact]
    public void SettingsCircleAllowsTheMacTwentyFourPointFootprint()
    {
        var doc = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var style = doc.Descendants().Single(e => e.Attribute(Xaml + "Key")?.Value == "CircleHoverButtonStyle");
        foreach (var property in new[] { "MinWidth", "MinHeight" })
            Assert.Contains(style.Elements(), e => e.Attribute("Property")?.Value == property && e.Attribute("Value")?.Value == "0");
    }

    [Fact]
    public void ClassicBarAndLogoFitMacFootprints()
    {
        var doc = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        XElement Named(string name) => doc.Descendants().Single(e => e.Attribute(Xaml + "Name")?.Value == name);
        Assert.Equal("36", Named("ExpandedBar").Attribute("Height")?.Value);
        Assert.Equal("16", Named("BarLogoMark").Attribute("LogoSize")?.Value);
        Assert.Contains(Named("MeetingButtonShadowHost").Ancestors(), e => e.Attribute(Xaml + "Name")?.Value == "MeetingStartGroup");
    }

    public static TheoryData<ScreenRect, (int X, int Y)> OuterEdgeCases => new()
    {
        { new ScreenRect(640, -24, 640, 40), (640, 0) },      // top border cut-off prevented
        { new ScreenRect(-45, 200, 640, 40), (0, 200) },      // left border cut-off prevented
        { new ScreenRect(1400, 200, 640, 40), (1280, 200) },  // right border cut-off prevented
        { new ScreenRect(640, 1005, 640, 40), (640, 992) },   // bottom / taskbar border cut-off prevented
    };

    [Theory]
    [MemberData(nameof(OuterEdgeCases))]
    public void ClampToWorkAreas_PreventsCuttingOffAtAnyOuterScreenEdge(ScreenRect candidate, (int X, int Y) expected)
    {
        var work = new ScreenRect(0, 0, 1920, 1032);
        var actual = OverlayLayoutPolicy.ClampToWorkAreas(candidate, work, [work]);
        Assert.Equal(expected, actual);
    }

    [Fact]
    public void ClampToWorkAreas_AllowsMultiMonitorCrossingWhileClampingOuterTopEdge()
    {
        var left = new ScreenRect(0, 0, 1920, 1032);
        var right = new ScreenRect(1920, 0, 1920, 1032);
        var actual = OverlayLayoutPolicy.ClampToWorkAreas(
            new ScreenRect(1700, -18, 640, 40),
            right,
            [left, right]);
        Assert.Equal((1700, 0), actual);
    }

    [Fact]
    public void OverlayMovementRoutesThroughClampedHelper()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "App.Hotkeys.cs")))
            root = root.Parent;

        var hotkeys = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "App.Hotkeys.cs"));
        var dragging = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.WindowDragging.cs"));
        Assert.Contains("WindowHelper.MoveWindowBy(_overlayWindow", hotkeys);
        Assert.Contains("WindowHelper.MoveWindowToClamped(", dragging);
    }

    [Fact]
    public void PlayPauseDoesNotResetBarLayoutOrShiftCapsules()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.LiveBar.cs")))
            root = root.Parent;

        var liveBar = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.LiveBar.cs"));
        var layoutStart = liveBar.IndexOf("private void ApplyLiveBarLayout()", StringComparison.Ordinal);
        var layoutEnd = liveBar.IndexOf("private void ApplyLiveStatusAppearance()", layoutStart, StringComparison.Ordinal);
        var layoutBody = liveBar[layoutStart..layoutEnd];
        Assert.Contains("var state = (live, ViewModel.ShowMeetingButton);", layoutBody);
        Assert.DoesNotContain("IsUserPaused", layoutBody);

        var fitStart = liveBar.IndexOf("private void FitBarToWidth()", StringComparison.Ordinal);
        var fitEnd = liveBar.IndexOf("private const double ProfileNameMaxWidth", fitStart, StringComparison.Ordinal);
        var fitBody = liveBar[fitStart..fitEnd];
        Assert.DoesNotContain("IsUserPaused", fitBody);

        var xaml = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        XElement Named(string name) => xaml.Descendants().Single(e => e.Attribute(Xaml + "Name")?.Value == name);
        var liveGlyph = Named("LivePauseGlyph");
        Assert.Equal("12", liveGlyph.Attribute("Width")?.Value);
        Assert.Equal("12", liveGlyph.Attribute("Height")?.Value);
        Assert.Equal("True", Named("LivePauseChip").Attributes().Single(a => a.Name.LocalName == "CrispBorder.IsOn").Value);
        Assert.Equal("True", Named("LiveStatusCapsule").Attributes().Single(a => a.Name.LocalName == "CrispBorder.IsOn").Value);
        var durations = xaml.Descendants().Where(e => e.Attribute("Text")?.Value == "{Binding MeetingDuration}").ToArray();
        Assert.NotEmpty(durations);
        Assert.All(durations, d => Assert.Equal("Tabular", d.Attribute("Typography.NumeralAlignment")?.Value));
    }

    [Fact]
    public void BarCapsulesAndChromelessButtonsPreserveBordersAndHover()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.Hover.cs")))
            root = root.Parent;

        var hover = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.Hover.cs"));
        Assert.Contains("LiveScreenCapsule", hover);
        Assert.Contains("LivePauseButton", hover);
        Assert.Contains("LiveAnswerButton", hover);

        var xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var chromelessStart = xaml.IndexOf("x:Key=\"ChromelessButtonStyle\"", StringComparison.Ordinal);
        var chromelessEnd = xaml.IndexOf("</Style>", chromelessStart, StringComparison.Ordinal);
        var chromeless = xaml[chromelessStart..chromelessEnd];
        Assert.Contains("BorderBrush=\"{TemplateBinding BorderBrush}\"", chromeless);
        Assert.Contains("BorderThickness=\"{TemplateBinding BorderThickness}\"", chromeless);
        Assert.Contains("BackgroundSizing=\"OuterBorderEdge\"", chromeless);
    }

    [Fact]
    public void ClassicShowHideDoesNotReflipOrGrowBarButtons()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.LiveBar.cs")))
            root = root.Parent;

        var xamlCs = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.xaml.cs"));
        var layoutStyle = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.LayoutStyle.cs"));
        var liveBar = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.LiveBar.cs"));
        var transitions = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.Transitions.cs"));

        // Classic initializes layout styling from frame 1 instead of waiting for the first Hide/Show toggle.
        Assert.DoesNotContain("if (IsRefinedLayout) ApplyLayoutStyle();", xamlCs);
        Assert.Contains("ApplyLayoutStyle();", xamlCs);

        // Show/Hide in Classic does not churn floating pill chrome or fit state needlessly.
        Assert.Contains("IsRefinedLayout || IsFloatingPill != _floatingPillApplied", layoutStyle);
        Assert.Contains("floating || !ViewModel.IsAuthenticated ? 92 : 150", layoutStyle);

        // Natural bar measurement temporarily collapses BarSpacerColumn.Width so it never reads the arranged window width.
        Assert.Contains("BarSpacerColumn.Width = GridLength.Auto;", liveBar);
        Assert.Contains("InvalidateBarMeasureTree();", liveBar);
        Assert.Contains("_isAnimatingHeight && _heightAnimWidthTarget != _heightAnimWidthStart", liveBar);
        Assert.Contains("ViewModel.IsListening ? gap : 0", liveBar);
        Assert.Contains("if (widthMorphed)", transitions);
    }
}
