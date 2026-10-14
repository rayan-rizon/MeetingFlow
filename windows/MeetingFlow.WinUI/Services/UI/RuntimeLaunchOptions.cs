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
    public static bool CapturePreview => ReviewUI && Environment.GetCommandLineArgs().Contains("--preview-capture", StringComparer.OrdinalIgnoreCase);
    public static bool AuthPreview => ReviewUI && Environment.GetCommandLineArgs().Contains("--preview-auth", StringComparer.OrdinalIgnoreCase);
    public static bool ReportPreview => ReviewUI && Environment.GetCommandLineArgs().Contains("--preview-report", StringComparer.OrdinalIgnoreCase);
}
