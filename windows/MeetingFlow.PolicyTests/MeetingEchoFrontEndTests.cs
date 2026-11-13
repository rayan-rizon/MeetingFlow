using EchoCancellationOverride = uniffi.meeting_flow_core.EchoCancellationOverride;
using EchoCancellationDecision = uniffi.meeting_flow_core.EchoCancellationDecision;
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
        frontend.BeginMeeting();
        frontend.Configure(EchoCancellationOverride.Automatic, capturesSystemAudio: true, micStreamsToCloud: true);
        // One continuous stream: native-sized render fragments, STT-sized
        // captures a little behind, until the neural model has loaded.
        int rendered = 0, captured = 0, fragment = 0;
        bool processed = false;
        while (!processed && captured < 100 * 4800)
        {
            while (rendered < captured + 4800 + 1600)
            {
                int size = fragment++ % 3 == 0 ? 170 : 171;
                rendered += size;
                frontend.Render(new AudioChunk(Enumerable.Repeat(0.04f, size).ToArray(),
                    0.04f, SpeakerLabel.Interviewer, 10000UL + (ulong)(rendered / 16)));
            }
            captured += 4800;
            var result = frontend.Capture(new AudioChunk(Enumerable.Repeat(0.025f, 4800).ToArray(),
                0.025f, SpeakerLabel.Candidate, 10000UL + (ulong)(captured / 16)));
            Assert.Equal(4800, result.Samples.Length);
            processed = result.EchoProcessed;
            Thread.Sleep(5);
        }
        Assert.True(processed, frontend.Diagnostics);
    }
    [Fact]
    public void DisabledProcessorKeepsAudioAndTimestamp()
    {
        using var frontend = new MeetingEchoFrontEnd();
        frontend.BeginMeeting();
        frontend.Configure(EchoCancellationOverride.ForcedOff, capturesSystemAudio: true, micStreamsToCloud: true);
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
        frontend.BeginMeeting();
        frontend.Configure(EchoCancellationOverride.Automatic, capturesSystemAudio: true, micStreamsToCloud: true);
        var chunk = new AudioChunk(Enumerable.Repeat(0.04f, 4800).ToArray(), 0.04f, SpeakerLabel.Candidate);
        Assert.Same(chunk.Samples, frontend.Capture(chunk).Samples);
        var stamped = chunk with { CaptureEndMs = 1000 };
        Assert.Same(stamped.Samples, frontend.Capture(stamped).Samples);
    }
}
