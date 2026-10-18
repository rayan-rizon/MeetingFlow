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
}
