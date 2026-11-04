using System.Text.RegularExpressions;
using System.Xml.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// The device-lag hint: the state machine (mirror of the macOS
/// <c>PipelineLagMonitorTests</c>), the constants both platforms must share, and
/// the overlay contract that keeps it quiet.
/// </summary>
public class PipelineLagMonitorTests
{
    /// <summary>One continuous clock; each call closes that many 5 s windows.</summary>
    private sealed class Harness
    {
        public readonly PipelineLagMonitor Monitor = new();
        public DateTime Clock = new(2026, 11, 5, 0, 0, 0, DateTimeKind.Utc);

        public Harness() => Monitor.Record(0, Clock); // opens the first window

        public List<PipelineLagMonitor.Window> Windows(int count, double peak)
        {
            var verdicts = new List<PipelineLagMonitor.Window>();
            for (int i = 0; i < count; i++)
            {
                Clock = Clock.AddSeconds(PipelineLagMonitor.WindowSeconds);
                if (Monitor.Record(peak, Clock) is { } verdict) verdicts.Add(verdict);
            }
            return verdicts;
        }
    }

    [Fact]
    public void HealthyLagNeverShowsTheHint()
    {
        var h = new Harness();
        var verdicts = h.Windows(20, 0.05);
        Assert.Equal(20, verdicts.Count);
        Assert.False(h.Monitor.IsShowingHint);
        Assert.All(verdicts, v => Assert.False(v.IsBehind || v.VisibilityChanged));
    }

    [Fact]
    public void OneLaggingWindowIsJitterNotAWarning()
    {
        var h = new Harness();
        h.Windows(1, 2.0);
        Assert.False(h.Monitor.IsShowingHint);
    }

    [Fact]
    public void AHealthyWindowResetsTheBehindStreak()
    {
        var h = new Harness();
        h.Windows(2, 2.0);
        h.Windows(1, 0.05);
        h.Windows(2, 2.0);
        Assert.False(h.Monitor.IsShowingHint);
    }

    [Fact]
    public void HintShowsOnlyAfterThreeConsecutiveBehindWindows()
    {
        var h = new Harness();
        var verdicts = h.Windows(3, 1.2);
        Assert.Equal(new[] { false, false, true }, verdicts.Select(v => v.VisibilityChanged));
        Assert.True(h.Monitor.IsShowingHint);
        Assert.Equal(1.2, verdicts[^1].Peak, 3);
    }

    [Fact]
    public void ThresholdIsExclusive()
    {
        var h = new Harness();
        h.Windows(6, PipelineLagMonitor.BehindLagSeconds);
        Assert.False(h.Monitor.IsShowingHint);
    }

    [Fact]
    public void HintClearsOnlyAfterTwoHealthyWindows()
    {
        var h = new Harness();
        h.Windows(3, 1.2);
        Assert.True(h.Monitor.IsShowingHint);

        var recovery = h.Windows(2, 0.1);
        Assert.Equal(new[] { false, true }, recovery.Select(v => v.VisibilityChanged));
        Assert.False(h.Monitor.IsShowingHint);
    }

    [Fact]
    public void AMachineHoveringAtTheThresholdDoesNotBlink()
    {
        var h = new Harness();
        h.Windows(3, 1.2);
        int changes = 0;
        for (int i = 0; i < 10; i++)
            changes += h.Windows(1, i % 2 == 0 ? 0.1 : 1.2).Count(v => v.VisibilityChanged);
        Assert.Equal(0, changes);
        Assert.True(h.Monitor.IsShowingHint);
    }

    [Fact]
    public void LongGapDiscardsTheStaleWindow()
    {
        var h = new Harness();
        h.Monitor.Record(5.0, h.Clock.AddSeconds(1));
        h.Clock = h.Clock.AddSeconds(60);
        Assert.Null(h.Monitor.Record(0.05, h.Clock));
        h.Clock = h.Clock.AddSeconds(5);
        var verdict = h.Monitor.Record(0.05, h.Clock);
        Assert.NotNull(verdict);
        Assert.False(verdict!.Value.IsBehind);
        Assert.Equal(0.05, verdict.Value.Peak, 3);
    }

    [Fact]
    public void ResetForgetsEverything()
    {
        var h = new Harness();
        h.Windows(3, 1.2);
        Assert.True(h.Monitor.IsShowingHint);
        h.Monitor.Reset();
        Assert.False(h.Monitor.IsShowingHint);
        // A fresh window starts: three more behind windows are needed again.
        h.Monitor.Record(0, h.Clock);
        var verdicts = h.Windows(2, 1.2);
        Assert.All(verdicts, v => Assert.False(v.VisibilityChanged));
    }

    [Fact]
    public void ConstantsMatchTheMacMonitor()
    {
        string mac = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "MacSource", "PipelineLagMonitor.swift"));
        Assert.Equal(PipelineLagMonitor.WindowSeconds, MacConstant(mac, "windowSeconds"));
        Assert.Equal(PipelineLagMonitor.WindowsToShow, (int)MacConstant(mac, "windowsToShow"));
        Assert.Equal(PipelineLagMonitor.WindowsToClear, (int)MacConstant(mac, "windowsToClear"));

        string macConfig = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "MacSource", "AppConfig.swift"));
        Assert.Equal(AppConfig.AudioPipelineLagWarningSeconds, MacConstant(macConfig, "audioPipelineLagWarningSeconds"));
    }

    private static double MacConstant(string source, string name)
    {
        var match = Regex.Match(source, @"static let " + name + @"(?:: [A-Za-z]+)? = ([0-9.]+)");
        Assert.True(match.Success, $"{name} not found in the macOS source");
        return double.Parse(match.Groups[1].Value, System.Globalization.CultureInfo.InvariantCulture);
    }

    // ── Overlay contract: quiet by construction ──────────────

    private static XElement Named(string name)
    {
        XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        var xaml = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        return xaml.Descendants().Single(e => e.Attribute(x + "Name")?.Value == name);
    }

    [Fact]
    public void LagChipIsPassiveAndOnlyFollowsTheSustainedVerdict()
    {
        var chip = Named("DeviceLagChip");
        Assert.Contains("ShowDeviceFallingBehind", chip.Attribute("Visibility")!.Value);
        // No button, no focus, no command: it informs, it never asks.
        Assert.DoesNotContain(chip.DescendantsAndSelf(), e => e.Name.LocalName == "Button");
        Assert.DoesNotContain(chip.DescendantsAndSelf().SelectMany(e => e.Attributes()), a => a.Name.LocalName == "Command");
        Assert.NotNull(chip.Attribute("ToolTipService.ToolTip"));
        Assert.NotNull(chip.Attribute("AutomationProperties.Name"));
    }

    [Fact]
    public void OfflineModelNoticeIsInTheLiveOverlayWithRetry()
    {
        var notice = Named("OfflineModelNotice");
        Assert.Contains("OfflineModel.IsVisible", notice.Attribute("Visibility")!.Value);
        Assert.Contains(notice.Descendants(), e => e.Name.LocalName == "Button"
            && e.Attribute("Command")?.Value.Contains("OfflineModel.RetryCommand") == true);
    }

    [Fact]
    public void OverlayViewModelExposesWhatTheOverlayBinds()
    {
        string vm = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "ControlSources", "OverlayViewModel.cs.txt"));
        foreach (var member in new[] { "ShowDeviceFallingBehind", "DeviceFallingBehindTooltip", "OfflineModel" })
            Assert.Contains(member, vm);
        // The chip needs a live meeting that is not paused.
        Assert.Contains("IsListening && !IsUserPaused && IsDeviceFallingBehind", vm);
    }
}
