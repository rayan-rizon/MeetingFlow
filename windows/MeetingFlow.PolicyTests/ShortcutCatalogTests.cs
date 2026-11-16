using System.Text.RegularExpressions;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// The shortcut catalog (macOS ShortcutCatalogTests): every key listed in Settings, the Ctrl+Alt+/
/// cheat sheet and the tooltips comes from one list, and no two entries may share a key.
/// </summary>
[Collection("ShortcutBindingStore")]
public sealed class ShortcutCatalogTests
{
    private static string Read(string name) => File.ReadAllText(Path.Combine(AppContext.BaseDirectory, name));

    private static ShortcutEntry Entry(string id) => ShortcutCatalog.All.Single(entry => entry.Id == id);

    [Fact]
    public void NoTwoShortcutsShareAKey()
    {
        // Scopes are registered at different times, but two entries on one key and modifiers would
        // still let one silently win whenever both are on. Compared with the modifiers: show/hide
        // (Ctrl+Shift+Space) and the command layer (Ctrl+Alt+Space) share Space, not a chord.
        var keys = ShortcutCatalog.All.SelectMany(entry => entry.VirtualKeys.Select(key => (entry.Modifiers, key))).ToArray();
        Assert.Equal(keys.Length, keys.Distinct().Count());
    }

    [Fact]
    public void EveryShortcutIsListedWithKeysAndAScope()
    {
        foreach (var scope in Enum.GetValues<ShortcutScope>())
            Assert.NotEmpty(ShortcutCatalog.EntriesIn(scope));
        foreach (var entry in ShortcutCatalog.All)
        {
            Assert.False(string.IsNullOrWhiteSpace(entry.Title), entry.Id);
            if (entry.Id != "startStop") Assert.NotEmpty(entry.Keys);
        }
        Assert.Equal(ShortcutCatalog.All.Count, ShortcutCatalog.All.Select(entry => entry.Id).Distinct().Count());
        Assert.Equal(ShortcutCatalog.All.Count(entry => entry.HasKey), ShortcutCatalog.Groups().Sum(group => group.Entries.Count));
    }

    [Fact]
    public void TheMeetingBasicsAreAlwaysOnOrMeetingScoped()
    {
        // Start/stop, answer now, copy, pause and the cheat sheet that lists the rest.
        Assert.Null(ShortcutCatalog.DefaultChord("startStop"));
        Assert.Equal("Ctrl+K", ShortcutCatalog.Label("capture"));
        Assert.Equal("Ctrl+J", ShortcutCatalog.Label("note"));
        Assert.Equal("Ctrl+Alt+/", ShortcutCatalog.Label("cheatSheet"));
        Assert.Equal("Ctrl+Alt+C", ShortcutCatalog.Label("copy"));
        Assert.Equal("Ctrl+Alt+L", ShortcutCatalog.Label("pause"));
        Assert.Equal("Ctrl+Alt+B", ShortcutCatalog.Label("glance"));
        Assert.Equal("Alt+Enter", ShortcutCatalog.Label("answerNow"));
        Assert.Equal(ShortcutScope.Anytime, Entry("startStop").Scope);
        Assert.Equal(ShortcutScope.Anytime, Entry("cheatSheet").Scope);
        Assert.Equal(ShortcutScope.Meeting, Entry("copy").Scope);
        Assert.Equal(ShortcutScope.Meeting, Entry("pause").Scope);
        Assert.Equal(ShortcutScope.Meeting, Entry("glance").Scope);
    }

    [Fact]
    public void ShowHideFollowsTheChosenShortcut()
    {
        var toggle = ShortcutCatalog.For("ctrlAltM").Single(entry => entry.Id == "toggle");
        Assert.Equal("Ctrl+Alt+M", toggle.Label);
        Assert.Equal(new[] { "Ctrl", "Shift", "Space" }, ShortcutCatalog.For(null).Single(entry => entry.Id == "toggle").Keys.ToArray());
    }

    [Fact]
    public void NoShortcutTakesAKeyWindowsOwns()
    {
        // Ctrl+Alt+Delete is the secure attention sequence and Ctrl+Alt+Tab is the sticky Alt+Tab.
        var used = ShortcutCatalog.All.SelectMany(entry => entry.VirtualKeys).ToHashSet();
        Assert.DoesNotContain(0x2Eu, used);
        Assert.DoesNotContain(0x09u, used);
    }

