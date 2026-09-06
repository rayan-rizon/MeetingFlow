using System;
using System.Collections.Generic;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class SystemPromptCacheTests
{
    [Fact]
    public void StoreAndInvalidate_RoundTripsForMatchingPrompt()
    {
        SystemPromptCache.Shared.Invalidate();

        SystemPromptCache.Shared.Store("cached-content-1", "system prompt");

        Assert.Equal("cached-content-1", SystemPromptCache.Shared.GetIfValid("system prompt"));
        Assert.Null(SystemPromptCache.Shared.GetIfValid("different prompt"));

        SystemPromptCache.Shared.Invalidate();
        Assert.Null(SystemPromptCache.Shared.GetIfValid("system prompt"));
    }
}

public sealed class WindowsResponseManagerPromptTests
{
    [Fact]
    public void BuildHistorySectionForPrompt_ExcludesAiTurnsAndSummarizesEarlierHistory()
    {
        var turns = new List<ConversationTurn>();
        for (int index = 1; index <= 14; index++)
        {
            turns.Add(new ConversationTurn
            {
                Timestamp = DateTime.UtcNow.AddMinutes(index),
                Speaker = "interviewer",
                Text = $"Question {index}",
                Category = index % 2 == 0 ? "Technical" : "Behavioral"
            });
        }

        turns.Insert(3, new ConversationTurn
        {
            Timestamp = DateTime.UtcNow.AddMinutes(3.5),
            Speaker = "ai",
            Text = "Synthetic AI answer"
        });

        string history = WindowsResponseManager.BuildHistorySectionForPrompt(turns, "Question 14");

        Assert.Contains("=== Earlier Conversation Summary ===", history);
        Assert.Contains("Question 1", history);
        Assert.DoesNotContain("Synthetic AI answer", history);
        Assert.DoesNotContain("Question 14", history);
    }

    [Theory]
    [InlineData("Well done.", "Acknowledgement")]
    [InlineData("OK with this speed?", "Check-in")]
    [InlineData("Pause and let me know in the comments.", "Instruction")]
    [InlineData("Okay, then we can start from next week.", "Scheduling")]
    [InlineData("We already reduced the latency on the API side.", "Statement")]
    public void DetectIntentLabel_ClassifiesNonQuestionTurns(string text, string expected)
    {
        Assert.Equal(expected, WindowsResponseManager.DetectIntentLabel(text));
    }

    [Fact]
    public void BuildPromptForTesting_UsesBriefReplyCueForSchedulingTurns()
    {
        var profile = UserProfileModel.CreateDefault();
        profile.MeetingType = "Business Meeting";

        string prompt = WindowsResponseManager.BuildPromptForTesting(
            [],
            "Okay, then we can start from next week.",
            "Scheduling",
            profile);

        Assert.Contains("Turn Intent: Scheduling", prompt);
        Assert.Contains("Your brief reply:", prompt);
        Assert.DoesNotContain("Your answer:", prompt);
    }

    [Fact]
    public void BuildPromptForTesting_UsesNaturalReplyCueForStatements()
    {
        var profile = UserProfileModel.CreateDefault();
        profile.MeetingType = "Team Sync / Standup";

        string prompt = WindowsResponseManager.BuildPromptForTesting(
            [],
            "We already shipped the first pass yesterday.",
            "Statement",
            profile);

        Assert.Contains("Turn Intent: Statement", prompt);
        Assert.Contains("Your natural reply:", prompt);
    }
}

public sealed class OverlayTranscriptVisibilityTests
{
    [Fact]
    public void ShouldShowCandidateLiveBubble_HidesCandidateSideWhenOnlyListening()
    {
        Assert.False(OverlayViewModel.ShouldShowCandidateLiveBubble(
            isListening: true,
            hasCandidatePartialTranscript: false,
            isCandidateTranscribing: false,
            isCandidateCloudTranscribing: false,
            isSpeechDetected: false));
    }

