using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;
namespace MeetingFlow.PolicyTests;

public class MeetingEchoFrontEndTests
{
    [Fact]
    public void NativeFragmentsReachWorkerBeforeIndependentlyPhasedCapture()
    {
        using var frontend = new MeetingEchoFrontEnd();
        frontend.SetEnabled(true);
        int count = 0;
        for (int fragment = 0; fragment < 50; fragment++)
        {
            int size = fragment % 3 == 0 ? 170 : 171;
            count += size;
            frontend.Render(new AudioChunk(Enumerable.Repeat(0.04f, size).ToArray(),
                0.04f, SpeakerLabel.Interviewer, 10000UL + (ulong)(count / 16)));
            Thread.Sleep(2);
        }
        var result = frontend.Capture(new AudioChunk(Enumerable.Repeat(0.025f, 4800).ToArray(),
            0.025f, SpeakerLabel.Candidate, 10448));
        Assert.True(result.EchoProcessed);
        Assert.Equal(4800, result.Samples.Length);
    }
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void DisabledProcessorKeepsAudioAndTimestamp(bool neural)
    {
        using var frontend = new MeetingEchoFrontEnd(neural);
        frontend.SetNeuralEnabled(neural);
        var chunk = new AudioChunk(new[] { 0.1f, -0.2f }, 0.16f, SpeakerLabel.Candidate, 12000);
        var result = frontend.Capture(chunk);
        Assert.Same(chunk.Samples, result.Samples);
        Assert.Equal(12000UL, result.CaptureEndMs);
        Assert.False(result.EchoProcessed);
    }
    [Fact]
    public void NeuralCoreLoadsThroughGeneratedBindings()
    {
        using var core = new uniffi.meeting_flow_core.AcousticEchoProcessor(true);
        core.SetNeuralEnabled(true);
        bool processed = false;
        for (ulong frame = 1; frame <= 100 && !processed; frame++)
        {
            core.PushRender(Enumerable.Repeat(0.02f, 160).ToList(), frame * 10);
            var result = core.ProcessCapture(Enumerable.Repeat(0.03f, 160).ToList(), frame * 10);
            Assert.Equal(160, result.samples.Count);
            Assert.All(result.samples, value => Assert.True(float.IsFinite(value)));
            processed = result.processed;
            if (!processed) Thread.Sleep(5);
        }
        Assert.True(processed, "the actual neural FFI backend must initialize, not only bypass");
    }

    [Fact]
    public void UnstampedAndMissingReferenceAudioIsNotDiscarded()
    {
        using var frontend = new MeetingEchoFrontEnd();
        frontend.SetEnabled(true);
        var chunk = new AudioChunk(Enumerable.Repeat(0.04f, 4800).ToArray(), 0.04f, SpeakerLabel.Candidate);
        Assert.Same(chunk.Samples, frontend.Capture(chunk).Samples);
        var stamped = chunk with { CaptureEndMs = 1000 };
        Assert.Same(stamped.Samples, frontend.Capture(stamped).Samples);
    }
}
