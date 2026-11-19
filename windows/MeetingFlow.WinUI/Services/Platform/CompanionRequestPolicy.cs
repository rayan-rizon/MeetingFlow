using System;
using System.Net;
using System.Net.Sockets;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// What the companion server accepts on its plain-HTTP LAN port. Kept apart from the
/// socket code so the rules can be tested without a network.
/// </summary>
internal static class CompanionRequestPolicy
{
    /// <summary>The page is one document: inline script and style, a WebSocket to the same host, nothing remote.</summary>
    public const string ContentSecurityPolicy =
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data: blob:; " +
        "connect-src 'self' ws: wss:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'";

    public static string? HeaderValue(string request, string name)
    {
        var lines = request.Split("\r\n");
        for (var i = 1; i < lines.Length; i++)
        {
            if (lines[i].Length == 0) break;
            var colon = lines[i].IndexOf(':');
            if (colon > 0 && lines[i].AsSpan(0, colon).Trim().Equals(name, StringComparison.OrdinalIgnoreCase))
                return lines[i][(colon + 1)..].Trim();
        }
        return null;
    }

    /// <summary>The path of the request line, or null when there is none.</summary>
    public static string? Target(string request)
    {
        var line = request.Split("\r\n")[0].Split(' ', StringSplitOptions.RemoveEmptyEntries);
        return line.Length >= 2 ? line[1] : null;
    }

    public static bool IsCompanionPageRequest(string request) =>
        request.StartsWith("GET ", StringComparison.OrdinalIgnoreCase) && Target(request) == "/";

    /// <summary>
    /// The Host header must be this machine's numeric address or <c>localhost</c> (the pairing link is
    /// always numeric). A web page that makes the browser resolve its own hostname to this LAN address
    /// (DNS rebinding) arrives with that hostname and is refused.
    /// </summary>
    public static bool HasLocalHost(string request)
    {
        var host = HeaderValue(request, "Host");
        if (string.IsNullOrEmpty(host)) return false;

        string name;
        if (host.StartsWith('['))
        {
            var close = host.IndexOf(']');
            if (close < 0) return false;
            var inner = host[1..close];
            var scope = inner.IndexOf('%');
            if (scope >= 0) inner = inner[..scope];
            return IPAddress.TryParse(inner, out var v6) && v6.AddressFamily == AddressFamily.InterNetworkV6;
        }

        name = host;
        var colon = host.LastIndexOf(':');
        if (colon >= 0)
        {
            var port = host[(colon + 1)..];
            if (port.Length == 0 || !port.All(char.IsAsciiDigit)) return false;
            name = host[..colon];
        }
        if (name.Equals("localhost", StringComparison.OrdinalIgnoreCase)) return true;
        return IsDottedQuad(name);
    }

    private static bool IsDottedQuad(string value)
    {
        var parts = value.Split('.');
        if (parts.Length != 4) return false;
        foreach (var part in parts)
            if (part.Length is 0 or > 3 || !part.All(char.IsAsciiDigit) || int.Parse(part) > 255) return false;
        return true;
    }

    /// <summary>A browser always sends Origin on a WebSocket handshake; a page from another site must not open one. Native clients send none.</summary>
    public static bool IsSameOriginIfPresent(string request)
    {
        var origin = HeaderValue(request, "Origin");
        if (origin is null) return true;
        var host = HeaderValue(request, "Host");
        if (host is null || !Uri.TryCreate(origin, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttp) return false;
        var authority = uri.IsDefaultPort ? uri.Host : $"{uri.Host}:{uri.Port}";
        // Uri brackets IPv6 hosts; Host headers do too.
        return string.Equals(authority, host, StringComparison.OrdinalIgnoreCase);
    }
}
