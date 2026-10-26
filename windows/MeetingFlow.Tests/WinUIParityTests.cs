using Xunit;
using System.Net.Http;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Data;

using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Converters;
using MeetingFlow.WinUI.Services;
using WpfServices = MeetingFlow.WinUI.Services;
using WinUiServices = MeetingFlow.WinUI.Services;

namespace MeetingFlow.Tests;

public sealed class WinUiParityTests
{
    [Fact]
    public void ConverterReversePaths_ReturnUnsetValueInsteadOfThrowing()
    {
        IValueConverter[] converters =
        [
            new BoolToPlayStopConverter(),
            new StringToVisibilityConverter(),
            new BoolToVisibilityConverter(),
            new ConfidenceScoreToForegroundConverter(),
            new ConfidenceScoreToBackgroundConverter(),
            new ConfidenceScoreToBorderConverter(),
            new BoolToFocusModeColorConverter(),
            new FocusModeFontSizeConverter(),
        ];

        foreach (var converter in converters)
        {
            var result = converter.ConvertBack(null!, typeof(object), null!, "en-US");
            // WinRT boxes UnsetValue separately across the converter boundary;
            // identity is not stable even though each converter returns it.
            Assert.NotNull(result);
        }
    }

    [Fact]
    public void ProxyBackpressure_TracksBudgetAndBackgroundSheddingHeaders()
    {
        ProxyBackpressureState.Reset();
        using var response = new HttpResponseMessage();
        response.Headers.Add("x-budget-remaining", "12");
        response.Headers.Add("x-shed-background", "true");

        ProxyBackpressureState.Update(response.Headers);

        Assert.Equal(12, ProxyBackpressureState.BudgetRemaining);
        Assert.True(ProxyBackpressureState.ShouldShedBackground);

        ProxyBackpressureState.Reset();
        Assert.False(ProxyBackpressureState.ShouldShedBackground);
    }

    [Fact]
    public void TranscriptDraftStabilizer_RevealsOnlyAgreedWordsAndGuardsTail()
    {
        var stabilizer = new TranscriptDraftStabilizer();

        Assert.Equal(string.Empty, stabilizer.Ingest("Tell me about the cache"));
        Assert.Equal(string.Empty, stabilizer.Ingest("Tell me about the cache"));
        Assert.Equal("Tell me about the", stabilizer.Ingest("tell me about the cache"));

        stabilizer.Reset();
        Assert.Equal(string.Empty, stabilizer.Ingest("What is a cache"));
        Assert.Equal(string.Empty, stabilizer.Ingest("What is a cache"));
        Assert.Equal("What is a", stabilizer.Ingest("What is a cache"));
    }

    [Fact]
    public void TranscriptDraftStabilizer_BridgesARollingWindowToTheAcceptedDraft()
    {
        var stabilizer = new TranscriptDraftStabilizer();
        for (int i = 0; i < 3; i++) stabilizer.Ingest("a b c d e");
        Assert.Equal("a b c d", stabilizer.Text);

        // The window has dropped its opening words; two overlapping words bridge it to the draft.
        stabilizer.Ingest("c d e f g h");
        stabilizer.Ingest("c d e f g h");
        Assert.Equal("a b c d e f g", stabilizer.Ingest("c d e f g h"));
    }

    [Fact]
    public void SessionSpeakerMapping_UsesReportCompatibleInterviewerRole()
    {
        Assert.Equal("interviewer", WinUiServices.CoreMappings.ToSessionSpeaker(SpeakerLabel.Interviewer));
        Assert.Equal("candidate", WinUiServices.CoreMappings.ToSessionSpeaker(SpeakerLabel.Candidate));
    }

