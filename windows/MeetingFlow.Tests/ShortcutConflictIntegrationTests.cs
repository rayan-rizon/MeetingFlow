using System.Runtime.InteropServices;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

[Collection("ProfileState")]
public sealed class ShortcutConflictIntegrationTests : IDisposable
{
    private readonly bool _previousMinimized = AppPreferences.Shared.ControlBarMinimized;

    public ShortcutConflictIntegrationTests()
    {
        AppPreferences.Shared.ControlBarMinimized = false;
        ShortcutConflictService.Shared.Reset();
    }

    public void Dispose()
    {
        ShortcutConflictService.Shared.Reset();
        AppPreferences.Shared.ControlBarMinimized = _previousMinimized;
    }

    [Fact]
    public void Preflight_OmitsShortcutsWhenClear_AndFlagsConflictsBeforeStart()
    {
        var clean = InterviewPreflightService.Current(ShortcutConflictSnapshot.Empty);
        Assert.DoesNotContain(clean.Checks, check => check.Title == "Shortcuts");

        var toggleChord = ShortcutCatalog.DefaultChord("toggle")!;
        var conflictSnapshot = new ShortcutConflictSnapshot(
            [
                new ShortcutConflict(
                    "toggle",
                    "Show or hide the overlay",
                    ShortcutScope.Anytime,
                    toggleChord,
                    Rebindable: true,
                    IsCustom: false,
                    ShortcutConflictKind.ClaimedByOtherApp,
                    "Already registered by another app or Windows."),
            ],
            ShortcutsEnabled: true);

        var withConflict = InterviewPreflightService.Current(conflictSnapshot);
        var shortcutCheck = Assert.Single(withConflict.Checks, check => check.Title == "Shortcuts");
        Assert.Equal(InterviewPreflightState.Limited, shortcutCheck.State);
        Assert.Contains(toggleChord.Label, shortcutCheck.Detail);
        Assert.Contains("in use by another app", shortcutCheck.Detail);
        Assert.True(withConflict.OverallState is InterviewPreflightState.Limited or InterviewPreflightState.NeedsAttention);
    }

    [Fact]
    public void OverlayViewModel_SurfacesProactiveConflictBannerAndRespectsDismissal()
    {
        var captureChord = ShortcutCatalog.DefaultChord("capture")!;
        ShortcutConflictService.Shared.Refresh(
            chord => chord == captureChord
                ? new ShortcutProbeResult(ShortcutConflictKind.ClaimedByOtherApp, "Already registered by another app or Windows.")
                : null,
            isRecording: false);

        using var vm = new OverlayViewModel();

        Assert.True(vm.HasShortcutConflictBanner);
        Assert.True(vm.ShowShortcutConflictBanner);
        Assert.True(vm.ShowBanner);
        Assert.False(vm.ShowScreenKeycap);
        Assert.Equal("Read the screen hotkey", vm.ShortcutConflictPrefix);
        Assert.Equal(captureChord.Keys, vm.ShortcutConflictKeys);
        Assert.Contains("is in use", vm.ShortcutConflictSuffix);

        vm.DismissShortcutConflictCommand.Execute(null);

        Assert.False(vm.HasShortcutConflictBanner);
        Assert.False(vm.ShowShortcutConflictBanner);
        Assert.False(vm.ShowBanner);
        Assert.False(vm.ShowScreenKeycap);
    }

