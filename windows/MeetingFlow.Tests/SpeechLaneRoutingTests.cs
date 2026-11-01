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
    [InlineData("cloud_quality", "whisper", true, "soniox")]
    public void RoutingMatchesMacAndKeepsPrivateMicrophoneLocal(string mode, string selected, bool interviewer, string expected)
    {
        Assert.Equal(expected, SpeechLaneRouting.Engine(mode, selected, interviewer));
        Assert.Equal(expected is "soniox" or "deepgram_flux" or "nova_3", SpeechLaneRouting.IsStreaming(mode, selected, interviewer));
    }

    [Theory]
    [InlineData("en", "deepgram_flux")]
    [InlineData("pt-BR", "deepgram_flux")]
    [InlineData("auto", "deepgram_flux")]
    [InlineData("bn", "soniox")]
    [InlineData("zh", "soniox")]
    [InlineData("fi", "soniox")]
    public void FluxLane_MovesToSoniox_ForLanguagesFluxRejects(string language, string expected)
    {
        Assert.Equal(expected, SpeechLaneRouting.LiveEngine("cloud_quality", "deepgram_flux", true, language));
    }

    [Theory]
    [InlineData("en", "assemblyai")]
    [InlineData("hi", "assemblyai")]
    [InlineData("auto", "assemblyai")]
    [InlineData("bn", "soniox")]
    [InlineData("pl", "soniox")]
    public void AssemblyAILane_MovesToSoniox_ForLanguagesItDoesNotDocument(string language, string expected)
    {
        Assert.Equal("assemblyai", SpeechLaneRouting.Engine("cloud_quality", "assemblyai", true));
        Assert.True(SpeechLaneRouting.IsStreaming("cloud_quality", "assemblyai", true));
        Assert.Equal(expected, SpeechLaneRouting.LiveEngine("cloud_quality", "assemblyai", true, language));
    }

    [Theory]
    [InlineData("en", "assemblyai_english")]
    [InlineData("en-US", "assemblyai_english")]
    [InlineData("hi", "soniox")]
    [InlineData("auto", "soniox")]
    public void AssemblyAIEnglishLane_MovesToSoniox_ForEveryOtherLanguage(string language, string expected)
    {
        Assert.Equal("assemblyai_english", SpeechLaneRouting.Engine("cloud_quality", "assemblyai_english", true));
        Assert.True(SpeechLaneRouting.IsStreaming("cloud_quality", "assemblyai_english", true));
        Assert.Equal(expected, SpeechLaneRouting.LiveEngine("cloud_quality", "assemblyai_english", true, language));
    }

    [Fact]
    public void LiveEngine_LeavesOtherEnginesAndSettingsJudgementAlone()
    {
        Assert.Equal("nova_3", SpeechLaneRouting.LiveEngine("cloud_quality", "nova_3", true, "bn"));
        Assert.Equal("soniox", SpeechLaneRouting.LiveEngine("cloud_quality", "soniox", true, "bn"));
        Assert.Equal("deepgram_flux", SpeechLaneRouting.Engine("cloud_quality", "deepgram_flux", true));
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

