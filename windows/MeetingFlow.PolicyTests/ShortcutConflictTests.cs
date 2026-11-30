using System.Xml.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

[Collection("ShortcutBindingStore")]
public sealed class ShortcutConflictTests : IDisposable
{
    private readonly ShortcutBindingStore _previousStore = ShortcutBindingStore.Current;
    private readonly ShortcutBindingStore _store = new();
    private readonly Func<uint, bool, string?>? _previousProbe = AltGrGuard.Probe;

    public ShortcutConflictTests()
    {
        ShortcutBindingStore.Current = _store;
        AltGrGuard.Probe = null;
        ShortcutConflictService.Shared.Reset();
    }

    public void Dispose()
    {
        ShortcutConflictService.Shared.Reset();
        AltGrGuard.Probe = _previousProbe;
        ShortcutBindingStore.Current = _previousStore;
    }

    [Fact]
    public void ScanDetectsConflictsAcrossAnytimeOnScreenAndMeetingScopesBeforeSessionStarts()
    {
        var toggleChord = ShortcutCatalog.BoundChord("toggle")!;
        var captureChord = ShortcutCatalog.BoundChord("capture")!;
        var copyChord = ShortcutCatalog.BoundChord("copy")!;
        var custom = _store.Add("Shorter", "Make it shorter.")!;
        var customChord = new ShortcutChord(ShortcutChord.CtrlAlt, 'Q');
        Assert.Null(ShortcutCatalog.TrySetChord(custom.Id, customChord));

        var snapshot = ShortcutConflictDetector.Scan(
            chord => chord == toggleChord || chord == captureChord || chord == copyChord || chord == customChord
                ? new ShortcutProbeResult(ShortcutConflictKind.ClaimedByOtherApp, "Already registered by another app or Windows.")
                : null,
            shortcutsEnabled: true,
            isRecording: false);

        Assert.True(snapshot.HasConflicts);
        Assert.Equal(4, snapshot.AffectedEntryCount);
        Assert.True(snapshot.HasConflict("toggle"));
        Assert.True(snapshot.HasConflict("capture"));
        Assert.True(snapshot.HasConflict("copy"));
        Assert.True(snapshot.HasConflict(custom.Id));
        Assert.Equal("toggle", snapshot.PrimaryConflict!.EntryId);
        Assert.Contains("Ctrl+Shift+Space", snapshot.PreflightDetail());
        Assert.Contains("4 shortcuts", snapshot.PreflightDetail());
    }

    [Fact]
    public void ScanDetectsMultiKeySetConflictsAndFormatsClearGuidance()
    {
        var moveRight = new ShortcutChord(ShortcutChord.CtrlAlt, ShortcutCatalog.Vk.Right);
        var moveLeft = new ShortcutChord(ShortcutChord.CtrlAlt, ShortcutCatalog.Vk.Left);

        var snapshot = ShortcutConflictDetector.Scan(
            chord => chord == moveRight || chord == moveLeft
                ? new ShortcutProbeResult(ShortcutConflictKind.ClaimedByOtherApp, "Already registered by another app or Windows.")
                : null,
            shortcutsEnabled: true,
            isRecording: false);

        Assert.Equal(1, snapshot.AffectedEntryCount);
        Assert.Equal(2, snapshot.ForEntry("move").Count);
        var guidance = snapshot.EntryGuidance("move");
        Assert.NotNull(guidance);
        Assert.Contains("Ctrl+Alt+Left", guidance);
        Assert.Contains("Ctrl+Alt+Right", guidance);
        Assert.Contains("Unbind it in that app, or turn off Global shortcuts.", guidance);
    }

