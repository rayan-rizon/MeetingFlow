using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// macOS TypedQuestionLanguageTests. A typed question or note used to be stamped with the
/// Answer Language whatever it said; it is now read the way live speech is, and English,
/// the primary language, keeps exactly the behaviour it had.
/// </summary>
public sealed class TypedQuestionLanguageParityTests
{
    private const string Bangla = "আমার প্রজেক্টের সবচেয়ে বড় চ্যালেঞ্জ কী ছিল এবং কীভাবে সমাধান করেছিলাম?";

    public static TheoryData<string, string> Questions => new()
    {
        { "bn", Bangla },
        { "hi", "आपके प्रोजेक्ट की सबसे बड़ी चुनौती क्या थी और आपने इसे कैसे हल किया?" },
        { "es", "¿Cuál fue el mayor desafío de tu proyecto y cómo lo resolviste con tu equipo?" },
        { "fr", "Quel a été le plus grand défi de votre projet et comment l'avez-vous résolu avec votre équipe ?" },
        { "de", "Was war die größte Herausforderung in deinem Projekt und wie hast du sie mit deinem Team gelöst?" },
        { "ja", "プロジェクトで最大の課題は何でしたか。どのように解決しましたか。" },
        { "ko", "프로젝트에서 가장 큰 어려움은 무엇이었고 어떻게 해결하셨나요?" },
        { "ar", "ما هو أكبر تحد واجهته في مشروعك وكيف قمت بحله مع فريقك؟" },
        { "ru", "Какой была самая большая проблема в вашем проекте и как вы её решили?" },
    };

    [Theory]
    [MemberData(nameof(Questions))]
    public void ATypedQuestionIsReadInItsOwnLanguageUnderAutoDetect(string code, string text) =>
        Assert.Equal(code, SpokenText.TypedLanguage(text, "auto", "en"));

    [Theory]
    [InlineData("What was the biggest challenge in your last project and how did you solve it?")]
    [InlineData("Interview question number four.")]
    [InlineData("Can you walk me through how you would design a rate limiter?")]
    [InlineData("make it shorter")]
    [InlineData("Which option is cheaper?")]
    public void EnglishStaysEnglishForAnEnglishProfile(string text)
    {
        // Auto-detect, and a meeting set to English: the stamp is the same as before the fix.
        Assert.Equal("en", SpokenText.TypedLanguage(text, "auto", "en"));
        Assert.Equal("en", SpokenText.TypedLanguage(text, "en", "en"));
    }

    [Fact]
    public void ASpecificMeetingLanguageKeepsTheAnswerLanguage()
    {
        Assert.Equal("bn", SpokenText.TypedLanguage("Which option is cheaper?", "bn", "bn"));
        Assert.Equal("en", SpokenText.TypedLanguage(Bangla, "en", "en"));
    }

    [Fact]
    public void AnEnglishQuestionNeedsNoLanguageLineForAnEnglishAnswer()
    {
        Assert.Null(SpokenText.TypedQuestionLanguageLine("Which option is cheaper?", "auto", "en"));
        Assert.Null(SpokenText.TypedQuestionLanguageLine("Which option is cheaper?", "en", "en"));
        Assert.Null(SpokenText.TypedQuestionLanguageLine("", "auto", "bn"));
        Assert.Null(SpokenText.TypedQuestionLanguageLine("   ", "auto", "bn"));
    }

    [Fact]
    public void ABanglaScreenshotQuestionIsNamedBanglaUnderAutoDetect()
    {
        Assert.Equal("The question above is in Bengali. Answer in Bengali, not English.",
            SpokenText.TypedQuestionLanguageLine(Bangla, "auto", "en"));
        Assert.Null(SpokenText.TypedQuestionLanguageLine(Bangla, "auto", "bn"));
    }

    [Fact]
    public void ANoteInTheAnswersOwnLanguageAddsNothing()
    {
        Assert.Null(SpokenText.SteeringNoteLanguage("mention my Python project", "en", "auto"));
        Assert.Null(SpokenText.SteeringNoteLanguage(Bangla, "bn", "auto"));
        Assert.Null(SpokenText.SteeringNoteLanguage("shorter", "bn", "auto"));
    }

    [Fact]
    public void ANoteInAnotherLanguageIsAnsweredInItOnlyUnderAutoDetect()
    {
        Assert.Equal("Bengali", SpokenText.SteeringNoteLanguage(Bangla, "en", "auto"));
        Assert.Null(SpokenText.SteeringNoteLanguage(Bangla, "en", "en"));
    }
}
