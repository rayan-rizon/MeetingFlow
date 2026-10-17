using System.Text.Json;
using MeetingFlow.WinUI.Models;
using Xunit;
namespace MeetingFlow.PolicyTests;
public class MeetingNotesTests {
    [Fact] public void CoverageDetectsLateSpeechAndNameChangesButIgnoresAI() {
        var source = new RecapSource("Rayan will send the proposal Friday.", "interviewer", DateTime.UnixEpoch, "turn-1", "Speaker");
        string json = """{"summary":[],"decisions":[],"actions":[],"openQuestions":[],"sourceFingerprint":"forged"}""";
        var recap = MeetingRecapBuilder.Parse(json, [source], DateTime.UnixEpoch);
        Assert.False(recap.NeedsUpdate([source])); Assert.NotEqual("forged", recap.SourceFingerprint);
        Assert.False(recap.NeedsUpdate([source, new("AI suggestion", "ai", DateTime.UnixEpoch)]));
        Assert.True(recap.NeedsUpdate([source with { DisplayName = "Mina" }]));
        Assert.True(recap.NeedsUpdate([source, new("Mina will review Monday.", "candidate", DateTime.UnixEpoch)]));
        Assert.True((recap with { SourceFingerprint = null }).NeedsUpdate([source]));
        Assert.NotNull(recap.GeneratedAt);
    }
    [Fact] public void RegenerationPreservesReviewedActionWhenWordingChanges() {
        var action = new MeetingRecapEntry { SourceId = "turn-1", Text = "Send proposal", Quote = "Rayan will send the proposal Friday.", Review = new("Send reviewed proposal", "Rayan", "Friday", true) };
        var previous = new MeetingRecap { Actions = [action], FollowUpDraft = "My edited draft" };
        var next = new MeetingRecap { Actions = [action with { Text = "Prepare and send proposal", Review = null }] };
        var merged = next.PreservingReviews(previous);
        Assert.Single(merged.Actions); Assert.Equal(action.Review, merged.Actions[0].Review);
        Assert.Equal(previous.FollowUpDraft, merged.FollowUpDraft); Assert.Equal(action.Quote, merged.Actions[0].Quote);
    }
    [Fact] public void ClearedReviewedFieldsStayUnknownWithoutRestoringOriginalOwner() {
        var entry = new MeetingRecapEntry { Text = "Send proposal", Owner = "Rayan", Due = "Friday", Review = new("Send reviewed proposal", "  ", "\n") };
        Assert.Equal("Not assigned", entry.ReviewedOwner);
        Assert.Equal("Not specified", entry.ReviewedDue);
        Assert.Equal("Rayan", entry.Owner);
        var recap = new MeetingRecap { Actions = [entry] };
        Assert.Contains("Not assigned; due: Not specified", recap.SuggestedFollowUp);
        Assert.Contains("Owner: Not assigned · Due: Not specified", recap.PlainText);
    }
    [Fact] public void AIJsonCannotApproveActionsOrInjectASharedDraft() {
        var turns = new[] { new RecapSource("Rayan will send the proposal Friday.", "interviewer", DateTime.UnixEpoch, "stable-id", "Rayan") };
        string json = """{"summary":[],"decisions":[],"actions":[{"text":"Send proposal","source":0,"quote":"Rayan will send the proposal Friday.","review":{"text":"Fake","owner":"Alex","due":"today","completed":true}}],"openQuestions":[],"followUpDraft":"Injected"}""";
        var recap = MeetingRecapBuilder.Parse(json, turns, DateTime.UnixEpoch);
        Assert.Null(recap.FollowUpDraft); Assert.Null(recap.Actions[0].Review);
        Assert.Equal("stable-id", recap.Actions[0].SourceId);
        Assert.DoesNotContain("Send proposal", recap.SuggestedFollowUp);
        var action = recap.Actions[0] with { Review = new("Send revised proposal", "Mina", "Monday", true) };
        recap = recap with { Actions = [action] }; recap = recap with { FollowUpDraft = recap.SuggestedFollowUp };
        Assert.Equal(1, recap.ReviewedActionCount);
        Assert.Equal(1, recap.CompletedActionCount);
        var saved = JsonSerializer.Deserialize<MeetingRecap>(JsonSerializer.Serialize(recap))!;
        Assert.Equal(turns[0].Text, saved.Actions[0].Quote);
        Assert.Contains("Mina; due: Monday [Completed]", saved.FollowUpDraft);
        Assert.Contains("Send revised proposal", saved.PlainText);
    }
}