    [Fact]
    public void LabelsMatchTheVirtualKeysTheyAreRegisteredWith()
    {
        // Labels are typed by hand next to key codes. A single-letter label must be its own
        // virtual-key code (VK_A…VK_Z are the ASCII capitals); the pairs a user would notice if
        // they drifted are pinned by name.
        foreach (var entry in ShortcutCatalog.All.Where(entry => entry.VirtualKeys.Count == 1))
        {
            var last = entry.Keys.Last();
            if (last.Length == 1 && last[0] is >= 'A' and <= 'Z')
                Assert.Equal((uint)last[0], entry.VirtualKeys[0]);
        }
        Assert.Equal(0x47u, ShortcutCatalog.Vk.G);
        Assert.Equal(0x43u, ShortcutCatalog.Vk.C);
        Assert.Equal(0x4Cu, ShortcutCatalog.Vk.L);
        Assert.Equal(0x42u, ShortcutCatalog.Vk.B);
        Assert.Equal(0xBFu, ShortcutCatalog.Vk.Slash);
        Assert.Equal(4, Entry("move").VirtualKeys.Count);
        Assert.Equal(ShortcutCatalog.RefineCount, Entry("refine").VirtualKeys.Count);
        Assert.Equal(0x31u, Entry("refine").VirtualKeys[0]);
        Assert.Equal(0x35u, Entry("refine").VirtualKeys.Last());
    }

    [Fact]
    public void HotkeyIdsAreUnique()
    {
        // A reused WM_HOTKEY id makes RegisterHotKey replace a handler without warning. 21…25 are
        // the five refine chips (HotkeyRefineFirst + index).
        var ids = Regex.Matches(Read("ControlSources/HotkeyService.cs.txt"), @"public const int (Hotkey\w+)\s*=\s*(\d+);")
            .Select(match => (Name: match.Groups[1].Value, Id: int.Parse(match.Groups[2].Value)))
            .ToList();
        Assert.NotEmpty(ids);
        var taken = ids.SelectMany(item => item.Name == "HotkeyRefineFirst"
            ? Enumerable.Range(item.Id, ShortcutCatalog.RefineCount) : new[] { item.Id }).ToList();
        Assert.Equal(taken.Count, taken.Distinct().Count());
        // 100… belong to the shortcuts the user made, one id each.
        var customFirst = ids.Single(item => item.Name == "HotkeyCustomFirst").Id;
        Assert.Equal(HotkeyServiceCustomFirst, customFirst);
        Assert.DoesNotContain(ids.Where(item => item.Name != "HotkeyCustomFirst").Select(item => item.Id),
            id => id >= customFirst && id < customFirst + ShortcutBindingStore.MaxCustom);
    }

    private const int HotkeyServiceCustomFirst = 100;

    [Fact]
    public void AlwaysOnShortcutsRegisterAtStartupAndMeetingOnesWhileAMeetingRuns()
    {
        var source = Read("ControlSources/HotkeyService.cs.txt");
        var alwaysOn = Between(source, "private void RegisterAlwaysOnShortcuts(", "/// <summary>A key was rebound");
        var meeting = Between(source, "public void SetMeetingShortcutsEnabled(", "// ── Registration failures");
        // Each is registered from the user's key for that id, so a rebound key is the one that is taken.
        foreach (var id in new[] { "startStop", "cheatSheet", "toggleApp", "toggle" })
        {
            Assert.Contains($"RegisterBound(\"{id}\"", alwaysOn);
            Assert.DoesNotContain($"RegisterBound(\"{id}\"", meeting);
        }
        foreach (var id in new[] { "copy", "pause", "glance", "note", "answerNow" })
        {
            Assert.Contains($"RegisterBound(\"{id}\"", meeting);
            Assert.DoesNotContain($"RegisterBound(\"{id}\"", alwaysOn);
        }
        // Ctrl+Alt+Shift+S, the old immediate stop, is gone: Ctrl+Alt+G twice replaces it.
        Assert.DoesNotContain("HotkeyStopCapture", source);
        Assert.DoesNotContain("OnStopCapture", source);
        // The meeting-only ids are released again when the meeting ends.
        Assert.Contains("for (var id = HotkeyCopyAnswer; id <= HotkeyGlance; id++) Unregister(id);", meeting);
        // Your own shortcuts are meeting-only too, and the master switch gates every registration.
        Assert.Contains("HotkeyCustomFirst + slot", meeting);
        Assert.Contains("ShortcutBindingStore.Current.IsEnabled", source);
    }

    [Fact]
    public void KeysOtherAppsUseAreHeldOnlyWhileTheyHaveSomethingToDo()
    {
        foreach (var id in new[] { "capture", "recapture", "lastCapture", "clickThrough", "move" })
            Assert.Equal(ShortcutScope.OnScreen, Entry(id).Scope);
        Assert.Equal(ShortcutScope.Meeting, Entry("scroll").Scope);
        Assert.Equal(ShortcutScope.AnswerWriting, Entry("stopAnswer").Scope);
        Assert.Equal("Esc", Entry("stopAnswer").Label);

        var source = Read("ControlSources/HotkeyService.cs.txt");
        var alwaysOn = Between(source, "private void RegisterAlwaysOnShortcuts(", "/// <summary>A key was rebound");
        var onScreen = Between(source, "public void SetOnScreenShortcutsEnabled(", "public void SetAnswerWritingShortcutsEnabled(");
        foreach (var id in new[] { "capture", "recapture", "clickThrough" })
        {
            Assert.Contains($"RegisterBound(\"{id}\"", onScreen);
            Assert.DoesNotContain($"RegisterBound(\"{id}\"", alwaysOn);
        }
        Assert.DoesNotContain("HotkeyMoveLeft", alwaysOn);
        Assert.Contains("RegisterBound(\"stopAnswer\"", Between(source, "public void SetAnswerWritingShortcutsEnabled(", "private void RefreshScrollShortcuts("));
        // Alt+Down / Up follow the answer on screen in a meeting, or the open capture panel: never on all day.
        Assert.Contains("(_meetingShortcutsOn && _answerVisible) || _capturePanelShortcutsOn", source);
    }

