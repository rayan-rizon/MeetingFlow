using Xunit;

namespace MeetingFlow.PolicyTests;

// Some rebindable shortcuts ship unbound (start/stop has no default key) or are switched off by the user.
// HotkeyService.RegisterBound used to dereference BoundChord(id)! unconditionally, so an unbound shortcut threw
// on every launch, aborted hotkey registration and made ShowOverlay log "Failed to show overlay window".
public sealed class HotkeyDefaultsTests
{
    private static string Read(params string[] parts)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Views"))) dir = dir.Parent;
        return File.ReadAllText(Path.Combine(new[] { dir!.FullName, "MeetingFlow.WinUI" }.Concat(parts).ToArray()));
    }

    [Fact]
    public void RegisterBound_SkipsAShortcutThatHasNoKey()
    {
        var service = Read("Services", "Platform", "HotkeyService.cs");
        var start = service.IndexOf("private bool RegisterBound(", StringComparison.Ordinal);
        Assert.True(start >= 0);
        var body = service.Substring(start, 700);
        Assert.DoesNotContain("BoundChord(shortcutId)!", body);
        Assert.Contains("if (chord is null) return false;", body);
    }
}