    [Fact]
    public void ScanDetectsAltGrTypingConflictsForMeetingScopedShortcuts()
    {
        AltGrGuard.Probe = (vk, shift) => vk == ShortcutCatalog.Vk.B && !shift ? "„" : null;

        var snapshot = ShortcutConflictDetector.Scan(
            _ => null,
            shortcutsEnabled: true,
            isRecording: false);

        var conflict = Assert.Single(snapshot.ForEntry("glance"));
        Assert.Equal(ShortcutConflictKind.TypesCharacter, conflict.Kind);
        Assert.Contains("„", conflict.Reason);
        Assert.Contains("Click the key to choose another combo.", snapshot.EntryGuidance("glance"));
    }

    [Fact]
    public void ScanReturnsNoConflictsWhenGlobalShortcutsAreDisabled()
    {
        _store.SetEnabled(false);
        var snapshot = ShortcutConflictDetector.Scan(
            _ => new ShortcutProbeResult(ShortcutConflictKind.ClaimedByOtherApp, "Taken"),
            shortcutsEnabled: false,
            isRecording: false);

        Assert.False(snapshot.HasConflicts);
        Assert.Empty(snapshot.Conflicts);
    }

    [Fact]
    public void ServicePreservesConflictsWhileRecordingAndReopensBannerWhenConflictSetChanges()
    {
        var toggleChord = ShortcutCatalog.BoundChord("toggle")!;
        var copyChord = ShortcutCatalog.BoundChord("copy")!;
        var service = ShortcutConflictService.Shared;

        var initial = service.Refresh(
            chord => chord == toggleChord
                ? new ShortcutProbeResult(ShortcutConflictKind.ClaimedByOtherApp, "Already registered by another app or Windows.")
                : null,
            isRecording: false);

        Assert.True(initial.HasConflicts);
        Assert.True(service.IsBannerVisible);

        service.DismissBanner();
        Assert.False(service.IsBannerVisible);

        // Recording suspends global hotkeys transiently; keep existing conflict state rather than flickering empty.
        var duringRecording = service.Refresh(_ => null, isRecording: true);
        Assert.True(duringRecording.HasConflicts);
        Assert.False(service.IsBannerVisible);

        // A new conflict appears: banner resurfaces automatically.
        var updated = service.Refresh(
            chord => chord == toggleChord || chord == copyChord
                ? new ShortcutProbeResult(ShortcutConflictKind.ClaimedByOtherApp, "Already registered by another app or Windows.")
                : null,
            isRecording: false);

        Assert.Equal(2, updated.AffectedEntryCount);
        Assert.True(service.IsBannerVisible);

        // Rebinding/resolving clears conflicts and banner state.
        var cleared = service.Refresh(_ => null, isRecording: false);
        Assert.False(cleared.HasConflicts);
        Assert.False(service.IsBannerVisible);
    }