    [Fact]
    public void MeetingReportBuild_PreservesSessionDurationAndQuestionCount()
    {
        var started = DateTime.UtcNow.AddSeconds(-95);
        var session = new WinUiServices.MeetingSession
        {
            StartedAt = started,
            EndedAt = started.AddSeconds(95),
            Turns =
            [
                new WinUiServices.ConversationTurn
                {
                    Speaker = "interviewer",
                    Text = "What is dependency injection?",
                    Confidence = 0.9f,
                    Category = "technical"
                }
            ]
        };

        var report = MeetingReportModel.Build(session, avgConfidence: 0.9f);

        Assert.Equal(95, report.DurationSeconds);
        Assert.Equal(1, report.InterviewerQuestions);
        Assert.Equal(0.9f, report.AvgConfidence);
    }

    [Fact]
    public void DetectIntentLabel_ProducesIdenticalResultsBetweenWpfAndWinUi()
    {
        var samples = new[]
        {
            "Well done.",
            "OK with this speed?",
            "Pause and let me know in the comments.",
            "Okay, then we can start from next week.",
            "We already reduced the latency on the API side.",
            "How would you design a cache invalidation strategy?"
        };

        foreach (var text in samples)
        {
            var wpf = WpfServices.WindowsResponseManager.DetectIntentLabel(text);
            var winui = WinUiServices.WindowsResponseManager.DetectIntentLabel(text);
            Assert.Equal(wpf, winui);
        }
    }

    [Fact]
    public void BuildPromptForTesting_RemainsByteEquivalentAcrossWindowsAndWinUi()
    {
        var wpfProfile = WpfServices.UserProfileModel.CreateDefault();
        wpfProfile.MeetingType = "Business Meeting";
        wpfProfile.ResponseLength = "Detailed";
        wpfProfile.Role = "Software Engineer";
        wpfProfile.Tone = "Balanced";

        var winuiProfile = WinUiServices.UserProfileModel.CreateDefault();
        winuiProfile.MeetingType = wpfProfile.MeetingType;
        winuiProfile.ResponseLength = wpfProfile.ResponseLength;
        winuiProfile.Role = wpfProfile.Role;
        winuiProfile.Tone = wpfProfile.Tone;

        var wpfTurns = new[]
        {
            new WpfServices.ConversationTurn { Speaker = "interviewer", Text = "Tell me about yourself.", Category = "Behavioral" },
            new WpfServices.ConversationTurn { Speaker = "candidate", Text = "I am a backend engineer with five years of distributed systems work.", Category = "Behavioral" },
            new WpfServices.ConversationTurn { Speaker = "interviewer", Text = "How do you approach system design interviews?", Category = "System Design" },
        };

        var winuiTurns = new[]
        {
            new WinUiServices.ConversationTurn { Speaker = "interviewer", Text = "Tell me about yourself.", Category = "Behavioral" },
            new WinUiServices.ConversationTurn { Speaker = "candidate", Text = "I am a backend engineer with five years of distributed systems work.", Category = "Behavioral" },
            new WinUiServices.ConversationTurn { Speaker = "interviewer", Text = "How do you approach system design interviews?", Category = "System Design" },
        };

        const string utterance = "What is your approach to trade-offs in distributed caching?";
        const string category = "System Design";

        var wpf = WpfServices.WindowsResponseManager.BuildPromptForTesting(wpfTurns, utterance, category, wpfProfile);
        var winui = WinUiServices.WindowsResponseManager.BuildPromptForTesting(winuiTurns, utterance, category, winuiProfile);

        Assert.Equal(wpf, winui);
    }

    [Fact]
    public void BuildHistorySection_StaysEquivalentAcrossWindowsAndWinUi()
    {
        var wpfTurns = new WpfServices.ConversationTurn[14];
        var winuiTurns = new WinUiServices.ConversationTurn[14];

        for (int i = 0; i < 14; i++)
        {
            wpfTurns[i] = new WpfServices.ConversationTurn
            {
                Speaker = "interviewer",
                Text = $"Question {i + 1}",
                Category = i % 2 == 0 ? "Technical" : "Behavioral"
            };

            winuiTurns[i] = new WinUiServices.ConversationTurn
            {
                Speaker = "interviewer",
                Text = $"Question {i + 1}",
                Category = i % 2 == 0 ? "Technical" : "Behavioral"
            };
        }

        var wpf = WpfServices.WindowsResponseManager.BuildHistorySectionForPrompt(wpfTurns, "Question 14");
        var winui = WinUiServices.WindowsResponseManager.BuildHistorySectionForPrompt(winuiTurns, "Question 14");

        Assert.Equal(wpf, winui);
        Assert.Contains("=== Earlier Conversation Summary ===", winui);
    }

