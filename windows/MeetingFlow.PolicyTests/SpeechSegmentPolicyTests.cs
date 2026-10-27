using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// Mirrors macOS LongSpeechSegmentTests: one unbroken answer used to grow a single
/// segment, and past 30s only its newest audio was kept.
public sealed class SpeechSegmentPolicyTests
{
    private const float Speech = 0.08f;
    private const float Breath = 0.01f;

    private static List<float> Levels(int count, float level = Speech) => Enumerable.Repeat(level, count).ToList();

    [Fact]
    public void ShortSegmentIsNeverCut()
    {
        var levels = Levels(12);
        levels.Add(Breath);
        Assert.Null(SpeechSegmentPolicy.LongSegmentCutIndex(levels, 3.9));
    }

    [Fact]
    public void PauseAfterMinimumLengthCutsAtThatPause()
    {
        var levels = Levels(20);
        levels.Add(Breath);
        Assert.Equal<int?>(20, SpeechSegmentPolicy.LongSegmentCutIndex(levels, 6.3));
    }

    [Fact]
    public void NoPauseKeepsGrowingUntilHardLimit()
    {
        Assert.Null(SpeechSegmentPolicy.LongSegmentCutIndex(Levels(40), 12));
    }

    [Fact]
    public void HardLimitCutsAtQuietestChunkInSecondHalf()
    {
        var levels = Levels(70);
        levels[10] = 0.001f; // first half: too early to cut there
        levels[50] = 0.05f;
        Assert.Equal<int?>(50, SpeechSegmentPolicy.LongSegmentCutIndex(levels, AppConfig.LongSegmentCutHardSeconds + 1));
    }

    [Fact]
    public void HardLimitStaysBelowTheContextThatUsedToDropAudio()
    {
        Assert.True(AppConfig.LongSegmentCutHardSeconds < AppConfig.MaxWhisperContextSeconds);
        Assert.True(AppConfig.LongSegmentCutMinSeconds <= AppConfig.MaxPartialAudioSeconds);
    }

    [Fact]
    public void ResumeRetryBackoffCoversTheRelayOneStreamGuard()
    {
        // The relay refuses a second lease for ~10s while the previous one
        // finalizes; the linear backoff must outlast it before giving up.
        double waits = Enumerable.Range(1, AppConfig.FluxResumeMaxAttempts - 1)
            .Sum(attempt => AppConfig.FluxResumeRetryDelaySeconds * attempt);
        Assert.True(waits >= 10);
    }
}
