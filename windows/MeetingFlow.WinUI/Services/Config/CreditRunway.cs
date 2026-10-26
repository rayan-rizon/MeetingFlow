namespace MeetingFlow.WinUI.Services;

/// <summary>How much meeting time an account has left, as a colour. macOS parity: <c>CreditRunway</c>.</summary>
public enum CreditRunwayLevel { Normal, Low, Critical }

public static class CreditRunway
{
    /// <summary>
    /// Low below 20% of the allowance, or under an hour of meetings once half is
    /// gone. Critical below 5%, or under 15 minutes once three quarters are gone.
    /// Measured on what is left (allowance plus Boost), not "% used": 70% used is
    /// 8 minutes on Free and still hours on Premium.
    /// </summary>
    public static CreditRunwayLevel Level(double remainingCredits, int creditLimit)
    {
        if (creditLimit <= 0) return CreditRunwayLevel.Normal;
        double share = remainingCredits / creditLimit;
        double minutes = remainingCredits / AppConfig.EstimatedMixedCreditsPerMinute;
        if (share < 0.05 || (minutes < 15 && share < 0.25)) return CreditRunwayLevel.Critical;
        if (share < 0.20 || (minutes < 60 && share < 0.5)) return CreditRunwayLevel.Low;
        return CreditRunwayLevel.Normal;
    }
}
