using System;
using System.IO;
using System.Text.RegularExpressions;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class FluxLaneRecycleParityTests
{
    private sealed class Clock
    {
        public DateTime Now { get; private set; } = new(2026, 11, 12, 10, 0, 0, DateTimeKind.Utc);
        public void Advance(double seconds) => Now = Now.AddSeconds(seconds);
    }

    private static (FluxLaneTracker Tracker, Clock Clock) Create()
    {
        var clock = new Clock();
        return (new FluxLaneTracker(() => clock.Now), clock);
    }

    private static readonly string WinUIRoot = Path.GetFullPath(
        Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "MeetingFlow.WinUI"));

    private static string ReadWinUISource(string relativePath)
    {
        var path = Path.Combine(WinUIRoot, relativePath);
        Assert.True(File.Exists(path), $"Source file not found: {path}");
        return File.ReadAllText(path);
    }

    // ── AppConfig Constants Parity ──────────────────────────────────────────

    [Fact]
    public void Config_MatchesMacOsRecycleConstants()
    {
        // macOS AppConfig.swift:
        // fluxLaneRecycleSeconds = 90
        // fluxLaneRecycleDeadlineSeconds = 104
        Assert.Equal(90.0, AppConfig.FluxLaneRecycleSeconds);
        Assert.Equal(104.0, AppConfig.FluxLaneRecycleDeadlineSeconds);
    }

    // ── Lane Age Tracking & Gap in Speech ───────────────────────────────────

    [Fact]
    public void RecycleAge_Before90Seconds_ReturnsNull()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        clock.Advance(89);
        Assert.Null(tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: false));
        Assert.Null(tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: true));
    }

    [Fact]
    public void RecycleAge_At90Seconds_GapInSpeech_ReturnsDue()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        clock.Advance(90);
        var due = tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: false);
        Assert.NotNull(due);
        Assert.Equal(90.0, due.Value.AgeSeconds, precision: 1);
        Assert.False(due.Value.MidSpeech);
    }

    [Fact]
    public void RecycleAge_At90Seconds_TurnIsOpen_DefersUntil104Seconds()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        // Turn is active at 90s — must NOT recycle
        clock.Advance(90);
        Assert.Null(tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: true));

        // Still active at 103s — deferred
        clock.Advance(13);
        Assert.Null(tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: true));

        // Reaches 104s deadline — must recycle even if speech is still active
        clock.Advance(1);
        var deadlineDue = tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: true);
        Assert.NotNull(deadlineDue);
        Assert.Equal(104.0, deadlineDue.Value.AgeSeconds, precision: 1);
        Assert.True(deadlineDue.Value.MidSpeech);
    }

    [Fact]
    public void RecycleAge_RecentSpeechWithin1Second_DefersRecycle()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        clock.Advance(89.5);
        tracker.NoteSpeech(SpeakerLabel.Interviewer);

        clock.Advance(0.5); // now at 90s, but speech was 0.5s ago
        Assert.Null(tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: false));

        clock.Advance(0.6); // now at 90.6s, speech was 1.1s ago (> 1.0s gap)
        var due = tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: false);
        Assert.NotNull(due);
        Assert.False(due.Value.MidSpeech);
    }

    // ── Suspended / Idle Lanes ──────────────────────────────────────────────

    [Fact]
    public void SuspendedIdleLane_IsNeverRecycled_AndNotWoken()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        clock.Advance(20);
        Assert.True(tracker.TrySuspend(SpeakerLabel.Interviewer, TimeSpan.FromSeconds(15)));

        // Advance well beyond 90s and 104s
        clock.Advance(100);
        Assert.Null(tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: false));
        Assert.Null(tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: true));
        Assert.True(tracker.IsSuspended(SpeakerLabel.Interviewer));
    }

    [Fact]
    public void Recycling_IsNotCountedAsSaving()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        clock.Advance(90);
        Assert.True(tracker.TrySuspendToRecycle(SpeakerLabel.Interviewer));
        Assert.Null(tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: false));

        // Speech during teardown does not preempt or double-resume
        Assert.False(tracker.NoteSpeech(SpeakerLabel.Interviewer));

        clock.Advance(1);
        Assert.True(tracker.BeginResume(SpeakerLabel.Interviewer));
        // Suspended seconds must be 0 because recycling is not idle saving
        Assert.Equal(0.0, tracker.SuspendedSeconds);
    }

    [Fact]
    public void ResumedLane_RestartsRecycleAgeClock()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        clock.Advance(90);
        Assert.True(tracker.TrySuspendToRecycle(SpeakerLabel.Interviewer));
        Assert.True(tracker.BeginResume(SpeakerLabel.Interviewer));

        clock.Advance(2);
        tracker.EndResume(SpeakerLabel.Interviewer, resumed: true);

        // 30s after resume (total elapsed 122s): age is 30s, not due
        clock.Advance(30);
        Assert.Null(tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: false));

        // 90s after resume: due again
        clock.Advance(60);
        var due = tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: false);
        Assert.NotNull(due);
        Assert.Equal(90.0, due.Value.AgeSeconds, precision: 1);
    }

    [Fact]
    public void IndependentLanes_OnlyAgedLaneRecycles()
    {
        var (tracker, clock) = Create();
        tracker.Begin([SpeakerLabel.Candidate, SpeakerLabel.Interviewer]);
        tracker.MarkConnected(SpeakerLabel.Candidate);

        clock.Advance(60);
        // Interviewer connects 60s later (or just resumed from idle)
        tracker.MarkConnected(SpeakerLabel.Interviewer);

        clock.Advance(35); // Candidate age = 95s, Interviewer age = 35s
        var candDue = tracker.RecycleAge(SpeakerLabel.Candidate, turnOpen: false);
        var intDue = tracker.RecycleAge(SpeakerLabel.Interviewer, turnOpen: false);

        Assert.NotNull(candDue);
        Assert.Equal(95.0, candDue.Value.AgeSeconds, precision: 1);
        Assert.Null(intDue);
    }

    // ── Pipeline Parity: No Abrupt Whole-Pipeline Cut ───────────────────────

    [Fact]
    public void WindowsSpeechPipeline_ChecksTurnIsOpen_BeforeRecycle()
    {
        var source = ReadWinUISource("Services/Audio/WindowsSpeechPipeline.Flux.cs");
        // WindowsSpeechPipeline must check TurnFor(lane).IsTurnOpen or similar before recycling
        Assert.Contains("IsTurnOpen", source);
        // Must reference RecycleAge or RecycleFluxLane
        Assert.Matches(new Regex(@"RecycleAge|RecycleFluxLane"), source);
    }

    [Fact]
    public void WindowsSpeechPipeline_DoesNotHaveAbruptLeaseRenewalTimer()
    {
        var source = ReadWinUISource("Services/Audio/WindowsSpeechPipeline.Flux.cs");
        // Must NOT disconnect both lanes blindly on a fixed 90-second delay
        Assert.DoesNotMatch(new Regex(@"Task\.Delay\s*\(\s*TimeSpan\.FromSeconds\s*\(\s*90\s*\)"), source);
    }
}
