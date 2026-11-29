using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

public enum PromoOfferStyle
{
    Strip,
    Toast,
}

/// <summary>
/// A limited-time offer an admin switched on. The server only sends offers live
/// right now; every rule here is checked again on the device because the text
/// and link are server data, and the clock decides expiry. macOS parity: <c>PromoOffer</c>.
/// </summary>
public sealed record PromoOffer(
    string Id,
    PromoOfferStyle Style,
    string Title,
    string? Body,
    string? CtaLabel,
    string? CtaUrl,
    DateTimeOffset StartsAt,
    DateTimeOffset EndsAt,
    int Priority,
    bool Dismissible,
    string? MinAppVersion)
{
    private sealed class WireRow
    {
        [JsonPropertyName("id")] public string? Id { get; set; }
        [JsonPropertyName("style")] public string? Style { get; set; }
        [JsonPropertyName("title")] public string? Title { get; set; }
        [JsonPropertyName("body")] public string? Body { get; set; }
        [JsonPropertyName("cta_label")] public string? CtaLabel { get; set; }
        [JsonPropertyName("cta_url")] public string? CtaUrl { get; set; }
        [JsonPropertyName("starts_at")] public string? StartsAt { get; set; }
        [JsonPropertyName("ends_at")] public string? EndsAt { get; set; }
        [JsonPropertyName("priority")] public int? Priority { get; set; }
        [JsonPropertyName("dismissible")] public bool? Dismissible { get; set; }
        [JsonPropertyName("min_app_version")] public string? MinAppVersion { get; set; }
    }

    /// <summary>
    /// Decodes the server's list. A row this build cannot read (a style added later,
    /// a missing field) is skipped, never fatal: one odd offer must not hide the
    /// others or break the screen.
    /// </summary>
    public static IReadOnlyList<PromoOffer> DecodeList(string json)
    {
        if (string.IsNullOrWhiteSpace(json)) return Array.Empty<PromoOffer>();
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Array) return Array.Empty<PromoOffer>();
            var list = new List<PromoOffer>();
            foreach (var element in doc.RootElement.EnumerateArray())
            {
                if (TryDecodeElement(element) is { } offer) list.Add(offer);
            }
            return list;
        }
        catch (JsonException)
        {
            return Array.Empty<PromoOffer>();
        }
    }

    private static PromoOffer? TryDecodeElement(JsonElement element)
    {
        try
        {
            var row = element.Deserialize<WireRow>();
            if (row is null || string.IsNullOrEmpty(row.Id) || row.Title is null) return null;
            PromoOfferStyle style;
            if (string.Equals(row.Style, "strip", StringComparison.Ordinal)) style = PromoOfferStyle.Strip;
            else if (string.Equals(row.Style, "toast", StringComparison.Ordinal)) style = PromoOfferStyle.Toast;
            else return null;

            if (!DateTimeOffset.TryParse(row.StartsAt, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var starts))
                return null;
            if (!DateTimeOffset.TryParse(row.EndsAt, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var ends))
                return null;

            return new PromoOffer(
                Id: row.Id,
                Style: style,
                Title: row.Title,
                Body: row.Body,
                CtaLabel: row.CtaLabel,
                CtaUrl: row.CtaUrl,
                StartsAt: starts,
                EndsAt: ends,
                Priority: row.Priority ?? 0,
                Dismissible: row.Dismissible ?? true,
                MinAppVersion: row.MinAppVersion);
        }
        catch (JsonException)
        {
            return null;
        }
    }
}

/// <summary>
/// Pure selection, sanitization, and formatting rules for offers.
/// macOS parity: <c>PromoOfferPolicy</c>.
/// </summary>
public static class PromoOfferPolicy
{
    public const int MaxTitleLength = 80;
    public const int MaxBodyLength = 200;
    public const int MaxCtaLength = 24;

    private static readonly HashSet<string> AllowedHosts = new(StringComparer.OrdinalIgnoreCase)
    {
        "meetingflowapp.com",
        "www.meetingflowapp.com",
    };

