using uniffi.meeting_flow_core;
using Xunit;
namespace MeetingFlow.PolicyTests;
public class StreamingResamplerTests
{
    [Theory]
    [InlineData(44100)]
    [InlineData(48000)]
    [InlineData(96000)]
    public void CallbackPartitionPreservesSamplesAndClock(uint rate)
    {
        var input = Enumerable.Range(0, (int)rate).Select(i => (float)Math.Sin(i * 0.14)).ToList();
        using var whole = new StreamingResampler();
        using var stream = new StreamingResampler();
        var expected = whole.Process(input, rate);
        var actual = input.Chunk(512).SelectMany(c => stream.Process(c.ToList(), rate)).ToList();
        Assert.Equal(expected, actual);
        Assert.InRange(Math.Abs(actual.Count - 16000), 0, 1);
    }
}
