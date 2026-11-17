using Xunit;

namespace MeetingFlow.PolicyTests;

// Opening Settings from the control bar used to flash: a fresh WinUI window paints a blank frame with the DWM
// open animation before XAML renders. The window cloaks itself on creation; the opener reveals it at the first
// real frame and only then hides the bar, so the hand-off is one step.
public sealed class SettingsOpenFlashTests
{
    private static string Source(params string[] parts)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return File.ReadAllText(Path.Combine(new[] { dir!.FullName, "MeetingFlow.WinUI" }.Concat(parts).ToArray()));
    }

    [Fact]
    public void SettingsWindow_CloaksItselfBeforeAnyResizeOrPresenterChange()
    {
        var src = Source("Views", "SettingsWindow.xaml.cs");
        var init = src.IndexOf("this.InitializeComponent();", StringComparison.Ordinal);
        var cloak = src.IndexOf("WindowHelper.SetCloaked(this, true);", StringComparison.Ordinal);
        var resize = src.IndexOf("appWindow.Resize(", StringComparison.Ordinal);
        Assert.True(init >= 0 && cloak > init, "cloak must follow InitializeComponent");
        Assert.True(cloak < resize, "cloak must come before the first resize/move/presenter change");
    }

    [Fact]
    public void Opener_RevealsWindowBeforeHidingTheBar()
    {
        var src = Source("App.Settings.cs");
        var reveal = src.IndexOf("WindowHelper.SetCloaked(window, false);", StringComparison.Ordinal);
        var hideBar = src.IndexOf("HideOverlayForSettings();", reveal, StringComparison.Ordinal);
        Assert.True(reveal >= 0 && hideBar > reveal, "uncloak, then hide the control bar");
    }

    [Fact]
    public void Opener_NeverLeavesSettingsCloakedIfNoFrameArrives()
    {
        var src = Source("App.Settings.cs");
        Assert.Contains("_settingsRevealGuard", src);
        Assert.Contains("TimeSpan.FromMilliseconds(600)", src);
    }

    [Fact]
    public void ReusedWindow_IsForegroundedBeforeTheBarHides()
    {
        var src = Source("App.Settings.cs");
        var bring = src.IndexOf("WindowHelper.BringToFront(window);", StringComparison.Ordinal);
        var hide = src.IndexOf("HideOverlayForSettings();", bring, StringComparison.Ordinal);
        Assert.True(bring >= 0 && hide > bring);
    }
}
