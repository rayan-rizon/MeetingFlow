using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class MicrophoneRoutingTests
{
    private static readonly MicrophoneEndpoint Headset = new("bt", "AirBuds Hands-Free", true);
    private static readonly MicrophoneEndpoint Wired = new("array", "Microphone Array", false);

    [Fact]
    public void BluetoothDefaultSwitchesToAWiredMicrophone()
    {
        Assert.Equal(Wired, MicrophoneRoutingPolicy.PreferredInput(Headset, new[] { Headset, Wired }, avoidBluetooth: true));
    }

    [Fact]
    public void WiredDefaultsTheOptOutAndNoAlternativeKeepTheSystemChoice()
    {
        Assert.Null(MicrophoneRoutingPolicy.PreferredInput(Wired, new[] { Headset, Wired }, avoidBluetooth: true));
        Assert.Null(MicrophoneRoutingPolicy.PreferredInput(Headset, new[] { Headset, Wired }, avoidBluetooth: false));
        Assert.Null(MicrophoneRoutingPolicy.PreferredInput(Headset, new[] { Headset }, avoidBluetooth: true));
    }

    [Theory]
    [InlineData("BTHENUM", true)]
    [InlineData("BTHHFENUM", true)]
    [InlineData("BTHLEDevice", true)]
    [InlineData("USB", false)]
    [InlineData("HDAUDIO", false)]
    [InlineData(null, false)]
    public void BluetoothIsReadFromTheBusEnumerator(string? enumerator, bool expected)
    {
        Assert.Equal(expected, MicrophoneRoutingPolicy.IsBluetoothEnumerator(enumerator));
    }

    // ── Route changes while a meeting runs ──────────────────

    [Fact]
    public void AHeadsetConnectingWhileFollowingTheDefaultReopensOnTheWiredMic()
    {
        var chosen = MicrophoneRoutingPolicy.PreferredInput(Headset, new[] { Headset, Wired }, avoidBluetooth: true)!;
        Assert.True(MicrophoneRecoveryPolicy.ShouldReopen(ActiveMicrophone.FollowingDefault("array"), Headset.Id, chosen.Id));
    }

    [Fact]
    public void AHeadsetComingAndGoingLeavesThePinnedMicAlone()
    {
        // Pinned to the array mic: the default flipping either way changes nothing.
        Assert.False(MicrophoneRecoveryPolicy.ShouldReopen(ActiveMicrophone.PinnedTo("array"), Headset.Id, "array"));
        // Headset gone: the default is the array mic again, which is open already.
        Assert.False(MicrophoneRecoveryPolicy.ShouldReopen(ActiveMicrophone.PinnedTo("array"), "array", null));
    }

    [Fact]
    public void AWiredHeadsetPluggedInWhilePinnedIsPickedUp()
    {
        Assert.True(MicrophoneRecoveryPolicy.ShouldReopen(ActiveMicrophone.PinnedTo("array"), "usb", null));
        Assert.False(MicrophoneRecoveryPolicy.ShouldReopen(ActiveMicrophone.FollowingDefault("usb"), "usb", null));
    }

    [Fact]
    public void APickedMicrophoneBeingUnpluggedOrReplugged()
    {
        Assert.True(MicrophoneRecoveryPolicy.ShouldReopen(ActiveMicrophone.PinnedTo("usb"), "array", null));
        Assert.True(MicrophoneRecoveryPolicy.ShouldReopen(ActiveMicrophone.FollowingDefault("array"), "array", "usb"));
        Assert.False(MicrophoneRecoveryPolicy.ShouldReopen(ActiveMicrophone.PinnedTo("usb"), "array", "usb"));
    }

    [Fact]
    public void NoDefaultMidSwitchDoesNotTriggerAReopen() =>
        Assert.False(MicrophoneRecoveryPolicy.ShouldReopen(ActiveMicrophone.FollowingDefault("array"), null, null));

    [Fact]
    public void RecoveryRetriesQuicklyThenSlowlyThenStops()
    {
        Assert.Equal(1, MicrophoneRecoveryPolicy.DelaySeconds(1));
        Assert.Equal(8, MicrophoneRecoveryPolicy.DelaySeconds(4));
        Assert.Equal(15, MicrophoneRecoveryPolicy.DelaySeconds(10));
        Assert.Null(MicrophoneRecoveryPolicy.DelaySeconds(11));
        Assert.Null(MicrophoneRecoveryPolicy.DelaySeconds(0));
    }

    [Fact]
    public void RestartsBackOffAfterThreeInAMinute()
    {
        var limiter = new MicrophoneRestartLimiter();
        var start = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
        Assert.True(limiter.AllowRestart(start));
        Assert.True(limiter.AllowRestart(start.AddSeconds(3)));
        Assert.True(limiter.AllowRestart(start.AddSeconds(6)));
        Assert.False(limiter.AllowRestart(start.AddSeconds(9)));
        Assert.True(limiter.AllowRestart(start.AddSeconds(61)));
    }

    [Fact]
    public void WithdrawnMicrophoneAccessIsNotRetried()
    {
        Assert.True(MicrophoneRecoveryPolicy.IsPermanentFailure(new UnauthorizedAccessException()));
        Assert.True(MicrophoneRecoveryPolicy.IsPermanentFailure(
            new System.Runtime.InteropServices.COMException("denied", unchecked((int)0x80070005))));
        Assert.False(MicrophoneRecoveryPolicy.IsPermanentFailure(new InvalidOperationException()));
    }

    [Fact]
    public void ASpeakerOutputChangeIsOnlyAChangeOnceThereIsANewEndpoint()
    {
        Assert.True(SystemAudioRecoveryPolicy.OutputChanged("speakers", "headset"));
        Assert.False(SystemAudioRecoveryPolicy.OutputChanged("speakers", "speakers"));
        Assert.False(SystemAudioRecoveryPolicy.OutputChanged("speakers", null));
        Assert.True(SystemAudioRecoveryPolicy.OutputChanged(null, "headset"));
    }

    [Fact]
    public void SpeakerRecoveryKeepsTryingThroughASlowBluetoothSwitch()
    {
        Assert.Equal(4, SystemAudioRecoveryPolicy.DelaySeconds(4));
        Assert.Equal(15, SystemAudioRecoveryPolicy.DelaySeconds(8));
        Assert.Null(SystemAudioRecoveryPolicy.DelaySeconds(9));
    }

    [Fact]
    public void HeadphonesAreBluetoothOrAHeadphoneFormFactor()
    {
        Assert.True(AudioRouteSummaryPolicy.IsHeadphones(null, isBluetooth: true));
        Assert.True(AudioRouteSummaryPolicy.IsHeadphones(AudioRouteSummaryPolicy.HeadphonesFormFactor, false));
        Assert.True(AudioRouteSummaryPolicy.IsHeadphones(AudioRouteSummaryPolicy.HeadsetFormFactor, false));
        Assert.False(AudioRouteSummaryPolicy.IsHeadphones(2 /* speakers */, false));
        Assert.False(AudioRouteSummaryPolicy.IsHeadphones(null, false));
    }

    [Fact]
    public void ABluetoothSwapIsNotedButAPickedMicrophoneIsNot()
    {
        Assert.True(AudioRouteSummaryPolicy.RecordsAnotherMicrophone(pickedId: null, recordingId: "array"));
        Assert.False(AudioRouteSummaryPolicy.RecordsAnotherMicrophone(pickedId: "usb", recordingId: "usb"));
        Assert.False(AudioRouteSummaryPolicy.RecordsAnotherMicrophone(pickedId: null, recordingId: null));
    }
}
