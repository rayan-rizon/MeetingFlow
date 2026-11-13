using System;
using System.Linq;
using System.Threading;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using EchoCancellationOverride = uniffi.meeting_flow_core.EchoCancellationOverride;
using EchoCancellationDecision = uniffi.meeting_flow_core.EchoCancellationDecision;
using AudioOutputKind = uniffi.meeting_flow_core.AudioOutputKind;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Mirrors macOS AcousticEchoFrontEndTests and HeadphoneEchoLevelTests: neural
/// echo cancellation is automatic for cloud mic lanes that hear playback.
public sealed class EchoCancellationPolicyTests
{
    private static readonly DateTime T0 = new(2026, 11, 13, 12, 0, 0, DateTimeKind.Utc);
    private static DateTime At(double seconds) => T0.AddSeconds(seconds);
    private static float Level(double t) => (float)(0.06 + 0.06 * Math.Abs(Math.Sin(t * 2.3)));

    private static void SpeakerTalks(AttributionArbiter arbiter, double from, double to, Func<double, float> mic)
    {
        for (double t = from; t < to; t += 0.3)
        {
            arbiter.HearSpeakerSound(At(t), Level(t));
            arbiter.HearMicChunk(mic(t), isSpeech: false, At(t + 0.05));
        }
    }

    private static MeetingEchoFrontEnd CloudMeeting(EchoCancellationOverride preference = EchoCancellationOverride.Automatic)
    {
        var frontend = new MeetingEchoFrontEnd();
        frontend.BeginMeeting();
        frontend.Configure(preference, capturesSystemAudio: true, micStreamsToCloud: true);
        return frontend;
    }

    private static AudioChunk Chunk(float level, ulong endMs, SpeakerLabel speaker) =>
        new(Enumerable.Repeat(level, 4800).ToArray(), level, speaker, endMs);

    private static AudioChunk? FirstProcessedCapture(MeetingEchoFrontEnd frontend, ulong startMs = 100_000)
    {
        for (ulong index = 1; index <= 100; index++)
        {
            ulong end = startMs + index * 300;
            frontend.Render(Chunk(0.04f, end, SpeakerLabel.Interviewer));
            var result = frontend.Capture(Chunk(0.025f, end, SpeakerLabel.Candidate));
            if (result.EchoProcessed) return result;
            Thread.Sleep(10);
        }
        return null;
    }

    [Fact]
    public void AHeadphonesVerdictIsRevisedWhenALaterWindowFollowsTheSpeaker()
    {
        var arbiter = new AttributionArbiter();
        SpeakerTalks(arbiter, 0, 3.3, _ => 0.003f);
        Assert.False(arbiter.RoomEchoes);
        SpeakerTalks(arbiter, 3.3, 7, t => Level(t) / 20);
        Assert.True(arbiter.RoomEchoes);
    }

    [Fact]
    public void EchoCancellationHearsHeadphonesOnlyAfterSeveralFlatWindows()
    {
        var arbiter = new AttributionArbiter();
        Assert.Null(arbiter.EchoVerdictForCancellation);
        SpeakerTalks(arbiter, 0, 3.3, _ => 0.003f);
        Assert.Null(arbiter.EchoVerdictForCancellation);
        SpeakerTalks(arbiter, 3.3, 9.6, _ => 0.003f);
        Assert.False(arbiter.EchoVerdictForCancellation);
        SpeakerTalks(arbiter, 9.6, 13, t => Level(t) / 20);
        Assert.True(arbiter.EchoVerdictForCancellation);
    }

    [Fact]
    public void AutomaticModeCancelsEchoOnACloudMicLaneThatHearsPlayback()
    {
        using var frontend = CloudMeeting();
        Assert.Equal(EchoCancellationDecision.Cancel, frontend.Decision);
        Assert.NotNull(FirstProcessedCapture(frontend));
        var report = frontend.Report;
        Assert.True(report.Processed >= 1, frontend.Diagnostics);
        Assert.Equal(report.Processed, report.ProcessingCount);
        Assert.Contains("mode=automatic", frontend.Diagnostics);
    }

