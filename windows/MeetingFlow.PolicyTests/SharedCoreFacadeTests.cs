using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// The Windows façades over the shared core's speech pace and transcript draft
/// rules, run against the real Rust library. The same cases as the WinUI suite,
/// which needs Windows to build.
/// </summary>
public sealed class SharedCoreFacadeTests
{
    private static readonly DateTime Start = new(2026, 1, 1, 12, 0, 0, DateTimeKind.Utc);

    [Fact]
    public void PaceWordCountIgnoresPunctuationOnlyTokens() =>
        Assert.Equal(3, SpeechPaceTracker.WordCount("hello, world — ... 123"));

    [Fact]
    public void SustainedFastSpeechIsFlaggedOnlyAfterTheConfirmationWindow()
    {
        var tracker = new SpeechPaceTracker();
        SpeechPaceTracker.Snapshot last = default;
        bool flaggedEarly = false;
        for (double t = 0.5; t <= 5.0; t += 0.5)
        {
            last = tracker.RecordCumulative(string.Join(" ", Enumerable.Repeat("word", (int)(3.4 * t))), t, Start.AddSeconds(t));
            if (t < 5.0 && last.IsTooFast) flaggedEarly = true;
        }
        Assert.False(flaggedEarly);
        Assert.True(last.IsTooFast);
        Assert.True(last.WordsPerMinute > SpeechPaceTracker.MaxWordsPerMinute);
        // No fresh sample for longer than the freshness window clears it.
        Assert.True(tracker.CurrentAt(Start.AddSeconds(5.5)).IsTooFast);
        Assert.False(tracker.CurrentAt(Start.AddSeconds(8)).IsTooFast);
    }

    [Fact]
    public void ConversationalPaceIsNeverFlagged()
    {
        var tracker = new SpeechPaceTracker();
        SpeechPaceTracker.Snapshot last = default;
        for (double t = 0.5; t <= 12; t += 0.5)
            last = tracker.RecordCumulative(string.Join(" ", Enumerable.Repeat("word", (int)(2.0 * t))), t, Start.AddSeconds(t));
        Assert.False(last.IsTooFast);
    }

    [Fact]
    public void DraftRevealsOnlyAgreedWordsAndGuardsTheTail()
    {
        var stabilizer = new TranscriptDraftStabilizer();
        Assert.Equal(string.Empty, stabilizer.Ingest("Tell me about the cache"));
        Assert.Equal(string.Empty, stabilizer.Ingest("Tell me about the cache"));
        Assert.Equal("tell me about the", stabilizer.Ingest("tell me about the cache"));
        stabilizer.Reset();
        Assert.Equal(string.Empty, stabilizer.Text);
    }

    [Fact]
    public void DraftBridgesARollingWindowToTheAcceptedDraft()
    {
        var stabilizer = new TranscriptDraftStabilizer();
        for (int i = 0; i < 3; i++) stabilizer.Ingest("a b c d e");
        Assert.Equal("a b c d", stabilizer.Text);
        stabilizer.Ingest("c d e f g h");
        stabilizer.Ingest("c d e f g h");
        Assert.Equal("a b c d e f g", stabilizer.Ingest("c d e f g h"));
    }

    [Fact]
    public void DraftAgreementIgnoresAccentsAndEdgePunctuationLikeMacOS()
    {
        var stabilizer = new TranscriptDraftStabilizer(agreementCount: 2, guardedTrailingWords: 0);
        stabilizer.Ingest("Send the resume");
        Assert.Equal("send the Résumé.", stabilizer.Ingest("send the Résumé."));
    }
}
