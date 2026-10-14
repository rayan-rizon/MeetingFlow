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
        Assert.Equal(expected is "soniox" or "deepgram_flux", SpeechLaneRouting.IsStreaming(mode, selected, interviewer));
    }
}