    [Fact]
    public void ShouldShowCandidateLiveBubble_DoesNotOpenForSpeechWithoutWords()
    {
        Assert.False(OverlayViewModel.ShouldShowCandidateLiveBubble(
            isListening: true,
            hasCandidatePartialTranscript: false,
            isCandidateTranscribing: false,
            isCandidateCloudTranscribing: false,
            isSpeechDetected: true));
    }

    [Fact]
    public void ShouldShowCandidateLiveBubble_KeepsWordsWhileProcessing()
    {
        Assert.True(OverlayViewModel.ShouldShowCandidateLiveBubble(true, true, true, true, false));
        Assert.False(OverlayViewModel.ShouldShowCandidateLiveBubble(false, true, true, true, true));
    }
}

public sealed class ResponseCacheScopeTests
{
    [Fact]
    public void ScopedEntries_DoNotLeakAcrossResponseProfiles()
    {
        ResponseCache.Shared.Clear();

        try
        {
            ResponseCache.Shared.Put(
                "Tell me about yourself",
                new CachedResponse { Text = "profile-a" },
                "tone:balanced|intent:Question");

            Assert.Equal("profile-a", ResponseCache.Shared.Get("Tell me about yourself", "tone:balanced|intent:Question")?.Text);
            Assert.Null(ResponseCache.Shared.Get("Tell me about yourself", "tone:formal|intent:Question"));
        }
        finally
        {
            ResponseCache.Shared.Clear();
        }
    }
}

public sealed class WindowsSpeechPipelineRescueTests
{
    [Fact]
    public void SystemAudioThresholds_HaveNoSuppressionDeadZone()
    {
        Assert.True(AppConfig.SystemAudioVadThreshold <= AppConfig.SystemAudioEnergyThreshold);
    }

    [Fact]
    public void CloudFinalGate_AcceptsShortAcknowledgement()
    {
        Assert.True(WindowsSpeechPipeline.ShouldRequestCloudTranscription(
            AppConfig.AudioChunkDuration,
            0.02f,
            isFinal: true));
        Assert.False(WindowsSpeechPipeline.ShouldRequestCloudTranscription(
            AppConfig.AudioChunkDuration,
            0.02f,
            isFinal: false));
    }

    [Fact]
    public void ShouldUseCloudRescue_ForEmptyLocalResult()
    {
        string? reason = WindowsSpeechPipeline.ShouldUseCloudRescue(new WindowsSpeechPipeline.CloudRescueContext(
            SpeakerLabel.Candidate,
            "",
            0.1f,
            "en",
            1.5,
            0.02f,
            systemAudioEnabled: false,
            recentSystemActivity: false));

        Assert.Equal("empty_local_result", reason);
    }

    [Fact]
    public void ShouldUseCloudRescue_ForRomanizedNonLatinTranscript()
    {
        string? reason = WindowsSpeechPipeline.ShouldUseCloudRescue(new WindowsSpeechPipeline.CloudRescueContext(
            SpeakerLabel.Interviewer,
            "ami bangla te bolchi",
            0.91f,
            "bn",
            1.8,
            0.03f,
            systemAudioEnabled: false,
            recentSystemActivity: false));

        Assert.Equal("romanized_non_latin", reason);
    }

    [Fact]
    public void ShouldUseCloudRescue_ForTechnicalLowConfidenceTranscript()
    {
        string? reason = WindowsSpeechPipeline.ShouldUseCloudRescue(new WindowsSpeechPipeline.CloudRescueContext(
            SpeakerLabel.Interviewer,
            "The API gateway reduced latency in our kubernetes deployment",
            0.70f,
            "en",
            2.2,
            0.03f,
            systemAudioEnabled: false,
            recentSystemActivity: false));

        Assert.Equal("technical_terms", reason);
    }

    [Fact]
    public void IsMicDominantForSpeakerPriority_UsesAbsoluteAndRelativeStrength()
    {
        Assert.False(WindowsSpeechPipeline.IsMicDominantForSpeakerPriority(
            micEnergy: 0.006f,
            systemAudioLevel: 0.020f));

        Assert.True(WindowsSpeechPipeline.IsMicDominantForSpeakerPriority(
            micEnergy: 0.021f,
            systemAudioLevel: 0.040f));

        Assert.True(WindowsSpeechPipeline.IsMicDominantForSpeakerPriority(
            micEnergy: 0.018f,
            systemAudioLevel: 0.010f));
    }

