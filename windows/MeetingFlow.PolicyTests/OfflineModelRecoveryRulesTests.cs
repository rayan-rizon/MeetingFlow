using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// When "Download again" is offered and when the recovery card shows, matching
/// the macOS <c>canRepairDownload</c> / <c>ModelRecoveryNotice</c> conditions.
/// </summary>
public class OfflineModelRecoveryRulesTests
{
    [Fact]
    public void DownloadAgainIsOfferedWhenAFinishedDownloadWillNotOpen()
        => Assert.True(OfflineModelResources.CanRepairDownload(
            OfflineModelPhase.Loading, cancelled: false, new InvalidDataException("bad ggml header")));

    [Theory]
    [InlineData(OfflineModelPhase.Downloading)]
    [InlineData(OfflineModelPhase.Idle)]
    [InlineData(OfflineModelPhase.Failed)]
    [InlineData(OfflineModelPhase.Ready)]
    public void DownloadAgainNeedsTheFailureToHappenWhileOpeningTheModel(OfflineModelPhase phase)
        => Assert.False(OfflineModelResources.CanRepairDownload(phase, cancelled: false, new InvalidDataException("x")));

    [Fact]
    public void ACancelledSetupIsNotRepairable()
        => Assert.False(OfflineModelResources.CanRepairDownload(
            OfflineModelPhase.Loading, cancelled: true, new OperationCanceledException()));

    [Fact]
    public void ResourceRefusalsNetworkAndDiskErrorsAreNotCuredByRedownloading()
    {
        Assert.False(OfflineModelResources.CanRepairDownload(OfflineModelPhase.Loading, false, new UserFacingException("memory is low")));
        Assert.False(OfflineModelResources.CanRepairDownload(OfflineModelPhase.Loading, false, new HttpRequestException("offline")));
        Assert.False(OfflineModelResources.CanRepairDownload(OfflineModelPhase.Loading, false, new IOException("disk full")));
        Assert.False(OfflineModelResources.CanRepairDownload(OfflineModelPhase.Loading, false, new UnauthorizedAccessException()));
    }

    [Theory]
    [InlineData(true, "smart_saver", true)]
    [InlineData(true, "local_only", true)]
    [InlineData(true, "cloud_quality", false)]
    [InlineData(false, "smart_saver", false)]
    public void TheCardIsForTheOnDeviceModelOnly(bool hasFailure, string routing, bool shown)
        => Assert.Equal(shown, OfflineModelResources.ShowsRecoveryNotice(hasFailure, routing));

    [Fact]
    public void RepairHintSaysWhatIsRemovedAndThatItNeedsInternet()
    {
        Assert.Contains("only the selected model", OfflineModelResources.RepairDownloadHint);
        Assert.Contains("Requires internet", OfflineModelResources.RepairDownloadHint);
    }

    // ── Both cards expose the same two actions ───────────────

    private static System.Xml.Linq.XElement Named(string file, string name)
    {
        System.Xml.Linq.XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        var doc = System.Xml.Linq.XDocument.Load(Path.Combine(AppContext.BaseDirectory, file));
        return doc.Descendants().Single(e => e.Attribute(x + "Name")?.Value == name);
    }

    [Theory]
    [InlineData("OverlayWindow.xaml")]
    [InlineData("SettingsWindow.xaml")]
    public void RepairButtonIsOnlyVisibleWhenRepairable(string file)
    {
        var button = Named(file, "OfflineModelRepairButton");
        Assert.Equal("Download again", button.Attribute("Content")!.Value);
        Assert.Contains("OfflineModel.CanRepair", button.Attribute("Visibility")!.Value);
        Assert.Contains("OfflineModel.RepairCommand", button.Attribute("Command")!.Value);
        Assert.Contains("OfflineModel.CanAct", button.Attribute("IsEnabled")!.Value);
        Assert.NotNull(button.Attribute("ToolTipService.ToolTip"));
    }
}
