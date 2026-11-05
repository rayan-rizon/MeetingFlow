using System.Text.Json;
using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class SharedAnswerContractTests
{
    [Fact]
    public void SharedFocusedValidationFixtures()
    {
        using var doc = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "focused-answer-contract.json")));
        var profile = new UserProfile("fixture", "Fixture", "General", "Professional", "Mid-Level", MeetingType.BusinessMeeting,
            ResponseTone.Balanced, ResponseLength.Detailed, false, false, "", "", "", "", "", "en", null);
        foreach (var sample in doc.RootElement.EnumerateArray())
        {
            string language = sample.TryGetProperty("language", out var value) ? value.GetString()! : "en";
            var plan = new FocusedAnswerPlan(false, sample.GetProperty("task").GetString()!, "", "", 384, 0.4, language,
                ["Mina: I will send the proposal on Friday."], "Price is $199.");
            Assert.Equal(sample.GetProperty("valid").GetBoolean(), MeetingFlowCoreMethods.FocusedAnswerIsValid(
                new(sample.GetProperty("text").GetString()!, plan, profile, "What next?")));
        }
    }

    [Theory]
    [InlineData(false, "The question above is in Bengali, but answer in English, the language chosen for answers.")]
    [InlineData(true, "The question above is in Bengali. Answer in Bengali, not English.")]
    public void FixedAndAutomaticLanguageUseTheSharedRule(bool follows, string expected) =>
        Assert.Equal(expected, MeetingFlowCoreMethods.AnswerLanguageDirective(new("bn", "en", follows)));

    [Theory]
    [InlineData("Client / Support Call", "SalesCall")]
    [InlineData("Presentation / Workshop", "Presentation")]
    [InlineData("Brainstorming / Ideation", "Brainstorming")]
    [InlineData("Business Meeting", "BusinessMeeting")]
    [InlineData("Casual Conversation", "Casual")]
    [InlineData("Interview", "Interview")]
    [InlineData("General", "Unknown")]
    public void DesktopMeetingLabelsReachTheirActualPromptMode(string label, string expected) =>
        Assert.Equal(expected, MeetingFlow.WinUI.Services.CoreMappings.ParseMeetingType(label).ToString());
}