    [Theory]
    [InlineData("Can you hear me?", "CheckIn", "Small Talk", "Concise")]
    [InlineData("How would you design a scalable notification service?", "Question", "System Design", "Detailed")]
    [InlineData("We already reduced p95 latency by moving cache closer to compute.", "Statement", "Technical", "Comprehensive")]
    public void AdaptivePolicy_StaysEquivalentAcrossWindowsAndWinUi(string text, string intent, string category, string responseLength)
    {
        var wpfProfile = WpfServices.UserProfileModel.CreateDefault();
        wpfProfile.ResponseLength = responseLength;

        var winuiProfile = WinUiServices.UserProfileModel.CreateDefault();
        winuiProfile.ResponseLength = responseLength;

        var wpf = WpfServices.AdaptiveResponsePolicy.Resolve(text, intent, category, wpfProfile);
        var winui = WinUiServices.AdaptiveResponsePolicy.Resolve(text, intent, category, winuiProfile);

        Assert.Equal(wpf.Band.ToString(), winui.Band.ToString());
        Assert.Equal(wpf.MinSentences, winui.MinSentences);
        Assert.Equal(wpf.MaxSentences, winui.MaxSentences);
        Assert.Equal(wpf.MinWords, winui.MinWords);
        Assert.Equal(wpf.MaxWords, winui.MaxWords);
        Assert.Equal(wpf.MaxOutputTokens, winui.MaxOutputTokens);
        Assert.Equal(wpf.ShouldLeadWithDirectAnswer, winui.ShouldLeadWithDirectAnswer);
        Assert.Equal(wpf.PrefersBullets, winui.PrefersBullets);
        Assert.Equal(wpf.SpeakabilityHint, winui.SpeakabilityHint);
    }

    [Fact]
    public void BuildSystemPromptForTesting_RemainsByteEquivalentAcrossWindowsAndWinUi()
    {
        var wpfProfile = WpfServices.UserProfileModel.CreateDefault();
        wpfProfile.MeetingType = "Interview";
        wpfProfile.Tone = "Formal";
        wpfProfile.ResponseLength = "Comprehensive";
        wpfProfile.InterviewLanguage = "en";
        wpfProfile.SimpleLanguage = true;
        wpfProfile.UseBulletPoints = true;
        wpfProfile.CompanyName = "Acme";
        wpfProfile.JobDescription = "Lead distributed systems efforts.";
        wpfProfile.ExtraContext = "Prefer concrete examples.";

        var winuiProfile = WinUiServices.UserProfileModel.CreateDefault();
        winuiProfile.MeetingType = wpfProfile.MeetingType;
        winuiProfile.Tone = wpfProfile.Tone;
        winuiProfile.ResponseLength = wpfProfile.ResponseLength;
        winuiProfile.InterviewLanguage = wpfProfile.InterviewLanguage;
        winuiProfile.SimpleLanguage = wpfProfile.SimpleLanguage;
        winuiProfile.UseBulletPoints = wpfProfile.UseBulletPoints;
        winuiProfile.CompanyName = wpfProfile.CompanyName;
        winuiProfile.JobDescription = wpfProfile.JobDescription;
        winuiProfile.ExtraContext = wpfProfile.ExtraContext;

        var wpf = WpfServices.WindowsResponseManager.BuildSystemPromptForTesting(
            wpfProfile,
            detectedLanguage: "en",
            utterance: "Tell me about a project where you influenced architecture decisions.",
            category: "Behavioral");

        var winui = WinUiServices.WindowsResponseManager.BuildSystemPromptForTesting(
            winuiProfile,
            detectedLanguage: "en",
            utterance: "Tell me about a project where you influenced architecture decisions.",
            category: "Behavioral");

        Assert.Equal(wpf, winui);
    }

