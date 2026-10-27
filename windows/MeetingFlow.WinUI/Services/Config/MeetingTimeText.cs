using System.Globalization;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Credits → estimated meeting time, at <see cref="AppConfig.EstimatedMixedCreditsPerMinute"/>.
/// Minutes read naturally up to two hours; beyond that "933m" is harder to
/// judge than "15.6h".
/// </summary>
public static class MeetingTimeText
{
    public static string FromCredits(int credits)
    {
        int minutes = System.Math.Max(1, (int)(credits / AppConfig.EstimatedMixedCreditsPerMinute));
        return minutes < 120
            ? $"{minutes}m"
            : (minutes / 60.0).ToString("0.#", CultureInfo.InvariantCulture) + "h";
    }

    /// <summary>
    /// "about 13 min", "about 2 h 25 min", "under a minute" — the low-credit bar
    /// leads with the time a balance buys, because a bare credit count has no
    /// scale. macOS parity: <c>MeetingCreditEstimate.describe</c>.
    /// </summary>
    public static string Describe(double credits)
    {
        double minutes = credits / AppConfig.EstimatedMixedCreditsPerMinute;
        if (minutes < 1) return "under a minute";
        int rounded = (int)System.Math.Round(minutes, System.MidpointRounding.AwayFromZero);
        if (rounded < 60) return $"about {rounded} min";
        int hours = rounded / 60, remainder = rounded % 60;
        // Past ten hours the minutes are noise.
        return hours >= 10 || remainder < 5 ? $"about {hours} h" : $"about {hours} h {remainder} min";
    }

    /// <summary>
    /// "~55 min", "~220 min", "~1,100 min" for plan and Boost cards: an estimate,
    /// so rounded to 5 below 100, to 10 below 1,000, then to 50 (web
    /// <c>formatMeetingTime</c>, macOS <c>MeetingCreditEstimate.planMinutes</c>).
    /// </summary>
    public static string PlanMinutes(double credits)
    {
        double minutes = credits / AppConfig.EstimatedMixedCreditsPerMinute;
        int step = minutes < 100 ? 5 : minutes < 1000 ? 10 : 50;
        int rounded = System.Math.Max(step, (int)System.Math.Round(minutes / step, System.MidpointRounding.AwayFromZero) * step);
        return "~" + rounded.ToString("N0", CultureInfo.InvariantCulture) + " min";
    }

    /// <summary>Fewer than this many minutes left reads as urgent.</summary>
    public const double UrgentMinutes = 3.0;

    public static double Minutes(double credits) => credits / AppConfig.EstimatedMixedCreditsPerMinute;
}
