using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class AnswerQualityGateParityTests
{
    [Theory]
    [InlineData("He said \"ship it. Then we did.", true)]
    [InlineData("He said “ship it. Then we did.", true)]
    [InlineData("I would notesennett before continuing.", true)]
    [InlineData("He said \"ship it\" and we did.", false)]
    [InlineData("He said “ship it” and we did.", false)]
    [InlineData("Plan:\n- First step", false)]
    public void DeliveryRejectsBrokenTextJustAsMacDoes(string answer, bool broken) =>
        Assert.Equal(broken, ResponseQualityValidator.HasTextIntegrityIssues(answer));

    [Fact]
    public void OffTopicGuardCountsWordsAcrossLineBreaks()
    {
        const string answer = "Let\nme\nthink\nabout\na\nuseful\nway\nof\nexplaining\nmy\noverall\napproach\nwith\nseveral\nconcrete\nsteps";
        Assert.False(ResponseQualityValidator.IsLikelyGenericOffTopic(
            answer, "How would you migrate the billing database without downtime?", "en"));
    }

}
