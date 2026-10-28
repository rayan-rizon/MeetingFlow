using System.Collections.Generic;
using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>Parity with macOS MicrophonePickAndLevelTests (shared-core rules).</summary>
public sealed class MicrophonePickAndLevelParityTests
{
    private static List<InputDeviceInfo> Devices() => new()
    {
        new InputDeviceInfo("array", "Microphone Array", false, true),
        new InputDeviceInfo("usb", "Yeti", false, false),
        new InputDeviceInfo("bt", "Headset", true, false),
    };

    [Fact]
    public void APickedMicrophone_IsRecordedWhileConnected()
    {
        Assert.Equal("usb", MeetingFlowCoreMethods.ChooseInputDevice(Devices(), "array", "usb", true));
        Assert.Null(MeetingFlowCoreMethods.ChooseInputDevice(Devices(), "array", "gone", true));
        Assert.Equal("array", MeetingFlowCoreMethods.ChooseInputDevice(Devices(), "bt", null, true));
    }

    [Fact]
    public void AFan_DoesNotLightTheBar_ButAVoiceDoes()
    {
        var meter = new SpeechLevelMeter();
        LevelReading reading = meter.Push(0.025f, 0.1f);
        for (var i = 0; i < 30; i++) reading = meter.Push(0.025f, 0.1f);
        Assert.Equal(0f, reading.level);
        Assert.False(reading.isSpeech);
        for (var i = 0; i < 5; i++) reading = meter.Push(0.25f, 0.1f);
        Assert.True(reading.level > 0.5f);
        Assert.True(reading.isSpeech);
    }
}