    [Fact]
    public void KeyHintsShowForCtrlAltAloneAndListWhatCanBeDoneNow()
    {
        Assert.True(ShortcutCatalog.IsHintChord(ctrl: true, alt: true, shift: false, win: false));
        Assert.False(ShortcutCatalog.IsHintChord(ctrl: true, alt: false, shift: false, win: false));
        Assert.False(ShortcutCatalog.IsHintChord(ctrl: true, alt: true, shift: true, win: false));
        Assert.False(ShortcutCatalog.IsHintChord(ctrl: true, alt: true, shift: false, win: true));

        var meeting = ShortcutCatalog.HintStrip(isMeeting: true, isWriting: true);
        Assert.Equal("Esc", meeting[0].Keys);
        Assert.DoesNotContain(meeting, hint => hint.Title == "Scroll");
        Assert.DoesNotContain(ShortcutCatalog.HintStrip(isMeeting: true, isWriting: false), hint => hint.Title == "Stop");
        Assert.Contains(ShortcutCatalog.HintStrip(isMeeting: false, isWriting: false), hint => hint.Title == "Read screen");
    }

    [Fact]
    public void EveryRebindableShortcutHasABoundRegistration()
    {
        var source = Read("ControlSources/HotkeyService.cs.txt");
        foreach (var entry in ShortcutCatalog.All.Where(entry => entry.Rebindable))
        {
            Assert.Equal(entry.Default, ShortcutCatalog.DefaultChord(entry.Id));
            Assert.Contains($"RegisterBound(\"{entry.Id}\"", source);
        }
    }

    [Fact]
    public void TooltipsShowTheNewKeys()
    {
        var overlay = Read("OverlayWindow.xaml");
        Assert.Contains($"Glance mode: key points only ({ShortcutCatalog.Label("glance")})", overlay);
        // The toolbar has no Copy button any more (macOS parity); Ctrl+Alt+C copies.
        Assert.DoesNotContain("Command=\"{Binding CopyResponseCommand}\"", overlay);
        Assert.False(string.IsNullOrEmpty(ShortcutCatalog.Label("copy")));
        Assert.Contains("ToolTipService.ToolTip=\"{Binding MeetingButtonTooltip}\"", overlay);
        Assert.Contains("ToolTipService.ToolTip=\"{Binding PauseButtonTooltip}\"", overlay);
        Assert.Equal("Start a meeting", ShortcutCatalog.StartStopHelp(false));
        Assert.Equal("Stop the meeting (asks to confirm)", ShortcutCatalog.StartStopHelp(true));
        Assert.Contains(ShortcutCatalog.Label("pause"), ShortcutCatalog.PauseHelp(false));
        Assert.Contains(ShortcutCatalog.Label("pause"), ShortcutCatalog.PauseHelp(true));
    }

    [Fact]
    public void SettingsAndTheCheatSheetListTheCatalogNotHandWrittenKeys()
    {
        var settings = Read("SettingsWindow.xaml");
        Assert.Contains("x:Name=\"ShortcutsHost\"", settings);
        Assert.DoesNotContain("Ctrl + Alt + Enter", settings);
        Assert.DoesNotContain("Ctrl + Alt + 1–5", settings);
        // The rows are built from the catalog and the user's keys, not typed in.
        var builder = Read("ControlSources/SettingsWindow.Shortcuts.cs.txt");
        Assert.Contains("ShortcutCatalog.Groups(includeUnbound: true)", builder);
        Assert.Contains("ShortcutCatalog.TrySetChord(", builder);

        // The cheat sheet is a layer of the overlay, so Stealth Mode hides it with the rest.
        var overlay = Read("OverlayWindow.xaml");
        Assert.Contains("x:Name=\"ShortcutCheatSheet\"", overlay);
        Assert.Contains("Visibility=\"{Binding IsCheatSheetOpen, Converter={StaticResource BoolToVisibilityConverter}}\"", overlay);
        Assert.Contains("ItemsSource=\"{Binding ShortcutGroupsLeft}\"", overlay);
        Assert.Contains("x:Name=\"ShortcutToast\"", overlay);
    }

    private static string Between(string source, string start, string end)
    {
        var from = source.IndexOf(start, StringComparison.Ordinal);
        Assert.True(from >= 0, start);
        var to = source.IndexOf(end, from, StringComparison.Ordinal);
        Assert.True(to > from, end);
        return source[from..to];
    }
}
