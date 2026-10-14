using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Windows parity for the macOS multilingual fixes (LanguageHandlingTests.swift):
/// unspaced-script word counts, spoken-language detection, the answer-language
/// rule and per-question directive, the language-support notes, and the
/// minutes-left text in the low-credit bar.
/// </summary>
public sealed class LanguageHandlingTests
{
    [Theory]
    [InlineData("What is your biggest strength", 5)]
    [InlineData("Was ist Ihre größte Stärke", 5)]
    [InlineData("당신의 가장 큰 강점은 무엇입니까", 5)]
    [InlineData("", 0)]
    [InlineData("好", 1)]
    public void WordCountMatchesWhitespaceSplitForSpacedLanguages(string text, int expected) =>
        Assert.Equal(expected, SpokenText.WordCount(text));

    [Theory]
    [InlineData("エンジニアとしてのあなたの最大の強みは何ですか", 5)]
    [InlineData("你最大的优势是什么", 4)]
    [InlineData("คุณมีจุดแข็งอะไรบ้าง", 3)]
    [InlineData("Swiftでの経験について教えてください", 4)]
    public void UnspacedLanguagesAreNotOneWord(string text, int atLeast) =>
        Assert.True(SpokenText.WordCount(text) >= atLeast, text);

    [Theory]
    [InlineData("エンジニアとしてのあなたの最大の強みは何ですか", "ja")]
    [InlineData("你最大的优势是什么", "zh")]
    [InlineData("Какая у вас самая сильная сторона как инженера", "ru")]
    [InlineData("당신의 가장 큰 강점은 무엇입니까", "ko")]
    [InlineData("ما هي نقاط قوتك الأساسية في العمل", "ar")]
    public void SpokenScriptIsIdentifiedNotTheConfiguredLanguage(string text, string expected) =>
        Assert.Equal(expected, SpokenText.DetectLanguage(text, "de"));

    [Theory]
    [InlineData("¿Cuál es tu mayor fortaleza como ingeniero?")]
    [InlineData("Yes")]
    [InlineData("")]
    public void LatinOrShortTextKeepsTheConfiguredLanguage(string text) =>
        Assert.Equal("de", SpokenText.DetectLanguage(text, "de"));

    [Fact]
    public void AutoDetectFallsBackToEnglishNotTheLiteralAuto() =>
        Assert.Equal("en", SpokenText.DetectLanguage("Hmm", "auto"));

    [Fact]
    public void SystemRuleDefaultsToTheOutputLanguageAndFollowsTheQuestion()
    {
        var rule = SpokenText.LanguageRule("de");
        Assert.StartsWith("Respond in German", rule);
        Assert.Contains("another language", rule);
    }

    [Fact]
    public void EachQuestionNamesItsOwnLanguage()
    {
        Assert.Equal("The question above is in Spanish. Answer in Spanish, not English.",
            SpokenText.LanguageDirective("es", "en"));
        Assert.Equal("The question above is in Japanese. Answer in Japanese, not English.",
            SpokenText.LanguageDirective("ja", "en"));
    }

    [Theory]
    [InlineData("en", "en")]
    [InlineData("auto", "fr")]
    [InlineData("xx", "fr")]
    [InlineData(null, "fr")]
    public void NoDirectiveWhenTheQuestionIsInTheOutputLanguageOrUnknown(string? turn, string output) =>
        Assert.Null(SpokenText.LanguageDirective(turn, output));

    [Fact]
    public void SonioxSupportsEveryListedLanguage()
    {
        foreach (var name in new[] { "Auto-detect", "English", "Korean", "Bengali", "Finnish", "Chinese (Simplified)" })
            Assert.True(TranscriptionLanguageSupport.Describe("cloud_quality", "soniox", name).Supported, name);
    }

    [Fact]
    public void DeepgramStreamingCoversExactlyTheDocumentedTenLanguages()
    {
        Assert.Equal(10, TranscriptionLanguageSupport.DeepgramLiveLanguages.Count);
        Assert.True(TranscriptionLanguageSupport.Describe("cloud_quality", "deepgram_flux", "Japanese").Supported);
        var korean = TranscriptionLanguageSupport.Describe("cloud_quality", "nova_3", "Korean");
        Assert.False(korean.Supported);
        Assert.Contains("Soniox", korean.Message);
    }

    [Fact]
    public void SmartSaverUsesSonioxForTheOtherPartyAndWhisperForTheMicrophone()
    {
        var note = TranscriptionLanguageSupport.Describe("smart_saver", "whisper", "Korean");
        Assert.True(note.Supported);
        Assert.Contains("Soniox", note.Message);
        Assert.Contains("Whisper", note.Message);
    }

    [Theory]
    [InlineData(0.4, "under a minute")]
    [InlineData(57, "about 13 min")]
    [InlineData(3120, "about 11 h")]
    public void LowCreditTextReadsAsADuration(double credits, string expected) =>
        Assert.Equal(expected, MeetingTimeText.Describe(credits));
}
