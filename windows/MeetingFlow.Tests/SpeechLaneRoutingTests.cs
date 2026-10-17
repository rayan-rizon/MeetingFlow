using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;
namespace MeetingFlow.Tests;
public sealed class SpeechLaneRoutingTests
{
    [Theory]
    [InlineData("smart_saver", "nova_3", false, "whisper")]
    [InlineData("smart_saver", "whisper", true, "soniox")]
    [InlineData("cloud_quality", "soniox", false, "soniox")]
    [InlineData("cloud_quality", "deepgram_flux", true, "deepgram_flux")]
    [InlineData("local_privacy", "soniox", false, "whisper")]
    [InlineData("local_privacy", "soniox", true, "whisper")]
    [InlineData("cloud_quality", "whisper", true, "nova_3")]
    public void RoutingMatchesMacAndKeepsPrivateMicrophoneLocal(string mode, string selected, bool interviewer, string expected)
    {
        Assert.Equal(expected, SpeechLaneRouting.Engine(mode, selected, interviewer));
        Assert.Equal(expected is "soniox" or "deepgram_flux" or "nova_3", SpeechLaneRouting.IsStreaming(mode, selected, interviewer));
    }

    [Fact]
    public void SmartSaver_StreamsOnlyTheSpeakerLane_AndNeedsSystemAudioForIt()
    {
        Assert.Equal(
            new[] { SpeakerLabel.Interviewer },
            SpeechLaneRouting.StreamingLanes("smart_saver", "whisper", systemAudioEnabled: true));
        Assert.Empty(SpeechLaneRouting.StreamingLanes("smart_saver", "whisper", systemAudioEnabled: false));
    }

    [Theory]
    [InlineData("smart_saver", "nova_3")]
    [InlineData("smart_saver", "soniox")]
    [InlineData("local_privacy", "soniox")]
    public void NonStreamingModes_NeverOpenTheMicrophoneSocket(string mode, string selected)
    {
        Assert.DoesNotContain(
            SpeakerLabel.Candidate,
            SpeechLaneRouting.StreamingLanes(mode, selected, systemAudioEnabled: true));
    }

    [Theory]
    [InlineData("soniox", true, 2)]
    [InlineData("deepgram_flux", false, 1)]
    [InlineData("nova_3", true, 2)]
    public void CloudQuality_StreamsBothLanes_WhenAStreamingEngineIsChosen(
        string selected, bool systemAudio, int expectedLanes)
    {
        Assert.Equal(
            expectedLanes,
            SpeechLaneRouting.StreamingLanes("cloud_quality", selected, systemAudio).Count);
    }
}

