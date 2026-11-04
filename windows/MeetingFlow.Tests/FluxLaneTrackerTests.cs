using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class FluxLaneTrackerTests
{
    private static readonly TimeSpan Idle = TimeSpan.FromSeconds(15);

    [Fact]
    public void SmartSaver_LocalMicrophoneKeepsSpeakerContextWithoutOpeningAMicLane()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        clock.Advance(24);
        tracker.NoteLocalMicrophoneSpeech();
        clock.Advance(7);
        Assert.Empty(tracker.IdleCandidates(Idle, preserveSpeakerContext: true));
        Assert.False(tracker.IsLive(SpeakerLabel.Candidate));
        Assert.Contains(SpeakerLabel.Interviewer, tracker.IdleCandidates(Idle));
        clock.Advance(9);
        Assert.True(tracker.TrySuspend(SpeakerLabel.Interviewer, Idle, preserveSpeakerContext: true));
    }

    private sealed class Clock
    {
        public DateTime Now { get; private set; } = new(2026, 10, 14, 12, 0, 0, DateTimeKind.Utc);
        public void Advance(double seconds) => Now = Now.AddSeconds(seconds);
    }

    private static (FluxLaneTracker Tracker, Clock Clock) Create()
    {
        var clock = new Clock();
        return (new FluxLaneTracker(() => clock.Now), clock);
    }

    [Fact]
    public void SmartSaver_OnlySpeakerLaneIsLive_MicrophoneStaysOnBatch()
    {
        var (tracker, _) = Create();
        tracker.Begin(SpeechLaneRouting.StreamingLanes("smart_saver", "whisper", systemAudioEnabled: true));

        Assert.False(tracker.IsLive(SpeakerLabel.Interviewer)); // still connecting
        Assert.True(tracker.MarkConnected(SpeakerLabel.Interviewer));

        Assert.True(tracker.IsLive(SpeakerLabel.Interviewer));
        Assert.False(tracker.IsLive(SpeakerLabel.Candidate));
        Assert.False(tracker.MarkConnected(SpeakerLabel.Candidate)); // never required
        Assert.False(tracker.IsLive(SpeakerLabel.Candidate));
    }

    [Fact]
    public void MarkConnected_ReportsTheHandoffOnlyOnce()
    {
        var (tracker, _) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);

        Assert.True(tracker.MarkConnected(SpeakerLabel.Interviewer));
        Assert.False(tracker.MarkConnected(SpeakerLabel.Interviewer));
    }

    [Fact]
    public void OneLaneGoingLive_DoesNotWaitForTheOther()
    {
        var (tracker, _) = Create();
        tracker.Begin([SpeakerLabel.Candidate, SpeakerLabel.Interviewer]);

        tracker.MarkConnected(SpeakerLabel.Interviewer);

        Assert.True(tracker.IsLive(SpeakerLabel.Interviewer));
        Assert.False(tracker.IsLive(SpeakerLabel.Candidate));
    }

    [Fact]
    public void DroppedLane_FallsBackToBatchWithoutTouchingTheOtherLane()
    {
        var (tracker, _) = Create();
        tracker.Begin([SpeakerLabel.Candidate, SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Candidate);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        Assert.True(tracker.Drop(SpeakerLabel.Interviewer));

        Assert.False(tracker.IsLive(SpeakerLabel.Interviewer));
        Assert.True(tracker.HasFallenBack(SpeakerLabel.Interviewer));
        Assert.True(tracker.IsLive(SpeakerLabel.Candidate));
        Assert.False(tracker.HasFallenBack(SpeakerLabel.Candidate));
    }

    [Fact]
    public void Drop_IsIdempotent_SoRepeatedDisconnectEventsFallBackOnce()
    {
        var (tracker, _) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        Assert.True(tracker.Drop(SpeakerLabel.Interviewer));
        Assert.False(tracker.Drop(SpeakerLabel.Interviewer));
        Assert.False(tracker.Drop(SpeakerLabel.Candidate)); // never streamed
    }

    [Fact]
    public void LateConnectedEvent_AfterFallback_DoesNotRevive_TheLane()
    {
        var (tracker, _) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.Drop(SpeakerLabel.Interviewer);

        Assert.False(tracker.MarkConnected(SpeakerLabel.Interviewer));
        Assert.False(tracker.IsLive(SpeakerLabel.Interviewer));
    }

    [Fact]
    public void FallenBackLane_StaysOnBatchAcrossLeaseRenewal_UntilNextMeeting()
    {
        var (tracker, _) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        tracker.Drop(SpeakerLabel.Interviewer);

        // Renewal re-runs Begin with the lanes the mode wants; the fallen-back lane is skipped.
        tracker.Begin([SpeakerLabel.Interviewer]);
        Assert.False(tracker.MarkConnected(SpeakerLabel.Interviewer));
        Assert.False(tracker.IsLive(SpeakerLabel.Interviewer));

        tracker.ResetSession();
        tracker.Begin([SpeakerLabel.Interviewer]);
        Assert.True(tracker.MarkConnected(SpeakerLabel.Interviewer));
    }

    [Fact]
    public void IdleSuspension_IsDecidedPerLane()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Candidate, SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Candidate);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        clock.Advance(10);
        tracker.NoteSpeech(SpeakerLabel.Candidate); // candidate speaks, speaker stays quiet
        clock.Advance(6);                            // speaker idle 16s, candidate idle 6s

        Assert.Equal(new[] { SpeakerLabel.Interviewer }, tracker.IdleCandidates(Idle));
        Assert.True(tracker.TrySuspend(SpeakerLabel.Interviewer, Idle));
        Assert.False(tracker.TrySuspend(SpeakerLabel.Candidate, Idle));
        Assert.True(tracker.IsSuspended(SpeakerLabel.Interviewer));
        Assert.False(tracker.IsSuspended(SpeakerLabel.Candidate));
    }

    [Fact]
    public void SuspendedLane_StillOwnsItsAudio_SoItNeverLeaksToBatch()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        clock.Advance(20);

        tracker.TrySuspend(SpeakerLabel.Interviewer, Idle);

        Assert.True(tracker.IsLive(SpeakerLabel.Interviewer));
        Assert.False(tracker.HasFallenBack(SpeakerLabel.Interviewer));
        Assert.Empty(tracker.IdleCandidates(Idle)); // already suspended
    }

    [Fact]
    public void Soniox_PreservesSpeakerContextDuringCandidateAnswer_ThenSuspendsAfterSilence()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Candidate, SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Candidate);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        clock.Advance(6);
        tracker.NoteSpeech(SpeakerLabel.Interviewer);
        clock.Advance(18);
        tracker.NoteSpeech(SpeakerLabel.Candidate);
        clock.Advance(7);
        Assert.Empty(tracker.IdleCandidates(Idle, preserveSpeakerContext: true));
        Assert.False(tracker.TrySuspend(SpeakerLabel.Interviewer, Idle, preserveSpeakerContext: true));
        clock.Advance(9);
        Assert.True(tracker.TrySuspend(SpeakerLabel.Interviewer, Idle, preserveSpeakerContext: true));
        Assert.True(tracker.TrySuspend(SpeakerLabel.Candidate, Idle, preserveSpeakerContext: true));
    }

    [Fact]
    public void TrySuspend_RechecksIdleness_WhenSpeechArrivedAfterTheAuditRead()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        clock.Advance(20);
        Assert.Single(tracker.IdleCandidates(Idle));

        tracker.NoteSpeech(SpeakerLabel.Interviewer);

        Assert.False(tracker.TrySuspend(SpeakerLabel.Interviewer, Idle));
        Assert.False(tracker.IsSuspended(SpeakerLabel.Interviewer));
    }

    [Fact]
    public void Speech_OnASuspendedLane_StartsExactlyOneResume_AndAccountsTheSavedTime()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        clock.Advance(20);
        tracker.TrySuspend(SpeakerLabel.Interviewer, Idle);
        clock.Advance(30);

        Assert.True(tracker.NoteSpeech(SpeakerLabel.Interviewer));
        Assert.False(tracker.NoteSpeech(SpeakerLabel.Interviewer)); // resume already in flight
        Assert.Equal(30.0, tracker.SuspendedSeconds, precision: 3);

        tracker.EndResume(SpeakerLabel.Interviewer);
        Assert.False(tracker.IsSuspended(SpeakerLabel.Interviewer));
        Assert.True(tracker.IsLive(SpeakerLabel.Interviewer));
    }

    [Fact]
    public void ResumeFailure_MovesOnlyThatLaneToBatch()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Candidate, SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Candidate);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        clock.Advance(20);
        tracker.TrySuspend(SpeakerLabel.Interviewer, Idle);
        Assert.True(tracker.NoteSpeech(SpeakerLabel.Interviewer));

        tracker.EndResume(SpeakerLabel.Interviewer);
        Assert.True(tracker.Drop(SpeakerLabel.Interviewer));

        Assert.False(tracker.IsLive(SpeakerLabel.Interviewer));
        Assert.True(tracker.HasFallenBack(SpeakerLabel.Interviewer));
        Assert.True(tracker.IsLive(SpeakerLabel.Candidate));
    }

    [Fact]
    public void LaneThatJustResumed_IsNotIdle_EvenIfItsSpeechWasLongAgo()
    {
        // Spoke, and the relay took 18s to admit the resumed socket.
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        clock.Advance(20);
        tracker.TrySuspend(SpeakerLabel.Interviewer, Idle);
        Assert.True(tracker.NoteSpeech(SpeakerLabel.Interviewer));
        clock.Advance(18);
        tracker.EndResume(SpeakerLabel.Interviewer, resumed: true);

        clock.Advance(2);
        Assert.Empty(tracker.IdleCandidates(Idle));
        clock.Advance(Idle.TotalSeconds);
        Assert.Single(tracker.IdleCandidates(Idle));
    }

    [Fact]
    public void Begin_RestartsEveryIdleClockAndClearsSuspension()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);
        clock.Advance(20);
        tracker.TrySuspend(SpeakerLabel.Interviewer, Idle);

        tracker.Begin([SpeakerLabel.Interviewer]); // 90s lease renewal
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        Assert.False(tracker.IsSuspended(SpeakerLabel.Interviewer));
        Assert.Empty(tracker.IdleCandidates(Idle));
    }

    [Fact]
    public void Shutdown_StopsRoutingToTheLiveEngine_AndIgnoresLateEvents()
    {
        var (tracker, _) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        tracker.BeginShutdown();

        Assert.False(tracker.IsLive(SpeakerLabel.Interviewer));
        Assert.False(tracker.AnyLive);
        Assert.False(tracker.Drop(SpeakerLabel.Interviewer)); // a teardown is not a fallback
        Assert.False(tracker.HasFallenBack(SpeakerLabel.Interviewer));
        Assert.False(tracker.MarkConnected(SpeakerLabel.Interviewer));
        Assert.Empty(tracker.IdleCandidates(Idle));
    }
}
