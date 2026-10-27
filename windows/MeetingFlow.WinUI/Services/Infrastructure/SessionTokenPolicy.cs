using System;
using System.Text;
using System.Text.Json;

namespace MeetingFlow.WinUI.Services;

// Reads expiry only; identity and permissions are always validated by Supabase.
public static class SessionTokenPolicy
{
    /// <summary>How long before expiry a still-valid token is refreshed in the background.</summary>
    public const int BackgroundRefreshLeadSeconds = 300;

    public static bool NeedsRefresh(string? token, DateTimeOffset now, int leadSeconds = 60)
    {
        if (string.IsNullOrWhiteSpace(token)) return true;
        try
        {
            var parts = token.Split('.');
            if (parts.Length != 3) return true;
            var payload = parts[1].Replace('-', '+').Replace('_', '/');
            payload = payload.PadRight((payload.Length + 3) / 4 * 4, '=');
            using var json = JsonDocument.Parse(Encoding.UTF8.GetString(Convert.FromBase64String(payload)));
            return !json.RootElement.TryGetProperty("exp", out var expiry)
                || !expiry.TryGetInt64(out var seconds)
                || seconds <= now.ToUnixTimeSeconds() + leadSeconds;
        }
        catch (Exception ex) when (ex is FormatException or JsonException or InvalidOperationException)
        {
            return true;
        }
    }

    /// <summary>
    /// Whether an auth failure means the session itself is invalid, as opposed to the
    /// network or the server being unavailable. Only these may delete stored tokens.
    /// macOS parity: <c>SupabaseService.isDefinitiveAuthRejection</c>.
    /// </summary>
    public static bool IsDefinitiveAuthRejection(Exception error) =>
        error is SupabaseException failure &&
        (failure.Message is "Not authenticated" or "No refresh token" or "Refresh failed" ||
         // 402 = Supabase restricting the project (org over quota): our
         // outage, not an invalid session. Rejecting on it signs everyone out.
         failure.StatusCode is >= 400 and < 500 and not 402 and not 408 and not 429);

    /// <summary>Restore retry backoff: 2, 4, 8, 16, 32 s, then once a minute.</summary>
    public static TimeSpan RestoreRetryDelay(int attempt) =>
        TimeSpan.FromSeconds(Math.Min(60, 2 << Math.Clamp(attempt, 0, 5)));
}
