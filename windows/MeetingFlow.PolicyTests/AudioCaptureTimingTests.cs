using MeetingFlow.WinUI.Services;
using Xunit;
namespace MeetingFlow.PolicyTests;

public class AudioCaptureTimingTests
{
    [Fact]
    public void QueuedAudioKeepsItsCaptureTime()
    {
        Assert.Equal(9650UL, AudioCaptureTiming.EndMilliseconds(10000, 800, 4800));
        Assert.Equal(0UL, AudioCaptureTiming.EndMilliseconds(100, 16000, 0));
    }
}
