using System.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Idle Flux lanes must close their socket so the Deepgram meter stops, exactly
/// as macOS does. Deepgram bills connected stream-minutes, not spoken minutes,
/// and live STT is roughly 88% of what an assisted meeting minute costs — a
/// Windows client that holds both lanes open for the whole call bills close to
/// twice what macOS does for the same meeting.
///
/// These cover the parts that are pure logic. Socket suspend/resume itself needs
/// a relay and is exercised on the Windows host, not here.
/// </summary>
public sealed class FluxIdleSuspensionParityTests
{
    [Fact]
    public void Config_MatchesMacOsIdleSuspensionLiterals()
    {
        // Source of truth: AppConfig.swift — fluxIdleSuspendSeconds,
        // fluxResumePreRollSeconds, fluxResumeMaxAttempts,
        // fluxResumeRetryDelaySeconds.
        Assert.Equal(15.0, AppConfig.FluxIdleSuspendSeconds);
        Assert.Equal(1.5, AppConfig.FluxResumePreRollSeconds);
        Assert.Equal(5, AppConfig.FluxResumeMaxAttempts);
        Assert.Equal(1.0, AppConfig.FluxResumeRetryDelaySeconds);
        Assert.Equal(90.0, AppConfig.FluxLaneRecycleSeconds);
        Assert.Equal(104.0, AppConfig.FluxLaneRecycleDeadlineSeconds);
    }

    [Fact]
    public void IdleThreshold_CannotInterruptAFluxTurn()
    {
        // Flux finalizes a turn after 1.8s of silence. The suspend threshold has
        // to stay far above that, or suspension would cut live speech.
        Assert.True(AppConfig.FluxIdleSuspendSeconds > 1.8 * 5);
    }

    [Fact]
    public void PreRoll_KeepsNewestAudioAndDrainsInCaptureOrder()
    {
        var buffer = new RecentSampleBuffer(capacity: 4);
        buffer.Append(new float[] { 1, 2, 3 });
        buffer.Append(new float[] { 4, 5 });

        // Oldest samples are dropped, not the newest: the resume replays the
        // audio immediately before speech onset.
        Assert.Equal(new float[] { 2, 3, 4, 5 }, buffer.Drain());
    }

    [Fact]
    public void PreRoll_DrainEmptiesTheRing()
    {
        var buffer = new RecentSampleBuffer(capacity: 4);
        buffer.Append(new float[] { 1, 2 });

        Assert.Equal(new float[] { 1, 2 }, buffer.Drain());
        Assert.Empty(buffer.Drain());
    }

    [Fact]
    public void PreRoll_WrapsWithoutReorderingSamples()
    {
        var buffer = new RecentSampleBuffer(capacity: 3);
        buffer.Append(new float[] { 1, 2 });
        buffer.Append(new float[] { 3 });   // fills
        buffer.Append(new float[] { 4 });   // wraps, evicting 1

        Assert.Equal(new float[] { 2, 3, 4 }, buffer.Drain());
    }

    [Fact]
    public void PreRoll_OversizedAppendKeepsOnlyTheNewestCapacity()
    {
        var buffer = new RecentSampleBuffer(capacity: 3);
        buffer.Append(Enumerable.Range(1, 10).Select(value => (float)value).ToArray());

        Assert.Equal(new float[] { 8, 9, 10 }, buffer.Drain());
    }

    [Fact]
    public void PreRoll_ZeroCapacityIsInert()
    {
        var buffer = new RecentSampleBuffer(capacity: 0);
        buffer.Append(new float[] { 1, 2, 3 });

        Assert.Empty(buffer.Drain());
    }

    [Fact]
    public void TurnCoordinator_ReportsOpenWhileSpeechIsActive()
    {
        var coordinator = new TurnFinalization();
        Assert.False(coordinator.IsTurnOpen);

        coordinator.SetSpeechActive(true);
        Assert.True(coordinator.IsTurnOpen);

        coordinator.SetSpeechActive(false);
        Assert.False(coordinator.IsTurnOpen);
    }

    [Fact]
    public void TurnCoordinator_ReportsOpenWhileAFinalIsInFlight()
    {
        // A lane with an outstanding final still owns the tail of an utterance;
        // closing its socket there would drop it.
        var coordinator = new TurnFinalization();
        coordinator.BeginFinal();

        Assert.True(coordinator.IsTurnOpen);
    }

    [Fact]
    public void TurnCoordinator_ReportsOpenWhileConfirmedTextAwaitsCommit()
    {
        var coordinator = new TurnFinalization();
        long sequence = coordinator.BeginFinal();
        coordinator.CompleteFinal(
            sequence,
            new FinalTranscriptResult("we shipped it last quarter", 0.95f, "en", DurationSeconds: 1.2));

        Assert.True(coordinator.IsTurnOpen);

        coordinator.RequestCommit();
        Assert.False(coordinator.IsTurnOpen);
    }
}