    [Fact]
    public void OnlyAnOSReportedHeadsetBypassesTheCancellerUntilTheRouteChanges()
    {
        using var frontend = CloudMeeting();
        frontend.SetOutputRoute(new AudioOutputReading(AudioOutputKind.Headphones, "formFactor=3"));
        Assert.Equal(EchoCancellationDecision.Headphones, frontend.Decision);
        Assert.Contains("output=headphones(formFactor=3)", frontend.Diagnostics);
        frontend.Render(Chunk(0.04f, 500, SpeakerLabel.Interviewer));
        var voice = Chunk(0.025f, 500, SpeakerLabel.Candidate);
        Assert.Same(voice.Samples, frontend.Capture(voice).Samples);
        Assert.Equal(1, frontend.Report.Headphones);
        frontend.SetOutputRoute(new AudioOutputReading(AudioOutputKind.Speakers, "formFactor=1"));
        Assert.NotNull(FirstProcessedCapture(frontend, 600));
    }

    /// Laptop speakers read as "headphones" by the level judge let the
    /// speaker's words into the user's transcript (2026-11-13, macOS).
    [Fact]
    public void TheRoomEchoJudgeNeverSwitchesTheCancellerOff()
    {
        using var frontend = CloudMeeting();
        frontend.SetOutputRoute(new AudioOutputReading(AudioOutputKind.Speakers, "formFactor=1"));
        frontend.SetRoomEchoes(false);
        Assert.Equal(EchoCancellationDecision.Cancel, frontend.Decision);
        frontend.SetOutputRoute(new AudioOutputReading(AudioOutputKind.Unknown, "formFactor=none"));
        Assert.Equal(EchoCancellationDecision.Cancel, frontend.Decision);
    }

    [Theory]
    [InlineData(3u, (int)AudioOutputKind.Headphones)]
    [InlineData(5u, (int)AudioOutputKind.Headphones)]
    [InlineData(1u, (int)AudioOutputKind.Speakers)]
    [InlineData(0u, (int)AudioOutputKind.Unknown)]
    [InlineData(2u, (int)AudioOutputKind.Unknown)]
    [InlineData(6u, (int)AudioOutputKind.Unknown)]
    [InlineData(8u, (int)AudioOutputKind.Unknown)]
    [InlineData(9u, (int)AudioOutputKind.Unknown)]
    [InlineData(10u, (int)AudioOutputKind.Unknown)]
    [InlineData(null, (int)AudioOutputKind.Unknown)]
    public void OutputEndpointsAreHeadphonesOnlyWhenWindowsSaysSo(uint? formFactor, int expected) =>
        Assert.Equal((AudioOutputKind)expected, AudioOutputRoute.Classify(formFactor));

    [Fact]
    public void TheOnDeviceMicPathAndAMeetingWithoutPlaybackAreLeftAlone()
    {
        using var frontend = new MeetingEchoFrontEnd();
        frontend.BeginMeeting();
        frontend.Configure(EchoCancellationOverride.Automatic, capturesSystemAudio: true, micStreamsToCloud: false);
        Assert.Equal(EchoCancellationDecision.OnDeviceMic, frontend.Decision);
        var voice = Chunk(0.025f, 10, SpeakerLabel.Candidate);
        Assert.Same(voice.Samples, frontend.Capture(voice).Samples);
        Assert.Equal(1, frontend.Report.Disabled);
        frontend.Configure(EchoCancellationOverride.Automatic, capturesSystemAudio: false, micStreamsToCloud: true);
        Assert.Equal(EchoCancellationDecision.NoSystemAudio, frontend.Decision);
    }

    [Fact]
    public void AStoredOverrideForcesTheCancellerAndItsAbsenceIsAutomatic()
    {
        Assert.Equal(EchoCancellationOverride.Automatic, MeetingEchoFrontEnd.PreferenceFrom(null));
        Assert.Equal(EchoCancellationOverride.ForcedOn, MeetingEchoFrontEnd.PreferenceFrom(true));
        Assert.Equal(EchoCancellationOverride.ForcedOff, MeetingEchoFrontEnd.PreferenceFrom(false));
        using var off = CloudMeeting(EchoCancellationOverride.ForcedOff);
        Assert.Equal(EchoCancellationDecision.ForcedOff, off.Decision);
        using var on = new MeetingEchoFrontEnd();
        on.BeginMeeting();
        on.Configure(EchoCancellationOverride.ForcedOn, capturesSystemAudio: true, micStreamsToCloud: false);
        Assert.Equal(EchoCancellationDecision.Cancel, on.Decision);
        Assert.NotNull(FirstProcessedCapture(on));
    }
}