    [Fact]
    public void IsMicClearlyDominantForAttribution_RequiresSpeechLevelAndSourceDominance()
    {
        Assert.False(WindowsSpeechPipeline.IsMicClearlyDominantForAttribution(
            micEnergy: 0.018f,
            systemAudioLevel: 0.010f));

        Assert.False(WindowsSpeechPipeline.IsMicClearlyDominantForAttribution(
            micEnergy: 0.030f,
            systemAudioLevel: 0.028f));

        Assert.True(WindowsSpeechPipeline.IsMicClearlyDominantForAttribution(
            micEnergy: 0.050f,
            systemAudioLevel: 0.015f));
    }

    [Fact]
    public void ShouldDropMicrophoneChunkDuringSystemSpeech_DropsOnlyFreshBleedThrough()
    {
        Assert.True(WindowsSpeechPipeline.ShouldDropMicrophoneChunkDuringSystemSpeech(new WindowsSpeechPipeline.MicrophoneSuppressionContext(
            micEnergy: 0.006f,
            systemAudioLevel: 0.020f,
            systemAudioEnabled: true,
            systemSpeechActive: true,
            micHasSpeechInProgress: false)));

        Assert.False(WindowsSpeechPipeline.ShouldDropMicrophoneChunkDuringSystemSpeech(new WindowsSpeechPipeline.MicrophoneSuppressionContext(
            micEnergy: 0.006f,
            systemAudioLevel: 0.020f,
            systemAudioEnabled: true,
            systemSpeechActive: true,
            micHasSpeechInProgress: true)));

        Assert.False(WindowsSpeechPipeline.ShouldDropMicrophoneChunkDuringSystemSpeech(new WindowsSpeechPipeline.MicrophoneSuppressionContext(
            micEnergy: 0.021f,
            systemAudioLevel: 0.040f,
            systemAudioEnabled: true,
            systemSpeechActive: true,
            micHasSpeechInProgress: false)));
    }
}

public sealed class WindowsSilenceSuggestionTests
{
    [Fact]
    public void PredictSilence_ReturnsEmptyUntilCandidateHasSpoken()
    {
        var history = new List<ConversationTurn>
        {
            new() { Speaker = "interviewer", Text = "We'll practice 10 sentences together." },
            new() { Speaker = "interviewer", Text = "That is also a wonderful way to practice." }
        };

        var suggestions = FollowUpPredictor.Shared.PredictSilence(
            history,
            role: "Software Engineer",
            meetingType: "Interview");

        Assert.Empty(suggestions);
    }

    [Fact]
    public void PredictSilence_ForInterviewReturnsQuestionsOnly()
    {
        var history = new List<ConversationTurn>
        {
            new() { Speaker = "interviewer", Text = "Tell me about a time you improved a process." },
            new() { Speaker = "candidate", Text = "I usually start by mapping the workflow and the main friction points first." }
        };

        var suggestions = FollowUpPredictor.Shared.PredictSilence(
            history,
            role: "Software Engineer",
            meetingType: "Interview");

        Assert.NotEmpty(suggestions);
        Assert.All(suggestions, item => Assert.Equal(FollowUpPredictor.SilenceSuggestionKind.Question, item.Kind));
    }

    [Fact]
    public void PredictSilence_ForTrainingCanReturnReplyOrClarification()
    {
        var history = new List<ConversationTurn>
        {
            new() { Speaker = "candidate", Text = "I think practicing aloud helps with confidence and recall." },
            new() { Speaker = "interviewer", Text = "That makes sense. Which part of the exercise feels most useful right now?" }
        };

        var suggestions = FollowUpPredictor.Shared.PredictSilence(
            history,
            role: "Language Learner",
            meetingType: "Training / Workshop");

        Assert.NotEmpty(suggestions);
        Assert.Contains(suggestions, item =>
            item.Kind == FollowUpPredictor.SilenceSuggestionKind.Reply ||
            item.Kind == FollowUpPredictor.SilenceSuggestionKind.Clarification);
    }
}