    [Fact]
    public void OverlayPreflightAndSettingsWireProactiveConflictBannerAndRebindFlow()
    {
        var overlayXaml = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        var banner = overlayXaml.Descendants().SingleOrDefault(e => e.Attribute(x + "Name")?.Value == "ShortcutConflictBanner");
        Assert.NotNull(banner);
        Assert.Contains("ShowShortcutConflictBanner", banner!.Attribute("Visibility")!.Value);
        Assert.Contains("RebindShortcutConflictCommand", banner.ToString());
        Assert.Contains("DismissShortcutConflictCommand", banner.ToString());
        Assert.Contains("ChromelessButtonStyle", banner.ToString());
        Assert.Contains("ConflictBannerFill", banner.ToString());
        Assert.Contains("ControlBarKeycapFill", banner.ToString());

        var settingsXaml = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "SettingsWindow.xaml"));
        Assert.Contains(settingsXaml.Descendants(), e => e.Attribute(x + "Name")?.Value == "ShortcutsSection");

        var settingsShortcuts = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "ControlSources/SettingsWindow.Shortcuts.cs.txt"));
        Assert.Contains("BuildConflictSummaryBanner", settingsShortcuts);
        Assert.Contains("BuildInUseBadge", settingsShortcuts);
        Assert.Contains("RequestShortcutsFocus", settingsShortcuts);
        Assert.Contains("FocusRecordingCap", settingsShortcuts);
        Assert.Contains("_pendingRecordFocus", settingsShortcuts);
        Assert.Contains("\"In use\"", settingsShortcuts);

        var hotkeyService = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "ControlSources/HotkeyService.cs.txt"));
        Assert.Contains("SetWindowSubclass", hotkeyService);
        Assert.Contains("RemoveWindowSubclass", hotkeyService);
        Assert.DoesNotContain("GWLP_WNDPROC", hotkeyService);

        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "App.Composition.cs")))
            root = root.Parent;

        var appComposition = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "App.Composition.cs"));
        var appHotkeys = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "App.Hotkeys.cs"));
        var appSession = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "App.Session.cs"));
        var preflightDialog = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.PreflightDialog.cs"));
        var layoutStyle = File.ReadAllText(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.LayoutStyle.cs"));

        Assert.Contains("\"shortcuts\"", appComposition);
        Assert.Contains("PollIdleShortcutConflicts", appHotkeys);
        Assert.Contains("GetForegroundWindow", appHotkeys);
        Assert.Contains("RefreshShortcutConflicts()", appSession);
        Assert.Contains("\"Shortcuts\"", preflightDialog);
        Assert.Contains("OpenShortcutSettings", preflightDialog);
        Assert.Contains("ShortcutConflictBanner", layoutStyle);
    }

    [Fact]
    public void LiveBarDropsSecondaryKeycapsAndSpacerMinWidthBeforeClippingMinimizeButton()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.LiveBar.cs")))
            root = root.Parent;

        var liveBar = File.ReadAllText(Path.Combine(root!.FullName, "windows", "MeetingFlow.WinUI", "Views", "OverlayWindow.LiveBar.cs"));
        Assert.Contains("LiveScreenKeycap.Visibility = Visibility.Collapsed", liveBar);
        Assert.Contains("LiveAnswerKeycap.Visibility = Visibility.Collapsed", liveBar);
        Assert.Contains("BarSpacerColumn.MinWidth = level >= 2 ? 0", liveBar);
        Assert.Contains("InvalidateBarFit()", liveBar);
    }

    [Fact]
    public void MacSourcesHaveParityForProactiveConflictBannerPreflightAndSettings()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Main", "UnifiedView.swift")))
            root = root.Parent;

        var center = File.ReadAllText(Path.Combine(root!.FullName, "Sources", "MeetingFlow", "Core", "Models", "ShortcutRegistrationCenter.swift"));
        var unified = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Main", "UnifiedView.swift"));
        var controller = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Main", "UnifiedWindowController.swift"));
        var warningBanner = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Main", "WarningBannerView.swift"));
        var preflight = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "Services", "Preflight", "InterviewPreflight.swift"));
        var preflightView = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Components", "InterviewPreflightView.swift"));
        var row = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Settings", "ShortcutRecorderRow.swift"));
        var settings = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Settings", "ShortcutsSettingsContent.swift"));
        var settingsView = File.ReadAllText(Path.Combine(root.FullName, "Sources", "MeetingFlow", "UI", "Settings", "SettingsView.swift"));

        Assert.Contains("var isBannerVisible: Bool", center);
        Assert.Contains("var bannerTooltip: String?", center);
        Assert.Contains("func consumePendingScrollEntryID()", center);
        Assert.Contains("func requestRebind(", center);
        Assert.Contains("ShortcutConflictBannerView", unified);
        Assert.Contains("didActivateApplicationNotification", controller);
        Assert.Contains("BannerActionPressStyle", warningBanner);
        Assert.Contains("shortcutConflictDetail", preflight);
        Assert.Contains("case \"shortcuts\":", preflightView);
        Assert.Contains("Text(\"In use\")", row);
        Assert.Contains("marked \\\"In use\\\"", settings);
        Assert.Contains("consumePendingScrollEntryID", settingsView);
    }
}
