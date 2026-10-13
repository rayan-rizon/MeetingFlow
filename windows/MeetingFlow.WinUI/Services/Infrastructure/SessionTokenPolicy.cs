using System;
using System.Text;
using System.Text.Json;

namespace MeetingFlow.WinUI.Services;

// Reads expiry only; identity and permissions are always validated by Supabase.
public static class SessionTokenPolicy
{
    public static bool NeedsRefresh(string? token, DateTimeOffset now)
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
                || seconds <= now.ToUnixTimeSeconds() + 60;
        }
        catch (Exception ex) when (ex is FormatException or JsonException or InvalidOperationException)
        {
            return true;
        }
    }
}
