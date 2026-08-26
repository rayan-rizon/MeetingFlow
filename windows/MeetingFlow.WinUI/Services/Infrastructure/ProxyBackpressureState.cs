using System;
using System.Collections.Generic;
using System.Globalization;
using System.Net.Http.Headers;
using System.Threading;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Process-wide interpretation of proxy backpressure headers. Main responses
/// update this state; speculative and prefetch work consult it before creating
/// background spend. The primary answer path is never shed by this class.
/// </summary>
public static class ProxyBackpressureState
{
    private static int _budgetRemaining = int.MaxValue;
    private static int _shedBackground;
    private static long _lastUpdatedTicks;

    public static int BudgetRemaining => Volatile.Read(ref _budgetRemaining);
    public static bool ShouldShedBackground => Volatile.Read(ref _shedBackground) != 0;
    public static DateTime LastUpdatedUtc => new(Interlocked.Read(ref _lastUpdatedTicks), DateTimeKind.Utc);

    public static void Update(HttpHeaders headers)
    {
        if (headers.TryGetValues("x-budget-remaining", out var budgetValues))
        {
            var raw = budgetValues.FirstOrDefault();
            if (int.TryParse(raw, NumberStyles.Integer, CultureInfo.InvariantCulture, out var budget))
                Interlocked.Exchange(ref _budgetRemaining, Math.Max(0, budget));
        }

        if (headers.TryGetValues("x-shed-background", out var shedValues))
        {
            var raw = shedValues.FirstOrDefault();
            var shed = string.Equals(raw, "1", StringComparison.OrdinalIgnoreCase) ||
                       string.Equals(raw, "true", StringComparison.OrdinalIgnoreCase) ||
                       string.Equals(raw, "yes", StringComparison.OrdinalIgnoreCase);
            Interlocked.Exchange(ref _shedBackground, shed ? 1 : 0);
        }

        Interlocked.Exchange(ref _lastUpdatedTicks, DateTime.UtcNow.Ticks);
    }

    public static void Reset()
    {
        Interlocked.Exchange(ref _budgetRemaining, int.MaxValue);
        Interlocked.Exchange(ref _shedBackground, 0);
        Interlocked.Exchange(ref _lastUpdatedTicks, DateTime.UtcNow.Ticks);
    }

    private static string? FirstOrDefault(this IEnumerable<string> values)
    {
        foreach (var value in values) return value;
        return null;
    }
}
