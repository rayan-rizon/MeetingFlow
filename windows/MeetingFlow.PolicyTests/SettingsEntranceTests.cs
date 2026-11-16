using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class SettingsEntranceTests
{
    [Fact]
    public void SettingsDoesNotRelayoutOrAnimateTheWholeWindowAfterItsFirstFrame()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "SettingsWindow.Navigation.cs")))
            root = root.Parent;

        var source = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "Views", "SettingsWindow.Initialization.cs"));
        Assert.DoesNotContain("WarmTabPages()", source);
        Assert.DoesNotContain("PlayEntrance()", source);
    }
}