    /// <summary>
    /// Offer links open only our own site over https. The URL is server data:
    /// no other host, no credentials in the URL, no app or file schemes.
    /// </summary>
    public static Uri? SafeUrl(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        if (!Uri.TryCreate(text.Trim(), UriKind.Absolute, out var uri)) return null;
        if (!string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase)) return null;
        if (uri.IsUnc || !string.IsNullOrEmpty(uri.UserInfo)) return null;
        if (!uri.IsDefaultPort && uri.Port != 443) return null;
        if (!AllowedHosts.Contains(uri.Host)) return null;
        return uri;
    }

    /// <summary>
    /// Returns the offer as it may be shown (text clamped), or null when it must
    /// not be shown: no title, or a non-empty link that fails <see cref="SafeUrl"/>.
    /// </summary>
    public static PromoOffer? Sanitized(PromoOffer offer)
    {
        var title = offer.Title.Trim();
        if (title.Length == 0) return null;

        string? url = null;
        if (!string.IsNullOrEmpty(offer.CtaUrl))
        {
            var safe = SafeUrl(offer.CtaUrl);
            if (safe is null) return null;
            url = safe.AbsoluteUri;
        }

        var trimmedBody = offer.Body?.Trim();
        var body = string.IsNullOrEmpty(trimmedBody) ? null : Truncate(trimmedBody, MaxBodyLength);

        string? ctaLabel = null;
        if (url is not null)
        {
            var trimmedLabel = offer.CtaLabel?.Trim();
            var rawLabel = string.IsNullOrEmpty(trimmedLabel) ? "View offer" : trimmedLabel;
            ctaLabel = Truncate(rawLabel, MaxCtaLength);
        }

        return offer with
        {
            Title = Truncate(title, MaxTitleLength),
            Body = body,
            CtaLabel = ctaLabel,
            CtaUrl = url,
        };
    }

    public static PromoOffer? Select(
        IReadOnlyList<PromoOffer> offers,
        PromoOfferStyle style,
        DateTimeOffset now,
        IReadOnlySet<string> dismissed,
        bool meetingActive,
        string appVersion)
    {
        if (meetingActive) return null;

        PromoOffer? best = null;
        foreach (var candidate in offers)
        {
            if (candidate.Style != style) continue;
            if (candidate.StartsAt > now || now >= candidate.EndsAt) continue;
            if (dismissed.Contains(candidate.Id)) continue;
            if (!MeetsMinVersion(appVersion, candidate.MinAppVersion)) continue;

            var clean = Sanitized(candidate);
            if (clean is null) continue;

            if (best is null || CompareOrder(clean, best) < 0)
                best = clean;
        }
        return best;
    }

    public static string RemainingText(DateTimeOffset endsAt, DateTimeOffset now)
    {
        var seconds = (endsAt - now).TotalSeconds;
        if (seconds <= 0) return "Ended";
        int days = (int)(seconds / 86_400);
        if (days >= 1) return days == 1 ? "1 day left" : $"{days} days left";
        int hours = (int)(seconds / 3600);
        if (hours >= 1) return hours == 1 ? "1 hour left" : $"{hours} hours left";
        return "Ends soon";
    }

    private static int CompareOrder(PromoOffer left, PromoOffer right)
    {
        if (left.Priority != right.Priority) return right.Priority.CompareTo(left.Priority);
        if (left.EndsAt != right.EndsAt) return left.EndsAt.CompareTo(right.EndsAt);
        return string.Compare(left.Id, right.Id, StringComparison.Ordinal);
    }

    private static bool MeetsMinVersion(string appVersion, string? minVersion)
    {
        if (string.IsNullOrWhiteSpace(minVersion)) return true;
        return CompareNumericVersions(appVersion, minVersion) >= 0;
    }

    internal static int CompareNumericVersions(string left, string right)
    {
        static int[] ParseParts(string text)
        {
            var segments = text.Trim().Split('.', StringSplitOptions.RemoveEmptyEntries);
            var parts = new int[segments.Length];
            for (int i = 0; i < segments.Length; i++)
            {
                var digits = new string(segments[i].TakeWhile(char.IsDigit).ToArray());
                parts[i] = int.TryParse(digits, NumberStyles.Integer, CultureInfo.InvariantCulture, out int v) ? v : 0;
            }
            return parts;
        }

        var a = ParseParts(left);
        var b = ParseParts(right);
        int len = Math.Max(a.Length, b.Length);
        for (int i = 0; i < len; i++)
        {
            int av = i < a.Length ? a[i] : 0;
            int bv = i < b.Length ? b[i] : 0;
            if (av != bv) return av.CompareTo(bv);
        }
        return 0;
    }

    private static string Truncate(string value, int maxLength) =>
        value.Length <= maxLength ? value : value[..maxLength];
}

/// <summary>
/// Offers the person closed. Stored as ids, bounded so it cannot grow forever.
/// macOS parity: <c>PromoDismissals</c>.
/// </summary>
public sealed class PromoDismissals
{
    public const int Limit = 50;