    [Fact]
    public void HotkeyService_ProbeChordDetectsLiveWin32HotkeyOwnedByAnotherCaller()
    {
        using var service = new HotkeyService();
        // Pick an uncommon chord that won't collide with system defaults, and bind it as an external caller first.
        uint modifiers = ShortcutChord.CtrlAlt | ShortcutChord.Shift;
        uint key = 0x7A; // F11
        var chord = new ShortcutChord(modifiers, key);
        const int externalHotkeyId = 0xB777;

        bool externalRegistered = RegisterHotKey(IntPtr.Zero, externalHotkeyId, modifiers, key);
        if (!externalRegistered)
        {
            // If F11 is already taken on the test machine, probing it must still report a conflict!
            var alreadyTaken = service.ProbeChord(chord);
            Assert.NotNull(alreadyTaken);
            Assert.Equal(ShortcutConflictKind.ClaimedByOtherApp, alreadyTaken!.Kind);
            return;
        }

        try
        {
            var conflict = service.ProbeChord(chord);
            Assert.NotNull(conflict);
            Assert.Equal(ShortcutConflictKind.ClaimedByOtherApp, conflict!.Kind);
            Assert.Contains("Already registered", conflict.Reason);
        }
        finally
        {
            UnregisterHotKey(IntPtr.Zero, externalHotkeyId);
        }

        Assert.Null(service.ProbeChord(chord));
    }

    [Fact]
    public void HotkeyService_SubclassDispatchesWmHotkeyOnRealHwndAndStopsAfterUnregister()
    {
        const uint wmHotkey = 0x0312;
        const int customId = 0x55AA;
        var hwnd = CreateWindowEx(0, "STATIC", "HotkeyTestTarget", 0, 0, 0, 1, 1, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        Assert.NotEqual(IntPtr.Zero, hwnd);

        try
        {
            using var service = new HotkeyService();
            service.Initialize(hwnd);

            var modifiers = (HotkeyService.ModifierKeys)(ShortcutChord.CtrlAlt | ShortcutChord.Shift);
            const HotkeyService.VirtualKey f11 = (HotkeyService.VirtualKey)0x7A;
            const HotkeyService.VirtualKey f12 = (HotkeyService.VirtualKey)0x7B;
            int firedCount = 0;

            bool registered = service.Register(customId, modifiers, f12, () => firedCount++);
            if (!registered)
            {
                // Fall back to F11 if F12 is reserved globally on the host OS (Windows kernel reserves F12 under debugger).
                registered = service.Register(customId, modifiers, f11, () => firedCount++);
            }

            if (registered)
            {
                SendMessage(hwnd, wmHotkey, (IntPtr)customId, IntPtr.Zero);
                Assert.Equal(1, firedCount);

                service.Unregister(customId);
                SendMessage(hwnd, wmHotkey, (IntPtr)customId, IntPtr.Zero);
                Assert.Equal(1, firedCount);
            }
        }
        finally
        {
            DestroyWindow(hwnd);
        }
    }

    [Fact]
    public void HotkeyService_RuntimeRegistrationFailureRefreshesSharedConflictState()
    {
        var previousStore = ShortcutBindingStore.Current;
        var isolatedStore = new ShortcutBindingStore();
        ShortcutBindingStore.Current = isolatedStore;
        var custom = isolatedStore.Add("Conflict Probe", "Test prompt")!;
        uint modifiers = ShortcutChord.CtrlAlt | ShortcutChord.Shift;
        uint key = 0x7A; // F11
        var chord = new ShortcutChord(modifiers, key);
        Assert.Null(ShortcutCatalog.TrySetChord(custom.Id, chord));

        const int externalHotkeyId = 0xB888;
        bool externalRegistered = RegisterHotKey(IntPtr.Zero, externalHotkeyId, modifiers, key);
        var hwnd = CreateWindowEx(0, "STATIC", "HotkeyConflictTarget", 0, 0, 0, 1, 1, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        Assert.NotEqual(IntPtr.Zero, hwnd);

        try
        {
            using var service = new HotkeyService();
            service.Initialize(hwnd);
            service.SetMeetingShortcutsEnabled(true);

            if (externalRegistered || service.ProbeChord(chord) is not null)
            {
                Assert.True(ShortcutConflictService.Shared.Current.HasConflict(custom.Id));
            }
        }
        finally
        {
            if (externalRegistered) UnregisterHotKey(IntPtr.Zero, externalHotkeyId);
            DestroyWindow(hwnd);
            ShortcutBindingStore.Current = previousStore;
        }
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateWindowEx(uint extendedStyle, string className, string title, uint style,
        int x, int y, int width, int height, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr parameter);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
}
