using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// The start check's Transcription row: a model that is on its way (or will be set up when the meeting
/// starts) is neutral, not "unavailable". The Swift twin is InterviewPreflightTests.swift.
/// </summary>
public class OfflineModelPreflightTests
{
    [Theory]
    [InlineData(OfflineModelPhase.Idle, true)]
    [InlineData(OfflineModelPhase.Downloading, true)]
    [InlineData(OfflineModelPhase.Loading, true)]
    [InlineData(OfflineModelPhase.Ready, false)]
    [InlineData(OfflineModelPhase.Failed, false)]
    [InlineData(OfflineModelPhase.Paused, false)]
    [InlineData(OfflineModelPhase.Cancelled, false)]
    public void OnlyAModelOnItsWayIsPreparing(OfflineModelPhase phase, bool preparing) =>
        Assert.Equal(preparing, OfflineModelResources.IsPreparing(phase));

    [Fact]
    public void ANotYetStartedModelIsNotCalledUnavailable()
    {
        var detail = OfflineModelResources.SetupDetail(OfflineModelPhase.Idle);
        Assert.Equal("The offline model is set up when the meeting starts.", detail);
        Assert.DoesNotContain("unavailable", detail, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void ARealFailureStillSaysSo()
    {
        Assert.Equal("Not enough storage", OfflineModelResources.SetupDetail(OfflineModelPhase.Failed, "Not enough storage"));
        Assert.Equal(OfflineModelResources.UnavailableMessage, OfflineModelResources.SetupDetail(OfflineModelPhase.Failed));
    }
}
