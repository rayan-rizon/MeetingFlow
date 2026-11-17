using Xunit;

namespace MeetingFlow.PolicyTests;

// macOS animates the capture panel (rise + fade in, fade + settle out) and the banners (8 px drop, 0.2 s in, 0.15 s out).
// Both surfaces are shown and hidden from code so the departure can finish before they collapse; a Visibility binding
// put back in XAML would silently turn the motion off.
public sealed class PresenceMotionTests
{
    private static string Root()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return Path.Combine(dir!.FullName, "MeetingFlow.WinUI");
    }

    private static string Xaml() => File.ReadAllText(Path.Combine(Root(), "Views", "OverlayWindow.xaml"));

    [Fact]
    public void CapturePanelHost_IsShownFromCode_NotByABinding()
    {
        var xaml = Xaml();
        var start = xaml.IndexOf("x:Name=\"CodePanelHost\"", StringComparison.Ordinal);
        Assert.True(start > 0);
        var tag = xaml.Substring(start, xaml.IndexOf('>', start) - start);
        Assert.DoesNotContain("{Binding", tag);
    }

    [Fact]
    public void FeedbackBanners_AreShownFromCode_NotByABinding()
    {
        var xaml = Xaml();
        var start = xaml.IndexOf("x:Name=\"FeedbackBanners\"", StringComparison.Ordinal);
        Assert.True(start > 0);
        var tag = xaml.Substring(start, xaml.IndexOf('>', start) - start);
        Assert.DoesNotContain("Visibility=\"{Binding", tag);
    }

    [Fact]
    public void Motion_EnablesTranslationBeforeStoppingIt()
    {
        // Stopping an animation on a property the visual has not registered is E_INVALIDARG, which crashed the app.
        var code = File.ReadAllText(Path.Combine(Root(), "Views", "OverlayWindow.CaptureMotion.cs"));
        var enable = code.IndexOf("SetIsTranslationEnabled", StringComparison.Ordinal);
        var stop = code.IndexOf("StopAnimation(\"Translation\")", StringComparison.Ordinal);
        Assert.True(enable > 0 && stop > enable);
    }
}
