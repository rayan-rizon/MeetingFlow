using System.Linq;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>Answer style simplification, macOS parity (AnswerStyleSimplificationTests.swift).</summary>
public class AnswerStyleSimplificationTests
{
    [Fact]
    public void ToneAndLengthShowLabelsButKeepTheirPersistedValues()
    {
        Assert.Equal(new[] { "Natural", "Balanced", "Formal", "Technical", "Executive" }, MeetingModePolicy.ToneLabels);
        Assert.Equal(new[] { "Short", "Medium", "Long" }, MeetingModePolicy.LengthLabels);
        foreach (var label in MeetingModePolicy.ToneLabels)
            Assert.Equal(label, MeetingModePolicy.ToneLabel(MeetingModePolicy.ToneValue(label)));
        foreach (var label in MeetingModePolicy.LengthLabels)
            Assert.Equal(label, MeetingModePolicy.LengthLabel(MeetingModePolicy.LengthValue(label)));
        Assert.Equal("Friendly & Casual", MeetingModePolicy.ToneValue("Natural"));
        Assert.Equal("Detailed & Thorough", MeetingModePolicy.LengthValue("Medium"));
        Assert.Equal("Medium", MeetingModePolicy.LengthLabel("Detailed")); // legacy short value
    }

    [Fact]
    public void NaturalIsTheOnlyConversationalTone()
    {
        Assert.Equal("Conversational", MeetingModePolicy.DeliveryForTone("Friendly & Casual"));
        foreach (var tone in new[] { "Balanced", "Formal & Professional", "Highly Technical", "Executive/Strategic" })
            Assert.Equal("Follow tone", MeetingModePolicy.DeliveryForTone(tone));
    }

    [Fact]
    public void QuickFactsLeadTheAnswerContextInEveryMode()
    {
        var profile = new UserProfileModel { ExtraContext = "Keep it brief.", QuickFacts = new QuickFactsData { Name = "Amina Rahman", NoticePeriod = "30 days" } };
        foreach (var type in new[] { "Interview", "Business Meeting", "Client / Support Call", "Casual Conversation", "General" })
        {
            profile.MeetingType = type;
            var context = profile.EffectiveExtraContext;
            Assert.Contains("Name: Amina Rahman", context);
            Assert.Contains("Notice period: 30 days", context);
            Assert.True(context.IndexOf("QUICK FACTS ABOUT YOU", System.StringComparison.Ordinal) < context.IndexOf("Keep it brief.", System.StringComparison.Ordinal), type);
        }
        Assert.True(new QuickFactsData().IsEmpty);
        var json = System.Text.Json.JsonSerializer.Serialize(new UserProfileModel());
        Assert.DoesNotContain("QuickFacts", json); // absent from sync until filled
    }

    [Fact]
    public void FillInCuesMatchMac()
    {
        Assert.Equal(new[] { "your name", "your notice period" },
            uniffi.meeting_flow_core.MeetingFlowCoreMethods.FillInCues(new() { "I'm «your name».", "Notice is «your notice period»; I'm «your name»." }));
    }

    /// <summary>A drafted interview answer marks what it assumed inside «…». Those clauses
    /// are not blanks to fill in, so the report leaves them out; the labels stay.</summary>
    [Fact]
    public void FillInCuesLeaveDraftedAssumptionsOut()
    {
        Assert.Equal(new[] { "your notice period" },
            uniffi.meeting_flow_core.MeetingFlowCoreMethods.FillInCues(new() {
                "A teammate and I disagreed about «whether to release the change all at once or in steps». I «suggested we try it with a small group first».",
                "My notice is «your notice period»." }));
    }
}
