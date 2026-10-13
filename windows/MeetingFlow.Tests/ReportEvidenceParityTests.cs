using System;
using System.Collections.Generic;
using System.Text;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class ReportEvidenceParityTests
{
    [Fact]
    public void ReportsRecognizeTheDisplayCategoriesStoredByTheLivePipeline()
    {
        var session = new MeetingSession { Turns = new()
        {
            new() { Speaker = "interviewer", Text = "Describe a payment design?", Category = "Technical" },
            new() { Speaker = "interviewer", Text = "What would you do?", Category = "Situational" },
        }};
        var report = MeetingReportModel.Build(session);
        Assert.Equal("Technical", report.QuestionsAsked[0].Category);
        Assert.Equal("Situational", report.QuestionsAsked[1].Category);
        Assert.DoesNotContain(report.SortedCategories, category => category.DisplayName == "General");
    }
    [Fact]
    public void CaptureRemainsAvailableAcrossPauseAndResumeButNotAfterStop()
    {
        var active = false;
        foreach (var transition in new[] { SessionEventType.Started, SessionEventType.Paused, SessionEventType.Resumed, SessionEventType.Cleared })
        {
            active = CaptureLifecyclePolicy.IsMeetingActive(active, transition);
            Assert.True(active);
        }
        Assert.False(CaptureLifecyclePolicy.IsMeetingActive(active, SessionEventType.Stopped));
        Assert.False(CaptureLifecyclePolicy.IsMeetingActive(false, SessionEventType.Cleared));
    }
    [Fact]
    public void WordShareCountsCapturedHumanWordsRatherThanTurnCountsOrAiText()
    {
        var now = DateTime.UtcNow;
        var session = new MeetingSession { StartedAt = now, EndedAt = now.AddMinutes(1), Turns = new()
        {
            new() { Speaker = "interviewer", Text = "First question", Timestamp = now, AiResponse = "AI words are excluded" },
            new() { Speaker = "candidate", Text = "one two three four five six", Timestamp = now.AddSeconds(2) },
            new() { Speaker = "ai", Text = "Do not count this generated answer" },
            new() { Speaker = "interviewer", Text = "Second question", Timestamp = now.AddSeconds(10) }
        }};
        var report = MeetingReportModel.Build(session);
        Assert.Equal(6, report.CandidateWordTotal);
        Assert.Equal(4, report.SpeakerWordTotal);
        Assert.Equal(.6, report.CandidateTalkFraction);
        Assert.False(report.HasPaceAssessment); // Insufficient evidence for pace advice.
    }

    [Fact]
    public void RepliesStopAtNextQuestionAndAiAssistIsDistinctFromRecordedSpeech()
    {
        var now = DateTime.UtcNow;
        var session = new MeetingSession { StartedAt = now, EndedAt = now.AddMinutes(2), Turns = new()
        {
            new() { Speaker = "interviewer", Text = "First literal question?", Timestamp = now, AiResponse = "authoritative AI answer" },
            new() { Speaker = "candidate", Text = "one two", Timestamp = now.AddSeconds(1) },
            new() { Speaker = "candidate", Text = "three four five", Timestamp = now.AddSeconds(2) },
            new() { Speaker = "interviewer", Text = "Second literal question?", Timestamp = now.AddSeconds(30), AiResponse = "assist only" },
            new() { Speaker = "interviewer", Text = "Third literal question?", Timestamp = now.AddSeconds(45) }
        }};
        var report = MeetingReportModel.Build(session);
        Assert.Equal(3, report.QuestionsAsked.Count);
        Assert.Equal(5, report.QuestionsAsked[0].AnswerWordCount);
        Assert.Equal(3, report.QuestionsAsked[0].AiAnswerWordCount);
        Assert.StartsWith("You answered", report.QuestionsAsked[0].Status);
        Assert.StartsWith("AI assist", report.QuestionsAsked[1].Status);
        Assert.Equal("No answer captured", report.QuestionsAsked[2].Status);
        Assert.Equal("0:30", report.QuestionsAsked[1].TimeText);
    }

    [Fact]
    public void ClipboardAndPdfKeepLiteralEvidenceAndOmitProviderTelemetry()
    {
        var report = new MeetingReportModel
        {
            ProfileName = "Safe fixture", DurationSeconds = 60, InterviewerQuestions = 1,
            QuestionsAsked = new[] { new ReportQuestionModel("Describe duplicate delivery?", "Technical", 20, 0, 12) },
            AvgConfidence = .99f, AvgResponseLatencyMs = 777, EstimatedCost = 9, TotalInputTokens = 12345
        };
        string text = ReportTextFormatter.Build(report);
        string pdf = Encoding.Latin1.GetString(ReportPdfBuilder.Build(report));
        foreach (string content in new[] { text, pdf })
        {
            Assert.Contains("Describe duplicate delivery?", content);
            Assert.Contains("AI assist", content);
            Assert.DoesNotContain("Confidence", content);
            Assert.DoesNotContain("Tokens", content);
            Assert.DoesNotContain("PERFORMANCE", content);
            Assert.DoesNotContain("777", content);
        }
    }

    [Fact]
    public void EmptySpeechDoesNotInventShareOrPace()
    {
        var report = MeetingReportModel.Build(new MeetingSession());
        Assert.Equal(0, report.TotalMeasuredWords);
        Assert.False(report.HasPaceAssessment);
        Assert.Empty(report.QuestionsAsked);
    }

    [Fact]
    public void SurfaceCurveHasStableEndpointsAndMonotonicSoftLanding()
    {
        Assert.Equal(0, OverlayMotionPolicy.SurfaceProgress(0));
        Assert.Equal(1, OverlayMotionPolicy.SurfaceProgress(1));
        double previous = 0;
        for (int step = 1; step <= 100; step++)
        {
            double value = OverlayMotionPolicy.SurfaceProgress(step / 100.0);
            Assert.InRange(value, previous, 1);
            previous = value;
        }
        Assert.InRange(OverlayMotionPolicy.SurfaceProgress(.5), .95, .98);
    }
}
