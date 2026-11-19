using System;
using System.Diagnostics;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// The only way the app hands a server-supplied address to the shell. With
/// <c>UseShellExecute = true</c> Windows will run a local program, a script, a UNC path
/// or any registered URI handler, so an address that came over the network must be an
/// https link to a site, never anything else.
/// </summary>
internal static class ExternalLinks
{
    public static bool TryGetHttps(string? value, out Uri uri)
    {
        uri = null!;
        if (string.IsNullOrWhiteSpace(value)) return false;
        if (!Uri.TryCreate(value.Trim(), UriKind.Absolute, out var parsed)) return false;
        if (parsed.Scheme != Uri.UriSchemeHttps || parsed.IsUnc || string.IsNullOrEmpty(parsed.Host)) return false;
        if (!string.IsNullOrEmpty(parsed.UserInfo)) return false;
        uri = parsed;
        return true;
    }

    /// <summary>Opens an https link in the default browser; anything else throws.</summary>
    public static void OpenInBrowser(string? value)
    {
        if (!TryGetHttps(value, out var uri))
            throw new InvalidOperationException("The server returned an unexpected link.");
        Process.Start(new ProcessStartInfo { FileName = uri.AbsoluteUri, UseShellExecute = true });
    }
}
