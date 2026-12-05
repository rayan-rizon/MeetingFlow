using System.Linq;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Whisper.net;
using Xunit;
namespace MeetingFlow.Tests;

/// <summary>macOS parity for the phantom-transcript and Smart Saver pricing fixes.</summary>
public sealed class TranscriptionAccuracyParityTests
{
    private static WhisperToken Token(string text, float logProb) => new() { Text = text, ProbabilityLog = logProb };

    [Fact]
    public void WhisperDropsSegmentsBelowItsOwnLogProbFloor()
    {
        // "The road to the city is now closed." invented from room noise.
        Assert.False(WhisperService.IsSpeechSegment(new[] { Token(" The", -1.3f), Token(" road", -1.6f), Token(" closed", -1.2f) }));
        Assert.True(WhisperService.IsSpeechSegment(new[] { Token(" Can", -0.2f), Token(" you", -0.4f), Token(" explain", -0.5f) }));
        Assert.True(WhisperService.IsSpeechSegment(new[] { Token(" Yes", -1.0f) }), "Whisper's floor is inclusive at -1.0");
    }

    [Fact]
    public void ControlTokensAndMissingTokenDataDoNotDecide()
    {
        Assert.True(WhisperService.IsSpeechSegment(new[] { Token("[_BEG_]", -9f), Token(" Hello", -0.3f), Token("<|endoftext|>", -9f) }));
        Assert.True(WhisperService.IsSpeechSegment(null));
    }

    [Fact]
    public void WhisperTextLosesBrokenBytesAndInWordLoops()
    {
        Assert.Equal("এমন য়দি হত", WhisperService.CleanText("এমন য়দি হত\uFFFD", "bn"));
        Assert.Equal("ভািটাই পের", WhisperService.CleanText("ভা\uFFFDিটাই পের", "bn"));
        Assert.Equal("জায়গায় আর", WhisperService.CleanText("জায়গায়ায়ায়ায় আর", "bn"));
        // Latin text is never touched beyond broken bytes and spacing.
        Assert.Equal("hahaha so funny", WhisperService.CleanText("hahaha  so funny", "en"));
    }

    [Fact]
    public void WhisperNonSpeechTagsAreNotTranscript()
    {
        // Seen as "You" lines in a live Windows meeting (2026-12-06).
        Assert.Equal("", WhisperService.CleanText("[BLANK_AUDIO]", "en"));
        Assert.Equal("", WhisperService.CleanText("[BLANK_AUDIO] [BLANK_AUDIO]", "en"));
        Assert.Equal("", WhisperService.CleanText("[Music]", "en"));
        Assert.Equal("", WhisperService.CleanText("(upbeat music)", "en"));
        Assert.Equal("", WhisperService.CleanText("♪ ♪", "en"));
        Assert.Equal("I led the release", WhisperService.CleanText("[BLANK_AUDIO] I led the release", "en"));
        // Parentheses inside real speech stay.
        Assert.Equal("we shipped (finally) on time", WhisperService.CleanText("we shipped (finally) on time", "en"));
    }

    [Fact]
    public void RealSpeechAheadOfARepetitionLoopIsKeptAndTheLoopIsDropped()
    {
        const string spoken = "আমি গত পাঁচ বছর ধরে একটি কোম্পানিতে কাজ করছি";
        Assert.Equal(spoken, WhisperService.TrimRepetition(spoken + string.Concat(Enumerable.Repeat(" ধন্যবাদ আপনাকে", 5))));
        Assert.Equal(spoken, WhisperService.TrimRepetition(spoken));
        // A loop from the first word is invented text, however confident.
        Assert.Null(WhisperService.TrimRepetition("ধন্যবাদ আপনাকে ধন্যবাদ আপনাকে ধন্যবাদ আপনাকে"));
        Assert.Null(WhisperService.TrimRepetition("the road is closed the road is closed the road is closed"));
    }

    [Fact]
    public void SmartSaverIsPricedAsOneSonioxLane()
    {
        Assert.Equal(AppConfig.CreditCostSonioxPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("soniox", "en"));
        Assert.Equal(AppConfig.CreditCostFluxMultilingualPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("deepgram_flux", "bn"));
        Assert.Null(SttEngineCatalog.CreditsPerLaneMinute("whisper", "en"));
    }

