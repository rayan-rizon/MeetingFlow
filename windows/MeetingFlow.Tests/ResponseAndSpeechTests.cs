using System;
using System.Collections.Generic;
using MeetingFlow.Windows.Services;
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
}

public sealed class WindowsSpeechPipelineRescueTests
{
    [Fact]
    public void ShouldUseCloudRescue_ForEmptyLocalResult()
    {
        string? reason = WindowsSpeechPipeline.ShouldUseCloudRescue(
            SpeakerLabel.Candidate,
            "",
            0.1f,
            "en",
            1.5,
            0.02f,
            systemAudioEnabled: false,
            recentSystemActivity: false);

        Assert.Equal("empty_local_result", reason);
    }

    [Fact]
    public void ShouldUseCloudRescue_ForRomanizedNonLatinTranscript()
    {
        string? reason = WindowsSpeechPipeline.ShouldUseCloudRescue(
            SpeakerLabel.Interviewer,
            "ami bangla te bolchi",
            0.91f,
            "bn",
            1.8,
            0.03f,
            systemAudioEnabled: false,
            recentSystemActivity: false);

        Assert.Equal("romanized_non_latin", reason);
    }

    [Fact]
    public void ShouldUseCloudRescue_ForTechnicalLowConfidenceTranscript()
    {
        string? reason = WindowsSpeechPipeline.ShouldUseCloudRescue(
            SpeakerLabel.Interviewer,
            "The API gateway reduced latency in our kubernetes deployment",
            0.70f,
            "en",
            2.2,
            0.03f,
            systemAudioEnabled: false,
            recentSystemActivity: false);

        Assert.Equal("technical_terms", reason);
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
