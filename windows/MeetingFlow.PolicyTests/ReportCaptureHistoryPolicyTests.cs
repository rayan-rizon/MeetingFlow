using System;
using System.IO;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class ReportCaptureHistoryPolicyTests
{
    private static string ReadWinUI(params string[] parts)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Controls")))
            dir = dir.Parent;
        Assert.NotNull(dir);
        return File.ReadAllText(Path.Combine(new[] { dir!.FullName, "MeetingFlow.WinUI" }.Concat(parts).ToArray()));
    }

    [Fact]
    public void ReportPanel_UsesMacPaceScale_OrderedCues_AndRichCaptures()
    {
        var reportCs = ReadWinUI("Controls", "MeetingReportPanel.xaml.cs");
        Assert.DoesNotContain("/ 280.0", reportCs);
        Assert.Contains("const double lower = 60.0, upper = 220.0, idealLow = 110.0, idealHigh = 170.0;", reportCs);
        Assert.Contains("trailingIsIdeal: isIdeal", reportCs);
        Assert.Contains("capture.ProblemText", reportCs);
        Assert.Contains("No solution was generated for this capture.", reportCs);
        Assert.Contains("HorizontalAlignment = IsEmbedded ? HorizontalAlignment.Left : HorizontalAlignment.Stretch", reportCs);

        int cuesPos = reportCs.IndexOf("BuildFillInCues(report)", StringComparison.Ordinal);
        int deliveryPos = reportCs.IndexOf("BuildDelivery(report)", StringComparison.Ordinal);
        Assert.True(cuesPos > 0 && deliveryPos > cuesPos, "FillInCues should appear before Delivery.");
    }

    [Fact]
    public void NotesEditor_WiresWritingStyleFlyout_AndWipeAllClearsWritingStyle()
    {
        var editor = ReadWinUI("Controls", "MeetingNotesEditor.cs");
        var settingsVm = ReadWinUI("ViewModels", "SettingsViewModel.cs");
        Assert.Contains("BuildWritingStyleFlyout", editor);
        Assert.Contains("WritingStyleStore.Shared.Clear()", settingsVm);
    }

    [Fact]
    public void CodePanel_EnablesSolutionStates_IsolatesInlineErrors_AndSupportsLightThemeDiagram()
    {
        var xaml = ReadWinUI("Controls", "CodePanelView.xaml");
        var cs = ReadWinUI("Controls", "CodePanelView.xaml.cs");
        var diagram = ReadWinUI("Controls", "AnswerDiagramView.cs");
        var codeBlock = ReadWinUI("Controls", "SyntaxHighlightedCodeBlock.cs");

        Assert.DoesNotContain("IsEnabled=\"{x:Bind HasSolutionCode", xaml);
        Assert.Contains("ShowSolutionLoading", xaml);
        Assert.Contains("ShowSolutionError", xaml);
        Assert.Contains("ShowSolutionEmpty", xaml);
        Assert.Contains("ShowFatalError", xaml);
        Assert.Contains("ShowInlineProblemError", xaml);
        Assert.DoesNotContain("Background=\"#20000000\"", xaml);
        Assert.Contains("Background=\"{ThemeResource CodeBlockBg}\"", xaml);
        Assert.Contains("VerticalResizeButton", xaml);
        Assert.Contains("ActualThemeChanged", diagram);
        Assert.Contains("HorizontalScrollBarVisibility", codeBlock);
        Assert.Contains("ChangedLinesProperty", codeBlock);
        Assert.Contains("CurrentLineProperty", codeBlock);
        Assert.Contains("(VirtualKey)219", cs);
        Assert.Contains("(VirtualKey)221", cs);
    }

    [Fact]
    public void ComposerAttachmentTray_SupportsIndividualThumbnailsAndMultiMonitorPicker()
    {
        var overlayXaml = ReadWinUI("Views", "OverlayWindow.xaml");
        var composerCs = ReadWinUI("Views", "OverlayWindow.ComposerLayout.cs");
        var pickerCs = ReadWinUI("Services", "Platform", "CaptureSelectionWindow.cs");
        var areaCs = ReadWinUI("Services", "Platform", "AreaCaptureService.cs");

        Assert.Contains("x:Name=\"AttachmentStrip\"", overlayXaml);
        Assert.Contains("AreaCaptureService.Shared.RemoveAt(index)", composerCs);
        Assert.Contains("FreezeAllMonitors", areaCs);
        Assert.Contains("SelectionCoordinator", pickerCs);
    }

    [Fact]
    public void MeetingsPage_FixesSpeakerNulling_AsyncSearch_DialogTheme_AndNeutralStyling()
    {
        var meetings = ReadWinUI("Controls", "MeetingsPage.cs");
        var historyItem = ReadWinUI("ViewModels", "SessionHistoryItem.cs");

        Assert.Contains("_searchDebounce", meetings);
        Assert.Contains("StartAsyncSearch", meetings);
        Assert.Contains("var updatedName = trimmed.Length == 0 ? null : trimmed;", meetings);
        Assert.Contains("RequestedTheme = ActualTheme", meetings);
        Assert.Contains("AppPreferences.Shared.ShowAiAnswersInHistory", meetings);
        Assert.Contains("UseSystemFocusVisuals = true", meetings);
        Assert.Contains("Sign in to see your meetings.", meetings);
        Assert.Contains("Retry saving", meetings);
        Assert.DoesNotContain("FontFamily(\"Segoe Fluent Icons\")", meetings);
        Assert.Contains("Neutral", historyItem);
    }
}
