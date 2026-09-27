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
}
