using System;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

internal static class RuntimeLaunchOptions
{
    public static bool ShowOnboarding => Environment.GetCommandLineArgs().Contains("--onboarding", StringComparer.OrdinalIgnoreCase);
    public static bool ShowSettings => Environment.GetCommandLineArgs().Contains("--settings", StringComparer.OrdinalIgnoreCase);
    // Process-local review mode makes the development overlay available to screenshot tools.
    // It never changes the user's saved discretion preferences.
    public static bool ReviewUI => Environment.GetCommandLineArgs().Contains("--ui-review", StringComparer.OrdinalIgnoreCase);
    public static bool LayoutPreview => ReviewUI && Environment.GetCommandLineArgs().Contains("--preview-layout", StringComparer.OrdinalIgnoreCase);
    // Local UI fixture: exercises meeting controls without capture or provider requests.
    public static bool MeetingPreview => LayoutPreview && Environment.GetCommandLineArgs().Contains("--preview-meeting", StringComparer.OrdinalIgnoreCase);
    /// <summary><c>--preview-stealth</c>: draws the Stealth Mode rim without touching the saved preference, for screenshots.</summary>
    public static bool StealthPreview => ReviewUI && Environment.GetCommandLineArgs().Contains("--preview-stealth", StringComparer.OrdinalIgnoreCase);
    /// <summary>Process-local native popup-affinity probe; never changes saved preferences.</summary>
    public static bool VerifyStealthPopovers => ReviewUI && Environment.GetCommandLineArgs().Contains("--verify-stealth-popovers", StringComparer.OrdinalIgnoreCase);
    /// <summary><c>--layout-style=classic|refined</c> (review builds): which overlay layout to open, for side-by-side checks.</summary>
    public static string? LayoutStyleOverride
    {
        get
        {
            if (!ReviewUI) return null;
            var arg = Environment.GetCommandLineArgs().FirstOrDefault(a => a.StartsWith("--layout-style=", StringComparison.OrdinalIgnoreCase));
            return arg is null ? null : OverlayLayoutStyles.Normalize(arg[15..]);
        }
    }
    /// <summary><c>--theme=light|dark</c> (review builds): which appearance to open with, for side-by-side checks.</summary>
    public static string? ThemeOverride
    {
        get
        {
            if (!ReviewUI) return null;
            var arg = Environment.GetCommandLineArgs().FirstOrDefault(a => a.StartsWith("--theme=", StringComparison.OrdinalIgnoreCase));
            var value = arg is null ? null : arg[8..].ToLowerInvariant();
            return value is "light" or "dark" ? value : null;
        }
    }
    /// <summary><c>--settings-tab=N</c> (review builds): which Settings tab <c>--settings</c> opens.</summary>
    public static int? SettingsTab
    {
        get
        {
            if (!ReviewUI) return null;
            var arg = Environment.GetCommandLineArgs().FirstOrDefault(a => a.StartsWith("--settings-tab=", StringComparison.OrdinalIgnoreCase));
            return arg is not null && int.TryParse(arg[15..], out var n) ? n : null;
        }
    }
    /// <summary><c>--open-settings-after-ms=N</c> (review builds): open Settings N ms after launch, with the bar visible, to test the hand-off.</summary>
    public static int? OpenSettingsAfterMs
    {
        get
        {
            if (!ReviewUI) return null;
            var arg = Environment.GetCommandLineArgs().FirstOrDefault(a => a.StartsWith("--open-settings-after-ms=", StringComparison.OrdinalIgnoreCase));
            return arg is not null && int.TryParse(arg[25..], out var n) ? n : null;
        }
    }
    /// <summary><c>--onboarding-step=N</c> (review builds): opens the wizard on step N (0 = first) with a use case picked.</summary>
    public static int? OnboardingStep
    {
        get
        {
            if (!ReviewUI) return null;
            var arg = Environment.GetCommandLineArgs().FirstOrDefault(a => a.StartsWith("--onboarding-step=", StringComparison.OrdinalIgnoreCase));
            return arg is not null && int.TryParse(arg[18..], out var n) ? n : null;
        }
    }
    /// <summary><c>--cycle-tabs</c> (review builds): switches Settings through every tab and logs how long each switch took to render.</summary>
    public static bool CycleTabs => ReviewUI && Environment.GetCommandLineArgs().Contains("--cycle-tabs", StringComparer.OrdinalIgnoreCase);
    public static bool CapturePreview => ReviewUI && Environment.GetCommandLineArgs().Contains("--preview-capture", StringComparer.OrdinalIgnoreCase);
    public static bool AuthPreview => ReviewUI && Environment.GetCommandLineArgs().Contains("--preview-auth", StringComparer.OrdinalIgnoreCase);
    public static bool ReportPreview => ReviewUI && Environment.GetCommandLineArgs().Contains("--preview-report", StringComparer.OrdinalIgnoreCase);

    /// <summary>
    /// <c>--preview-calendar[=today|tomorrow|empty|loading|unclear]</c>: stands sample meetings in for the real
    /// calendars so the Today cards can be checked without anyone's events (macOS <c>debug/seed-calendar</c>).
    /// </summary>
    public static string? CalendarPreviewKind
    {
        get
        {
            if (!ReviewUI) return null;
            var arg = Environment.GetCommandLineArgs().FirstOrDefault(a => a.StartsWith("--preview-calendar", StringComparison.OrdinalIgnoreCase));
            if (arg is null) return null;
            var at = arg.IndexOf('=');
            return at < 0 || at == arg.Length - 1 ? "today" : arg[(at + 1)..].ToLowerInvariant();
        }
    }
}
