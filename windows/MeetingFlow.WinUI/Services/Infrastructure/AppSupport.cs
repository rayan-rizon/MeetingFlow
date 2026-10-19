using System;
using System.Reflection;
using System.Runtime.InteropServices;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Where the app sends people for help, release notes and legal pages, and the
/// facts support asks for first (macOS <c>AppLinks</c> / <c>AppDiagnostics</c>).
/// One list, so the Settings page, the tray menu and the support email agree.
/// </summary>
public static class AppSupport
{
    public static readonly Uri Website = new("https://meetingflowapp.com");
    public static readonly Uri Download = new("https://meetingflowapp.com/download");
    public static readonly Uri Help = new("https://meetingflowapp.com/help");
    public static readonly Uri Contact = new("https://meetingflowapp.com/contact");
    public static readonly Uri Changelog = new("https://meetingflowapp.com/changelog");
    public static readonly Uri Privacy = new("https://meetingflowapp.com/privacy");
    public static readonly Uri Terms = new("https://meetingflowapp.com/terms");
    public const string SupportEmail = "support@meetingflowapp.com";

    /// <summary>The packaged version (set by publish-windows.ps1 from <c>-Version</c>).</summary>
    public static string CurrentVersion()
    {
        var assembly = Assembly.GetEntryAssembly() ?? Assembly.GetExecutingAssembly();
        string? informational = assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
        if (!string.IsNullOrWhiteSpace(informational))
        {
            // "1.2.3+commit" → "1.2.3"
            int plus = informational.IndexOf('+');
            return plus > 0 ? informational[..plus] : informational;
        }

        return assembly.GetName().Version?.ToString(3) ?? "—";
    }

    public static string Diagnostics(
        string version,
        string osDescription,
        string architecture,
        string routing,
        string engine,
        bool updatesEnabled) =>
        string.Join('\n',
            $"Meeting Flow {version}",
            $"{osDescription} · {architecture}",
            $"Transcription: {routing} / {engine}",
            $"Updates: {(updatesEnabled ? "on" : "off")}");

    public static string OsDescription() => RuntimeInformation.OSDescription;

    public static string Architecture() => RuntimeInformation.ProcessArchitecture.ToString().ToLowerInvariant();

    /// <summary>
    /// A support email pre-filled with the diagnostics, so the first reply is not
    /// "which version are you on?". Contains no account, transcript or profile data.
    /// </summary>
    public static Uri SupportEmailUri(string diagnostics)
    {
        string body = "Hi Meeting Flow team,\n\n(Describe what happened here.)\n\n— Diagnostics —\n" + diagnostics + "\n";
        return new Uri(
            $"mailto:{SupportEmail}?subject={Uri.EscapeDataString("Meeting Flow support request")}&body={Uri.EscapeDataString(body)}");
    }
}