    private readonly List<string> _all;
    private readonly Action<IReadOnlyList<string>> _persist;

    public PromoDismissals(IReadOnlyList<string>? initial = null, Action<IReadOnlyList<string>>? persist = null)
    {
        _all = initial is null ? new List<string>() : initial.Where(id => !string.IsNullOrEmpty(id)).Distinct(StringComparer.Ordinal).TakeLast(Limit).ToList();
        _persist = persist ?? (_ => { });
    }

    public IReadOnlyList<string> All => _all;

    public bool Contains(string id) => _all.Contains(id, StringComparer.Ordinal);

    public void Dismiss(string id)
    {
        if (string.IsNullOrEmpty(id) || Contains(id)) return;
        _all.Add(id);
        if (_all.Count > Limit) _all.RemoveRange(0, _all.Count - Limit);
        _persist(_all.ToArray());
    }
}

/// <summary>
/// Holds the offers the server says are live and answers "what may be shown right now".
/// Expiry is decided by the clock at the moment of asking, so an offer that ends while
/// the app stays open disappears without a refresh. macOS parity: <c>PromoOfferCenter</c>.
/// </summary>
public sealed class PromoOfferCoordinator
{
    private readonly Func<CancellationToken, Task<IReadOnlyList<PromoOffer>>> _fetch;
    private readonly Func<bool> _isSignedIn;
    private readonly Func<bool> _isMeetingActive;
    private readonly string _appVersion;
    private readonly Func<DateTimeOffset> _clock;
    private readonly PromoDismissals _dismissals;
    private readonly Action<string> _logError;
    private readonly Action<Uri> _openUrl;

    private IReadOnlyList<PromoOffer> _offers = Array.Empty<PromoOffer>();
    private DateTimeOffset? _lastRefresh;

    public event Action? Changed;

    public PromoOfferCoordinator(
        Func<CancellationToken, Task<IReadOnlyList<PromoOffer>>> fetch,
        Func<bool> isSignedIn,
        Func<bool> isMeetingActive,
        string appVersion,
        Func<DateTimeOffset> clock,
        PromoDismissals dismissals,
        Action<string>? logError = null,
        Action<Uri>? openUrl = null)
    {
        _fetch = fetch;
        _isSignedIn = isSignedIn;
        _isMeetingActive = isMeetingActive;
        _appVersion = appVersion;
        _clock = clock;
        _dismissals = dismissals;
        _logError = logError ?? (_ => { });
        _openUrl = openUrl ?? (_ => { });
    }

    public IReadOnlyList<PromoOffer> Offers => _offers;
    public IReadOnlyList<string> DismissedIds => _dismissals.All;

    public PromoOffer? OfferFor(PromoOfferStyle style)
    {
        var dismissed = new HashSet<string>(_dismissals.All, StringComparer.Ordinal);
        return PromoOfferPolicy.Select(
            _offers,
            style,
            _clock(),
            dismissed,
            _isMeetingActive(),
            _appVersion);
    }

    public async Task RefreshAsync(CancellationToken cancellationToken = default)
    {
        if (!_isSignedIn())
        {
            if (_offers.Count > 0)
            {
                _offers = Array.Empty<PromoOffer>();
                Changed?.Invoke();
            }
            return;
        }

        try
        {
            _offers = await _fetch(cancellationToken);
            _lastRefresh = _clock();
            Changed?.Invoke();
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // Ignore cancellation
        }
        catch (Exception ex)
        {
            // Offline or server busy: keep what was shown; the clock still retires expired offers.
            _logError($"Offers unavailable: {ex.Message}");
        }
    }

    public Task RefreshIfStaleAsync(TimeSpan? maxAge = null, CancellationToken cancellationToken = default)
    {
        var limit = maxAge ?? TimeSpan.FromSeconds(60);
        if (_lastRefresh is { } last && (_clock() - last) < limit)
            return Task.CompletedTask;
        return RefreshAsync(cancellationToken);
    }

    public void Dismiss(PromoOffer offer)
    {
        if (!offer.Dismissible) return;
        _dismissals.Dismiss(offer.Id);
        Changed?.Invoke();
    }

    public static Uri? LinkToOpen(PromoOffer offer) => PromoOfferPolicy.SafeUrl(offer.CtaUrl);

    public void Open(PromoOffer offer)
    {
        if (LinkToOpen(offer) is { } url) _openUrl(url);
    }
}