    [Fact]
    public void NovaIsPricedByTheLanguageModeTheRelayLeases()
    {
        // Must match start_deepgram_stream_usage_lease: `multi` at Deepgram's
        // Multilingual rate, a pinned language at monolingual Nova-3.
        Assert.Equal(0.0092 * 1.20 / 0.001, AppConfig.CreditCostNovaMultilingualStreamingPerLaneMinute, 6);
        Assert.Equal(0.0077 * 1.20 / 0.001, AppConfig.CreditCostNovaStreamingPerLaneMinute, 6);
        // AssemblyAI Universal-3.6 Pro Realtime: $0.45 per session HOUR. Must match the 9.0 lease rate.
        Assert.Equal(9.0, AppConfig.CreditCostAssemblyAIPerLaneMinute, 6);
        Assert.Equal(AppConfig.CreditCostAssemblyAIPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("assemblyai", "en"));
        // Universal-Streaming English: $0.15 per session HOUR, the 3.0 lease rate.
        Assert.Equal(3.0, AppConfig.CreditCostAssemblyAIEnglishPerLaneMinute, 6);
        Assert.Equal(AppConfig.CreditCostAssemblyAIEnglishPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("assemblyai_english", "en"));
        Assert.Equal(AppConfig.CreditCostNovaMultilingualStreamingPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("nova_3", "en"));
        Assert.Equal(AppConfig.CreditCostNovaStreamingPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("nova_3", "bn"));
    }
}

/// <summary>macOS parity: mic bleed in unspaced scripts is compared as character pairs.</summary>
public sealed class ComparisonTokensParityTests
{
    [Fact]
    public void UnspacedScriptsBecomeCharacterPairs()
    {
        Assert.Equal(new[] { "你好", "好吗" }, ComparisonTokens.Tokens("你好吗"));
        Assert.Equal(new[] { "hello", "world" }, ComparisonTokens.Tokens("Hello, WORLD!"));
        var speaker = ComparisonTokens.Tokens("誇りに思っているプロジェクトについて教えてください").ToHashSet();
        var mic = ComparisonTokens.Tokens("ほこりに思っているプロジェクトについて教えてください。").ToHashSet();
        double jaccard = (double)speaker.Intersect(mic).Count() / speaker.Union(mic).Count();
        Assert.True(jaccard >= 0.75, $"same question across recognizers scored {jaccard}");
    }
}

/// <summary>macOS parity: router unreachable, non-English requests without "?" are answered.</summary>
public sealed class LiveTurnFallbackParityTests
{
    [Theory]
    [InlineData("Расскажите, пожалуйста, о проекте, которым вы гордитесь.", true)]
    [InlineData("誇りに思っているプロジェクトについて教えてください。", true)]
    [InlineData("Cuéntame sobre un proyecto del que estés orgulloso.", true)]
    [InlineData("자랑스러운 프로젝트에 대해 말씀해 주세요.", true)]
    [InlineData("We mostly work async here.", false)]
    [InlineData("من الواضح أن الفريق يعمل بجد.", false)]
    public void FallbackAnswersRequestsAndStillIgnoresStatements(string text, bool answers)
    {
        var analysis = new MeetingFlow.WinUI.Models.TurnIntentAnalysis(
            MeetingFlow.WinUI.Models.QuestionCategory.Unknown, MeetingFlow.WinUI.Models.UtteranceIntent.Statement);
        var route = LiveTurnRoutingPolicy.Fallback(LiveTurnPhase.Final, analysis, text).Route;
        Assert.Equal(answers ? LiveTurnRoute.Answer : LiveTurnRoute.Ignore, route);
    }
}

public sealed class WhisperStockPhraseParityTests
{
    [Theory]
    [InlineData("Thank you.", true)]
    [InlineData("Let's see.", true)]
    [InlineData("ご視聴ありがとうございました。", true)]
    [InlineData("ধন্যবাদ।", true)]
    [InlineData("Thank you for the question, I'd explain it this way.", false)]
    [InlineData("Okay.", false)]
    public void StockPhrasesMatchMacOS(string text, bool stock) =>
        Assert.Equal(stock, WhisperService.IsStockPhrase(text));

    private static float[] Tone(float rms, double seconds)
    {
        int count = (int)(seconds * 16_000);
        float amplitude = rms * MathF.Sqrt(2);
        var samples = new float[count];
        for (int i = 0; i < count; i++) samples[i] = MathF.Sin(i * 220 * 2 * MathF.PI / 16_000) * amplitude;
        return samples;
    }

    private static float[] Spoken() => [.. Tone(0.002f, 0.3), .. Tone(0.05f, 0.5), .. Tone(0.002f, 0.3)];

    /// Regression (replay, 2026-10-29): a spoken "Thank you." was filtered.
    [Fact]
    public void ASpokenThankYouIsKept() =>
        Assert.True(WhisperService.MicStockPhraseIsSpoken(Spoken(), couldBeSpeakerBleed: false));

    [Fact]
    public void AThankYouOverNoiseIsStillFiltered() =>
        Assert.False(WhisperService.MicStockPhraseIsSpoken(Tone(0.15f, 2), couldBeSpeakerBleed: false));

    [Fact]
    public void AThankYouDuringSpeakerAudioIsStillFiltered() =>
        Assert.False(WhisperService.MicStockPhraseIsSpoken(Spoken(), couldBeSpeakerBleed: true));
}
