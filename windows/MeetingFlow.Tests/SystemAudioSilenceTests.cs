using System;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// WASAPI loopback only produces packets while something is rendering. Without synthesized
/// silence the speech pipeline stops receiving chunks the moment the interviewer stops
/// talking, so the VAD never sees the pause that ends an utterance: the live draft freezes
/// on its last words and the turn is only finalized when the meeting is stopped. macOS does
/// not need this because ScreenCaptureKit delivers continuous silent buffers.
/// </summary>
public sealed class SystemAudioSilenceTests
{
    private static readonly TimeSpan Chunk = TimeSpan.FromMilliseconds(300);

    [Theory]
    [InlineData(0, 0)]
    [InlineData(299, 0)]
    [InlineData(300, 1)]
    [InlineData(650, 2)]
    public void IdleTapEmitsOneSilentChunkPerElapsedChunkPeriod(int elapsedMs, int expected) =>
        Assert.Equal(
            expected,
            SystemAudioService.SilentChunksToEmit(TimeSpan.FromMilliseconds(elapsedMs), Chunk));

    [Fact]
    public void ABacklogIsCappedRatherThanFlushedIntoTheDetector()
    {
        // A descheduled timer (machine sleep, a long GC pause) must not hand the VAD
        // half a minute of silence at once and retroactively split the turn.
        Assert.Equal(4, SystemAudioService.SilentChunksToEmit(TimeSpan.FromSeconds(30), Chunk));
    }

    [Fact]
    public void ADegenerateChunkDurationEmitsNothingRatherThanDividingByZero() =>
        Assert.Equal(0, SystemAudioService.SilentChunksToEmit(TimeSpan.FromSeconds(1), TimeSpan.Zero));
}
