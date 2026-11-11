using MeetingFlow.WinUI.ViewModels;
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
    [Fact]
    public void WrongAnswerLanguageIsRejectedIncludingEnglishOutput()
    {
        const string spanish = "Podemos mejorar la fiabilidad del software con pruebas automáticas, supervisión de los servicios y cambios pequeños que podamos revertir rápidamente si encontramos problemas.";
        const string english = "We can improve software reliability by testing critical customer journeys, monitoring production failures, and releasing small changes that are easy to roll back safely.";
        foreach (var (text, expected) in new[] { (spanish, "en"), (spanish, "fr"), (english, "es") })
            Assert.Equal(StreamHealth.Degenerate, ResponseQualityValidator.StreamCheckpoint(text, "How can we improve reliability?", expected));
        Assert.NotEqual(StreamHealth.Degenerate, ResponseQualityValidator.StreamCheckpoint(english, "How can we improve software reliability?", "en"));
    }

    public static IEnumerable<object[]> AllLanguageSamples()
    {
        using var stream = typeof(LanguageHandlingTests).Assembly.GetManifestResourceStream("languages.json")!;
        using var corpus = System.Text.Json.JsonDocument.Parse(stream);
        foreach (var sample in corpus.RootElement.EnumerateArray())
        {
            string code = sample.GetProperty("code").GetString()!;
            foreach (var field in new[] { "question", "followUp" })
                yield return new object[] { code, sample.GetProperty(field).GetString()! };
        }
    }

    [Theory]
    [MemberData(nameof(AllLanguageSamples))]
    public void EverySupportedLanguageIsDetectedAndNamesTheAnswerLanguage(string expected, string text)
    {
        foreach (var fallback in new[] { "auto", "en", "de", "bn" })
            Assert.Equal(expected, SpokenText.DetectLanguage(text, fallback));
        Assert.True(SpokenText.WordCount(text) >= 3);
        if (expected != "en")
            Assert.Contains($"Answer in {SpokenText.LanguageName(expected)}", SpokenText.LanguageDirective(expected, "en"));
    }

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
    [InlineData("Yes")]
    [InlineData("")]
    public void ShortTextKeepsTheConfiguredLanguage(string text) =>
        Assert.Equal("de", SpokenText.DetectLanguage(text, "de"));

    [Theory]
    [InlineData("¿Cuál es tu mayor fortaleza como ingeniero?", "es")]
    [InlineData("Hoe kunnen we onze software betrouwbaarder maken voor onze klanten?", "nl")]
    [InlineData("Jak możemy poprawić niezawodność naszego oprogramowania dla klientów?", "pl")]
    [InlineData("Hvordan kan vi gøre vores software mere pålidelig for vores kunder?", "da")]
    [InlineData("Hvordan kan vi gjøre programvaren vår mer pålitelig for kundene våre?", "no")]
    [InlineData("Miten voimme parantaa ohjelmistomme luotettavuutta asiakkaillemme?", "fi")]
    [InlineData("What should our team do first to reduce the risk of failure?", "en")]
    public void LatinLanguageSwitchesAreIdentified(string text, string expected) =>
        Assert.Equal(expected, SpokenText.DetectLanguage(text, "de"));

    [Fact]
    public void AutoDetectFallsBackToEnglishNotTheLiteralAuto() =>
        Assert.Equal("en", SpokenText.DetectLanguage("Hmm", "auto"));

    [Fact]
    public void SystemRuleDefaultsToTheOutputLanguageAndFollowsTheQuestion()
    {
        var rule = SpokenText.LanguageRule("de");
        Assert.StartsWith("Respond in German", rule);
        Assert.Contains("LANGUAGE line", rule);
    }

    [Fact]
    public void ASpecificMeetingLanguageKeepsTheAnswerLanguageAndAutoDetectFollowsTheQuestion()
    {
        var fixedMode = SpokenText.LanguageDirective("en", "bn", followsQuestion: false);
        Assert.Contains("answer in Bengali", fixedMode);
        Assert.DoesNotContain("Answer in English", fixedMode);
        Assert.Contains("Answer in English", SpokenText.LanguageDirective("en", "bn", followsQuestion: true));
        Assert.Contains("always written in Bengali", TranscriptionLanguageSupport.AnswerCaption("bn"));
        Assert.Contains("language of the question", TranscriptionLanguageSupport.AnswerCaption("bn", followsQuestion: true));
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
        // Flux has only the multilingual model.
        var korean = TranscriptionLanguageSupport.Describe("cloud_quality", "deepgram_flux", "Korean");
        Assert.False(korean.Supported);
        Assert.Contains("Soniox", korean.Message);
    }

    [Fact]
    public void Nova3PinsEveryPickerLanguageButNotUnlistedOnes()
    {
        foreach (var name in new[] { "English", "Korean", "Bengali", "Finnish", "Chinese (Simplified)" })
            Assert.True(TranscriptionLanguageSupport.Describe("cloud_quality", "nova_3", name).Supported, name);
        Assert.False(TranscriptionLanguageSupport.Describe("cloud_quality", "nova_3", "Thai").Supported);
    }

    [Fact]
    public void SmartSaverIsJudgedOnYourMicrophoneAsWellAsTheSpeaker()
    {
        var bengali = TranscriptionLanguageSupport.Describe("smart_saver", "whisper", "Bengali");
        Assert.True(bengali.Supported);
        Assert.StartsWith("Your voice", bengali.Message);
        Assert.Contains("Cloud Quality", bengali.Message);
        Assert.True(bengali.Message.Length < 110, bengali.Message);
        Assert.Contains("Live captions work in English", TranscriptionLanguageSupport.Describe("smart_saver", "whisper", "English").Message);
    }

    [Fact]
    public void LocalPrivacyAdmitsBengaliIsNotAccurateAndNamesTheSettingThatIs()
    {
        var note = TranscriptionLanguageSupport.Describe("local_privacy", "whisper", "Bengali");
        Assert.False(note.Supported);
        Assert.Contains("Cloud Quality", note.Message);
        Assert.Equal("Bengali · needs Cloud Quality", TranscriptionLanguageSupport.PickerLabel("Bengali", "local_privacy", "whisper"));
        Assert.True(TranscriptionLanguageSupport.IsSupported("local_privacy", "whisper", "Japanese"));
        Assert.True(TranscriptionLanguageSupport.IsSupported("cloud_quality", "soniox", "Bengali"));
        Assert.True(TranscriptionLanguageSupport.IsSupported("smart_saver", "whisper", "Bengali"));
    }

    [Fact]
    public void SmartSaverSupportsEveryLanguageAndNotesTheSlowerMicrophoneForNonLatinScripts()
    {
        var note = TranscriptionLanguageSupport.Describe("smart_saver", "whisper", "Korean");
        Assert.True(note.Supported);
        Assert.Contains("Your voice", note.Message);
        Assert.DoesNotContain("Whisper", note.Message);
    }

    [Fact]
    public void UnsupportedRowsStayListedButSayWhatToChoose()
    {
        Assert.False(TranscriptionLanguageSupport.IsSupported("cloud_quality", "nova_3", "Thai"));
        Assert.Equal("Korean · needs Soniox", TranscriptionLanguageSupport.PickerLabel("Korean", "cloud_quality", "deepgram_flux"));
        Assert.Equal("English", TranscriptionLanguageSupport.PickerLabel("English", "cloud_quality", "nova_3"));
        Assert.True(TranscriptionLanguageSupport.IsSupported("cloud_quality", "nova_3", "Auto-detect"));
        Assert.False(TranscriptionLanguageSupport.IsSupported("cloud_quality", "deepgram_flux", "Korean"));
        Assert.True(TranscriptionLanguageSupport.IsSupported("cloud_quality", "soniox", "Korean"));
    }

    [Theory]
    [InlineData("whisper")]
    [InlineData("")]
    public void CloudQualitySupportUsesTheActualFallbackEngine(string selected)
    {
        // macOS TranscriptionRoutingMode.liveEngine: an on-device pick under Cloud Quality runs on Soniox.
        Assert.Equal("soniox", SpeechLaneRouting.Engine("cloud_quality", selected, interviewer: true));
        Assert.True(TranscriptionLanguageSupport.IsSupported("cloud_quality", selected, "Korean"));
        Assert.Contains("Korean", TranscriptionLanguageSupport.Describe("cloud_quality", selected, "Korean").Message);
    }

    [Fact]
    public void SupportMessagesNameNoEngineExceptTheSuggestedOne()
    {
        var supported = TranscriptionLanguageSupport.Describe("cloud_quality", "nova_3", "English").Message;
        Assert.DoesNotContain("Deepgram", supported);
        Assert.DoesNotContain("Nova", supported);
        var caption = TranscriptionLanguageSupport.AnswerCaption("ja");
        Assert.Contains("Japanese", caption);
        Assert.DoesNotContain("GPT", caption);
        Assert.DoesNotContain("DeepSeek", caption);
    }

    [Fact]
    public void ReturningUserSkipsOnboardingOnlyWhenNothingIsLeftToSetUp()
    {
        Assert.True(OnboardingState.IsReturningUser(signedIn: true, microphoneGranted: true, personalized: true));
        Assert.False(OnboardingState.IsReturningUser(signedIn: false, microphoneGranted: true, personalized: true));
        Assert.False(OnboardingState.IsReturningUser(signedIn: true, microphoneGranted: false, personalized: true));
        Assert.False(OnboardingState.IsReturningUser(signedIn: true, microphoneGranted: true, personalized: false));
    }

    [Theory]
    [InlineData(0.4, "under a minute")]
    [InlineData(57, "about 13 min")]
    [InlineData(3120, "about 11 h")]
    public void LowCreditTextReadsAsADuration(double credits, string expected) =>
        Assert.Equal(expected, MeetingTimeText.Describe(credits));

    [Fact]
    public void OnlyARealSignOutResetsPreferences()
    {
        Assert.False(AppPreferences.ShouldResetOnSignOut(null, false));
        Assert.False(AppPreferences.ShouldResetOnSignOut(false, true));
        Assert.False(AppPreferences.ShouldResetOnSignOut(false, false));
        Assert.True(AppPreferences.ShouldResetOnSignOut(true, false));
    }
}
