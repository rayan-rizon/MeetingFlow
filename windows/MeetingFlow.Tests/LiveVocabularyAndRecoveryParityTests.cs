using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Parity with macOS LiveVocabularyAndRecoveryTests: STT vocabulary hints,
/// lost-speech recovery and name-aware routing.
/// </summary>
public sealed class LiveVocabularyAndRecoveryParityTests
{
    [Fact]
    public void Vocabulary_ComesFromTheAccountNameAndProfile()
    {
        var profile = new UserProfileModel
        {
            CompanyName = "Stripe",
            JobDescription = "You will work with PostgreSQL and Kafka on AWS.",
        };
        var terms = SttVocabulary.Build("Rayan Rizon", profile);

        Assert.Equal(new[] { "Rayan", "Rayan Rizon", "Stripe" }, terms.Take(3));
        Assert.Contains("PostgreSQL", terms);
        Assert.Contains("Kafka", terms);
        Assert.Contains("AWS", terms);
    }

    [Fact]
    public void RelayUri_CarriesEachTermAsAnEscapedRepeatedKeyterm()
    {
        Uri uri = DeepgramFluxEngine.RelayUri(FluxAudioLane.Microphone, "en", "soniox", ["Rayan", "C++"]);
        Assert.Contains("keyterm=Rayan", uri.Query);
        // '+' must be escaped, or the relay reads "C  ".
        Assert.Contains("keyterm=C%2B%2B", uri.Query);

        Uri bare = DeepgramFluxEngine.RelayUri(FluxAudioLane.Microphone, "en", "soniox", []);
        Assert.DoesNotContain("keyterm", bare.Query);

        // Deepgram bills keyterms as an add-on: its lanes never carry them.
        Uri flux = DeepgramFluxEngine.RelayUri(FluxAudioLane.Microphone, "en", "deepgram_flux", ["Rayan"]);
        Assert.DoesNotContain("keyterm", flux.Query);
        // At most ten reach Soniox.
        Uri many = DeepgramFluxEngine.RelayUri(
            FluxAudioLane.Microphone, "en", "soniox", Enumerable.Range(1, 20).Select(i => $"Term{i}").ToList());
        Assert.Equal(10, many.Query.Split("keyterm=").Length - 1);
    }

    [Fact]
    public void FinalText_IsCorrectedAgainstTheVocabularyForFree()
    {
        SttVocabulary.SetForTesting(["Rayan", "PostgreSQL", "MySQL", "C++"]);
        try
        {
            Assert.Equal("We moved from MySQL to PostgreSQL in C++.",
                SttVocabulary.Correct("We moved from my sql to postgres QL in c plus plus."));
            // Names and ordinary words are never rewritten.
            Assert.Equal("Ryan, can you check it?", SttVocabulary.Correct("Ryan, can you check it?"));
        }
        finally
        {
            SttVocabulary.SetForTesting([]);
        }
    }

    [Fact]
    public void GapLedger_ReturnsOnlySpeechTheProviderNeverCommitted()
    {
        using var ledger = new uniffi.meeting_flow_core.StreamingGapLedger(
            (uint)AppConfig.AudioSampleRate, AppConfig.StreamingGapRecoverySeconds, AppConfig.VadThreshold);
        ledger.Record(Tone(1));
        ledger.MarkCommitted();
        ledger.MarkTurnOpen();
        ledger.Record([.. Silence(1), .. Tone(2), .. Silence(1)]);

        double seconds = ledger.TakeUncommittedSpeech().Count / (double)AppConfig.AudioSampleRate;
        Assert.InRange(seconds, 2.39, 2.61);
        Assert.Empty(ledger.TakeUncommittedSpeech());
        // No turn opened: the provider judged that audio.
        ledger.Record(Tone(3));
        Assert.Empty(ledger.TakeUncommittedSpeech());
    }

    [Fact]
    public void ARequestForAColleague_IsSentToTheDecisionModel()
    {
        var context = new LiveTurnDecisionContext([], "meeting", UserName: "Rayan Rizon");
        var analysis = QuestionClassifier.Shared.Analyze("Raj, how is the migration going?");
        Assert.Equal(UtteranceIntent.Question, analysis.Intent);

        Assert.Null(LiveTurnRoutingPolicy.LocalDecision(
            "Raj, how is the migration going?", LiveTurnPhase.Final, analysis, context));
        Assert.Equal(LiveTurnRoute.Answer, LiveTurnRoutingPolicy.LocalDecision(
            "Ryan, how is the migration going?", LiveTurnPhase.Final, analysis, context)?.Route);
    }

    [Fact]
    public void LastAnswered_IsTheQuestionTheLatestAnswerRepliedTo()
    {
        var history = new List<ConversationTurn>
        {
            new() { Text = "Tell me about yourself.", AiResponse = "I'm a backend engineer…" },
            new() { Text = "Why did you choose Postgres?" },
            new() { Speaker = "ai", Text = "Because of transactions…" },
            new() { Speaker = "candidate", Text = "Right, and…" },
        };
        var context = LiveTurnDecisionContext.From(history, "And the cache?", "Interview", " Rayan ");
        Assert.Equal("Why did you choose Postgres?", context.LastAnswered);
        Assert.Equal("Rayan", context.UserName);
    }

    private static List<float> Tone(double seconds) =>
        Enumerable.Range(0, (int)(AppConfig.AudioSampleRate * seconds))
            .Select(i => 0.2f * MathF.Sin(i * 0.05f))
            .ToList();

    private static List<float> Silence(double seconds) =>
        Enumerable.Repeat(0f, (int)(AppConfig.AudioSampleRate * seconds)).ToList();
}