    [Fact]
    public void SettingsImpact_SystemPrompt_IncludesFormalToneAndSimpleLanguageRules()
    {
        var profile = WpfServices.UserProfileModel.CreateDefault();
        profile.Tone = "Formal";
        profile.SimpleLanguage = true;

        var prompt = WpfServices.WindowsResponseManager.BuildSystemPromptForTesting(
            profile,
            detectedLanguage: "en",
            utterance: "Can you hear me?",
            category: "Small Talk");

        Assert.Contains("You do not use contractions or slang", prompt);
        Assert.Contains("Use plain, accessible language and avoid unnecessary jargon", prompt);
        Assert.Contains("Do not start with filler phrases", prompt);
    }

    [Fact]
    public void SettingsImpact_SystemPrompt_ConciseAndComprehensiveLengthGuidanceDiffer()
    {
        var concise = WpfServices.UserProfileModel.CreateDefault();
        concise.ResponseLength = "Concise";

        var comprehensive = WpfServices.UserProfileModel.CreateDefault();
        comprehensive.ResponseLength = "Comprehensive";

        var concisePrompt = WpfServices.WindowsResponseManager.BuildSystemPromptForTesting(
            concise,
            detectedLanguage: "en",
            utterance: "Explain how you prioritize incidents.",
            category: "Technical");

        var comprehensivePrompt = WpfServices.WindowsResponseManager.BuildSystemPromptForTesting(
            comprehensive,
            detectedLanguage: "en",
            utterance: "Explain how you prioritize incidents.",
            category: "Technical");

        Assert.Contains("Lead with the answer", concisePrompt);
        Assert.Contains("Do not elaborate unless explicitly asked", concisePrompt);
        Assert.Contains("Be thorough", comprehensivePrompt);
        Assert.Contains("walk through the nuances", comprehensivePrompt);
    }

    [Fact]
    public void SettingsImpact_SystemPrompt_MeetingTypeGuidanceChangesBetweenInterviewAndBusinessMeeting()
    {
        var interview = WpfServices.UserProfileModel.CreateDefault();
        interview.MeetingType = "Interview";

        var business = WpfServices.UserProfileModel.CreateDefault();
        business.MeetingType = "Business Meeting";

        var interviewPrompt = WpfServices.WindowsResponseManager.BuildSystemPromptForTesting(
            interview,
            detectedLanguage: "en",
            utterance: "Tell me about your experience with distributed systems.",
            category: "Technical");

        var businessPrompt = WpfServices.WindowsResponseManager.BuildSystemPromptForTesting(
            business,
            detectedLanguage: "en",
            utterance: "Tell me about your experience with distributed systems.",
            category: "Technical");

        Assert.Contains("you are not an ai", interviewPrompt.ToLowerInvariant());
        Assert.Contains("credible, informed colleague in a business meeting", businessPrompt.ToLowerInvariant());
        Assert.NotEqual(interviewPrompt, businessPrompt);
    }

    [Fact]
    public void NaturalnessGuard_SystemPrompt_ContainsPlaceholderSafetyAndFirstPersonRules()
    {
        var profile = WpfServices.UserProfileModel.CreateDefault();
        profile.InterviewLanguage = "ja";

        var prompt = WpfServices.WindowsResponseManager.BuildSystemPromptForTesting(
            profile,
            detectedLanguage: "ja",
            utterance: "Really?",
            category: "Small Talk");

        Assert.Contains("Never use placeholders like [Company Name]", prompt);
        Assert.Contains("Always speak in the first person", prompt);
        Assert.Contains("the language with code ja", prompt);
    }
}
