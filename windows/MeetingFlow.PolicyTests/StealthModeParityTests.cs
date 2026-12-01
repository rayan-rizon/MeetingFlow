using System.IO;
using System.Text.RegularExpressions;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// macOS sets <c>sharingType = .none</c> on ALL windows when Stealth Mode is ON.
/// Windows must call <c>WindowStealthManager.Apply</c> in every window that can
/// appear while stealth mode is active, and wire <c>AppPreferences.Shared.PropertyChanged</c>
/// for <c>StealthMode</c> to toggle it dynamically (same pattern as OverlayWindow).
/// </summary>
public sealed class StealthModeParityTests
{
    private static readonly string WinUIRoot = Path.GetFullPath(
        Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "MeetingFlow.WinUI"));

    private static string ReadSource(string relativePath)
    {
        var path = Path.Combine(WinUIRoot, relativePath);
        Assert.True(File.Exists(path), $"Source file not found: {path}");
        return File.ReadAllText(path);
    }

    // ── SettingsWindow ────────────────────────────────────────────────

    [Fact]
    public void SettingsWindow_AppliesStealthModeOnConstruction()
    {
        var source = ReadSource("Views/SettingsWindow.xaml.cs");
        Assert.Matches(new Regex(@"WindowStealthManager\.Apply\s*\(\s*this"), source);
    }

    [Fact]
    public void SettingsWindow_WiresStealthModePropertyChanged()
    {
        var source = ReadSource("Views/SettingsWindow.xaml.cs");
        // Must subscribe to PropertyChanged for StealthMode and call WindowStealthManager.Apply
        Assert.Contains("StealthMode", source);
        Assert.Matches(new Regex(@"PropertyChanged\s*\+="), source);
    }

    [Fact]
    public void SettingsWindow_UnsubscribesStealthModeOnClose()
    {
        var source = ReadSource("Views/SettingsWindow.xaml.cs");
        Assert.Matches(new Regex(@"PropertyChanged\s*-="), source);
    }

    // ── OnboardingWindow ──────────────────────────────────────────────

    [Fact]
    public void OnboardingWindow_AppliesStealthModeOnConstruction()
    {
        var source = ReadSource("Views/OnboardingWindow.xaml.cs");
        Assert.Matches(new Regex(@"WindowStealthManager\.Apply\s*\(\s*this"), source);
    }

    [Fact]
    public void OnboardingWindow_WiresStealthModePropertyChanged()
    {
        var source = ReadSource("Views/OnboardingWindow.xaml.cs");
        Assert.Contains("nameof(AppPreferences.StealthMode)", source);
    }

    [Fact]
    public void AppStealth_AppliesStealthToOnboardingWindow()
    {
        var source = ReadSource("App.Stealth.cs");
        Assert.Contains("_onboardingWindow", source);
        Assert.Matches(new Regex(@"WindowStealthManager\.Apply\s*\(\s*_onboardingWindow"), source);
    }

    // ── OverlayWindow (reference — must already pass) ────────────────

    [Fact]
    public void OverlayWindow_AlreadyAppliesStealthMode()
    {
        var source = ReadSource("Views/OverlayWindow.xaml.cs");
        Assert.Matches(new Regex(@"WindowStealthManager\.Apply\s*\(\s*this"), source);
    }

    [Fact]
    public void MeetingDetectedPromptWindow_AlreadyAppliesStealthMode()
    {
        var source = ReadSource("Views/MeetingDetectedPromptWindow.cs");
        Assert.Matches(new Regex(@"WindowStealthManager\.Apply\s*\(\s*this"), source);
    }

    // ── System Tray (macOS StatusBarController parity) ────────────────

    [Fact]
    public void AppTray_ForceCreatesCodeBehindTaskbarIconWhenShown()
    {
        var source = ReadSource("App.Tray.cs");
        Assert.Matches(new Regex(@"ForceCreate\s*\(\s*enablesEfficiencyMode\s*:\s*false\s*\)"), source);
        Assert.Contains("ApplyTrayStealth()", source);
        Assert.Contains("TrayMenuWindow", source);
        Assert.DoesNotContain("Questions:", source);

        var menuSource = ReadSource("Views/TrayMenuWindow.cs");
        Assert.Contains("\"Show/Hide Transcript\"", menuSource);
        Assert.Contains("\"Hide Meeting Flow\"", menuSource);
        Assert.Contains("\"Settings\"", menuSource);
        Assert.Contains("\"Sign In…\"", menuSource);
        Assert.Contains("\"Quit Meeting Flow\"", menuSource);
        Assert.Contains("\"Credits\"", menuSource);
        Assert.DoesNotContain("Questions:", menuSource);

        var shutdownSource = ReadSource("App.Shutdown.cs");
        Assert.Contains("await StopMeetingAsync()", shutdownSource);
        Assert.DoesNotContain("StopMeeting();", shutdownSource);
    }

    [Fact]
    public void AppStealth_TogglesTrayStealthLive()
    {
        var source = ReadSource("App.Stealth.cs");
        Assert.Contains("ApplyTrayStealth()", source);
        Assert.Contains("nameof(AppPreferences.StealthMode)", source);
    }

    [Fact]
    public void OverlayWindow_DefersInitialStealthUntilAfterActivationAndLoaded()
    {
        var initSource = ReadSource("Views/OverlayWindow.Initialization.cs");
        Assert.Contains("WindowHelper.SetCloaked(this, true)", initSource);
        Assert.DoesNotContain("WindowStealthManager.Apply(this", initSource);

        var xamlCs = ReadSource("Views/OverlayWindow.xaml.cs");
        Assert.Contains("WindowStealthManager.ApplyAsync(this, true)", xamlCs);
        Assert.Contains("WindowHelper.SetCloaked(this, false)", xamlCs);

        var liveAssist = ReadSource("Services/Response/LiveAssistService.cs");
        Assert.Contains("_answerReadyPlayer.CommandManager.IsEnabled = false", liveAssist);
    }
}
