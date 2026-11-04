using System;
using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class VadReliabilityTests
{
    [Theory]
    [InlineData(100, 300, 1)]
    [InlineData(800, 300, 3)]
    [InlineData(1400, 300, 5)]
    public void MillisecondThresholds_AlwaysRoundUp(
        int configuredMilliseconds,
        int chunkMilliseconds,
        int expectedChunks)
    {
        Assert.Equal(
            expectedChunks,
            VADProcessor.RequiredChunksForMilliseconds(
                configuredMilliseconds,
                chunkMilliseconds));
    }

    [Fact]
    public void Vad_RearmsAfterConsecutiveSentenceHangover()
    {
        var vad = new VADProcessor(speechOnsetMs: 0, silenceHangoverMs: 800);
        var quiet = new float[4_800];
        var speech = CreateSpeechFrame();

        for (int index = 0; index < 4; index++)
        {
            vad.Process(quiet);
        }

        Assert.Equal(VADEvent.SpeechStarted, vad.Process(speech).Event);
        Assert.True(vad.Process(quiet).IsSpeech);
        Assert.True(vad.Process(quiet).IsSpeech);
        Assert.Equal(VADEvent.SpeechEnded, vad.Process(quiet).Event);
        Assert.Equal(VADEvent.SpeechStarted, vad.Process(speech).Event);
    }

    private static float[] CreateSpeechFrame()
    {
        var samples = new float[4_800];
        for (int index = 0; index < samples.Length; index++)
        {
            samples[index] = (float)(Math.Sin(index * 0.3) * 0.5);
        }
        return samples;
    }
}

public sealed class TurnFinalizationTests
{
    [Fact]
    public void OverlappingFinals_AreAppliedAndCommittedInCaptureOrder()
    {
        var coordinator = new TurnFinalization();
        long first = coordinator.BeginFinal();
        long second = coordinator.BeginFinal();

        var secondCompletion = coordinator.CompleteFinal(
            second,
            new FinalTranscriptResult("second sentence", 0.8f, "en"));
        Assert.Empty(secondCompletion.NewlyConfirmedText);

        var firstCompletion = coordinator.CompleteFinal(
            first,
            new FinalTranscriptResult("first sentence", 0.9f, "en"));
        Assert.Equal("first sentence second sentence", firstCompletion.NewlyConfirmedText);

        var commit = coordinator.RequestCommit();
        Assert.Equal("first sentence second sentence", commit.Text);
    }

    [Fact]
    public void DeferredPriorSentence_IsNotDiscardedWhenNewSpeechBegins()
    {
        var coordinator = new TurnFinalization();
        long first = coordinator.BeginFinal();
        coordinator.SetSpeechActive(true);
        coordinator.CompleteFinal(first, new FinalTranscriptResult("prior sentence", 0.9f, "en"));

        Assert.True(coordinator.RequestCommit().WasDeferred);

        long second = coordinator.BeginFinal();
        coordinator.CompleteFinal(second, new FinalTranscriptResult("new sentence", 0.8f, "en"));
        coordinator.SetSpeechActive(false);

        Assert.True(coordinator.DeferredCommitReady);
        var commit = coordinator.RequestCommit();
        Assert.Equal("prior sentence new sentence", commit.Text);
    }

    [Fact]
    public void DeferredPriorSentence_CommitsWhenNewSpeechEndsWithoutAUsableFinal()
    {
        var coordinator = new TurnFinalization();
        long sequence = coordinator.BeginFinal();
        coordinator.CompleteFinal(sequence, new FinalTranscriptResult("prior sentence", 0.9f, "en"));

        coordinator.SetSpeechActive(true);
        Assert.True(coordinator.RequestCommit().WasDeferred);
        coordinator.SetSpeechActive(false);

        Assert.True(coordinator.DeferredCommitReady);
        var commit = coordinator.RequestCommit();
        Assert.Equal("prior sentence", commit.Text);
    }
}

public sealed class ReportLayoutParityTests
{
    [Fact]
    public void Expansion_PreservesPriorFrameAndFitsActiveMonitor()
    {
        var current = new WindowGeometry(400, 20, 890, 300);
        var workArea = new WindowGeometry(0, 0, 1920, 1080);

        var expanded = ReportWindowLayout.ExpandedFrame(current, workArea);

        Assert.Equal(640, expanded.Height);
        Assert.Equal(current.X, expanded.X);
        Assert.Equal(current.Y, expanded.Y);
        Assert.True(expanded.Right <= workArea.Right - ReportWindowLayout.ScreenMargin);
        Assert.True(expanded.Bottom <= workArea.Bottom - ReportWindowLayout.ScreenMargin);
        Assert.Equal(current, ReportWindowLayout.Constrain(current, workArea));
    }

    [Fact]
    public void Expansion_ConstrainsOversizedOrOffscreenFrameWithoutChangingSavedGeometry()
    {
        var saved = new WindowGeometry(750, -40, 900, 300);
        var workArea = new WindowGeometry(0, 0, 800, 700);

        var expanded = ReportWindowLayout.ExpandedFrame(saved, workArea);

        Assert.Equal(760, expanded.Width);
        Assert.Equal(20, expanded.X);
        Assert.Equal(20, expanded.Y);
        Assert.Equal(640, expanded.Height);
        Assert.Equal(750, saved.X);
        Assert.Equal(900, saved.Width);
    }

    [Fact]
    public void Expansion_UsesAvailableHeightOnCompactMonitor()
    {
        var expanded = ReportWindowLayout.ExpandedFrame(
            new WindowGeometry(20, 20, 700, 260),
            new WindowGeometry(0, 0, 800, 500));

        Assert.Equal(460, expanded.Height);
        Assert.Equal(20, expanded.Y);
    }

    [Theory]
    [InlineData(900, 5)]
    [InlineData(620, 5)]
    [InlineData(619, 5)]
    [InlineData(420, 3)]
    [InlineData(112, 1)]
    public void MetricCards_UseWideOrCompactColumns(double width, int expectedColumns)
    {
        Assert.Equal(expectedColumns, MeetingReportPanel.ResolveMetricColumnCount(width));
    }
}
