namespace MeetingFlow.WinUI.Services;

/// <summary>
/// The one row-fit rule FlowLayoutPanel uses in both measure and arrange. Layout rounding at 125% and
/// 150% scaling can arrange a panel up to one physical pixel narrower than it measured, so a row that
/// measured as one line must not wrap on arrange: widths within <see cref="RoundingTolerance"/> fit.
/// </summary>
public static class FlowRowPolicy
{
    /// <summary>One DIP covers a whole physical pixel at every scale from 100% up.</summary>
    public const double RoundingTolerance = 1.0;

    public static bool FitsOnRow(double currentX, double spacing, double childWidth, double available) =>
        double.IsInfinity(available) || currentX + spacing + childWidth <= available + RoundingTolerance;
}
