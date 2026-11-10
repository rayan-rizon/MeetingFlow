using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class AnswerPreferenceSettingsTests
{
    private static UserProfile Profile(AnswerPreferences? preferences) => new(
        "fixture", "Fixture", "General", "Professional", "Mid-Level", MeetingType.BusinessMeeting,
        ResponseTone.Balanced, ResponseLength.Detailed, false, false, "", "", "", "", "", "en", preferences);

    [Fact]
    public void PreferencesDriveTheSharedPromptAndPreview()
    {
        var profile = Profile(new("Talking points", "Polished", "Current question", "Ask me first"));
        using var context = new ContextManager();
        var system = context.BuildSystemInstruction(profile);
        Assert.Contains("talking points", system);
        // "Ask me first" was retired: missing details are always fill-in cues.
        Assert.DoesNotContain("**Your input needed**", system);
        Assert.Contains("put a cue only where the missing fact goes", system);
        Assert.DoesNotContain("«your situation»", system);
        Assert.DoesNotContain("Write in flowing prose", system);
        var preview = MeetingFlowCoreMethods.AnswerPreferencePreview(profile);
        Assert.StartsWith("• ", preview.answer);
        Assert.Contains("Earlier conversation and pinned turns excluded", preview.details);
        Assert.StartsWith("Missing past example:", preview.missingExample);
    }

    [Fact]
    public void LegacyProfilesRetainConversationAndEditableCues()
    {
        var preview = MeetingFlowCoreMethods.AnswerPreferencePreview(Profile(null));
        Assert.Equal("The launch checklist is done. Testing is next. I will share an update after testing. The update will cover the test results.", preview.answer);
        Assert.Contains("Earlier conversation and pinned turns included", preview.details);
        Assert.Contains("«your project»", preview.missingExample);
        Assert.DoesNotContain("«your actions»", preview.missingExample);
    }
    [Fact]
    public void PersistedPreferencesUseTheSameNestedWireShapeAsMac()
    {
        var profile = new MeetingFlow.WinUI.Services.UserProfileModel { AnswerFormat = "Talking points", AnswerDelivery = "Polished", AnswerContextScope = "Current question", AnswerMissingDetails = "Ask me first" };
        var options = new System.Text.Json.JsonSerializerOptions { PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.CamelCase };
        var json = System.Text.Json.JsonSerializer.Serialize(profile, options);
        using var document = System.Text.Json.JsonDocument.Parse(json);
        var preferences = document.RootElement.GetProperty("answerPreferences");
        Assert.Equal("Talking points", preferences.GetProperty("format").GetString());
        Assert.Equal("Polished", preferences.GetProperty("delivery").GetString());
        Assert.Equal("Current question", preferences.GetProperty("contextScope").GetString());
        Assert.Equal("Ask me first", preferences.GetProperty("missingDetails").GetString());
        Assert.False(document.RootElement.TryGetProperty("answerFormat", out _));
        var restored = System.Text.Json.JsonSerializer.Deserialize<MeetingFlow.WinUI.Services.UserProfileModel>(json, options)!;
        Assert.Equal("Ask me first", restored.AnswerMissingDetails);
        var legacy = System.Text.Json.JsonSerializer.Deserialize<MeetingFlow.WinUI.Services.UserProfileModel>("{}", options)!;
        Assert.Equal("Full answer", legacy.AnswerFormat);
    }

}
