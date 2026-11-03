using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class LanguageDirectiveTests
{
    [Theory]
    [InlineData(null, "en")]
    [InlineData("", "en")]
    [InlineData("EN", "en")]
    [InlineData("AuTo", "en")]
    [InlineData("unknown", "en")]
    public void MissingAutomaticSameAndUnknownLanguagesDoNotOverrideAnswers(string? spoken, string output)
    {
        Assert.Null(SpokenText.LanguageDirective(spoken, output));
        Assert.Null(SpokenText.LanguageDirective(spoken, output, false));
    }

    [Theory]
    [InlineData("BN", "en", true, "The question above is in Bengali. Answer in Bengali, not English.")]
    [InlineData("bn", "EN", false, "The question above is in Bengali, but answer in English, the language chosen for answers.")]
    [InlineData("en", "custom", true, "The question above is in English. Answer in English, not custom.")]
    [InlineData("en", "custom", false, "The question above is in English, but answer in custom, the language chosen for answers.")]
    public void QuestionFollowingAndExplicitAnswerLanguageKeepTheirExactDirectives(string spoken, string output, bool followsQuestion, string expected) =>
        Assert.Equal(expected, SpokenText.LanguageDirective(spoken, output, followsQuestion));
}
