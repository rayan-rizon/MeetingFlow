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

    /// <summary>Windows chips use the same delivery decision as macOS: a control that has
    /// nothing to add keeps the answer with the shared one-line note, and commentary about
    /// the prompt never reaches the answer card.</summary>
    [Theory]
    [InlineData("moretechnical", "[[KEEP]]", "keep:not_applicable")]
    [InlineData("clarify", "No question needed.", "keep:no_question_needed")]
    [InlineData("moretechnical", "There is nothing technical here; the previous response was a casual reply.", "keep:commentary")]
    [InlineData("shorter", "Keeping it relaxed this weekend. You?", "deliver")]
    [InlineData("shorter", "I would discuss the tradeoffs and", "reject")]
    public void ChipsShareTheMacDeliveryDecision(string task, string text, string expected)
    {
        var profile = new UserProfile("fixture", "Fixture", "General", "Professional", "Mid-Level", MeetingType.Interview,
            ResponseTone.Balanced, ResponseLength.Detailed, false, false, "", "", "", "", "", "en", null);
        var plan = new FocusedAnswerPlan(false, task, "<previous_response>I'm keeping the weekend relaxed.</previous_response>\nCURRENT TASK:\n",
            "", 384, 0.4, "en", ["What's your plan for this weekend?"], "What's your plan for this weekend?");
        var delivery = MeetingFlowCoreMethods.FinalizeFocusedAnswer(new(text, plan, profile, "What's your plan for this weekend?"),
            "I'm keeping the weekend relaxed.");
        var actual = delivery switch
        {
            FocusedDelivery.Deliver => "deliver",
            FocusedDelivery.Keep keep => "keep:" + keep.reason,
            _ => "reject",
        };
        Assert.Equal(expected, actual);
        if (delivery is FocusedDelivery.Keep kept)
            Assert.EndsWith("kept your answer", MeetingFlowCoreMethods.FocusedKeepNotice(kept.reason));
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
