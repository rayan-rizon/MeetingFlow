using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// The meeting top-up bar warns before the reserve, then escalates through it, and
/// a hidden stage never silences a more urgent one. macOS parity: MeetingCreditStageTests.swift.
/// </summary>
public sealed class MeetingCreditStageTests
{
    private static double Credits(double minutes) => minutes * AppConfig.EstimatedMixedCreditsPerMinute;

    [Fact]
    public void WarnsBeforeTheReserveTakesOver()
    {
        Assert.Equal(MeetingCreditStage.Low, MeetingCreditStages.Current(false, Credits(40), Credits(10)));
        Assert.Equal(MeetingCreditStage.EndingSoon, MeetingCreditStages.Current(false, Credits(9.5), Credits(10)));
        // Unlimited plans have no remaining figure: stays calm.
        Assert.Equal(MeetingCreditStage.Low, MeetingCreditStages.Current(false, null, 0));
    }

    [Fact]
    public void ReserveEscalatesAndAnEmptyReserveIsTheEnd()
    {
        Assert.Equal(MeetingCreditStage.OnReserve, MeetingCreditStages.Current(true, 0, Credits(12)));
        Assert.Equal(MeetingCreditStage.ReserveEnding, MeetingCreditStages.Current(true, 0, Credits(2)));
        Assert.Equal(MeetingCreditStage.ReserveEnding, MeetingCreditStages.Current(true, 0, 0));
    }

    [Fact]
    public void HidingOneStageDoesNotSilenceTheNext()
    {
        Assert.True(MeetingCreditStage.Low < MeetingCreditStage.EndingSoon);
        Assert.True(MeetingCreditStage.EndingSoon < MeetingCreditStage.OnReserve);
        Assert.True(MeetingCreditStage.OnReserve < MeetingCreditStage.ReserveEnding);
        Assert.False(MeetingCreditStage.EndingSoon.IsCritical());
        Assert.True(MeetingCreditStage.OnReserve.IsCritical());
    }

    [Fact]
    public void CaptionStopIsNotBlamedOnTheModel()
    {
        Assert.DoesNotContain("model", MeetingCreditStages.CaptionsStoppedWarning, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("Settings", MeetingCreditStages.CaptionsStoppedWarning);
    }
}
