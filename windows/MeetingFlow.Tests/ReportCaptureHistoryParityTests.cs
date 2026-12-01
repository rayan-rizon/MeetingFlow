using System;
using System.Drawing;
using System.Text;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class ReportCaptureHistoryParityTests
{
    static ReportCaptureHistoryParityTests()
    {
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
    }

    [Fact]
    public void PdfBuilder_UsesWinAnsiEncoding_AndPreservesTypographicPunctuation()
    {
        var report = new MeetingReportModel
        {
            ProfileName = "Alex / Staff: SWE?",
            DurationSeconds = 90,
            AiInsights = "• Lead with the constraint — then the trade-off “every time”.",
        };

        var bytes = ReportPdfBuilder.Build(report);
        var win1252 = Encoding.GetEncoding(1252).GetString(bytes);

        Assert.Contains("/Encoding /WinAnsiEncoding", win1252);
        Assert.Contains("—", win1252);
        Assert.Contains("•", win1252);
        Assert.Contains("“every time”", win1252);
    }

    [Fact]
    public void PdfBuilder_SanitizesInvalidFilenameCharacters()
    {
        var safe = ReportPdfBuilder.SanitizeFileNameComponent("..ACME / Staff: SWE? <2026>");
        Assert.DoesNotContain("/", safe);
        Assert.DoesNotContain(":", safe);
        Assert.DoesNotContain("?", safe);
        Assert.DoesNotContain("<", safe);
        Assert.DoesNotContain(">", safe);
        Assert.False(safe.StartsWith('.'));
    }

    [Fact]
    public void ReportDuration_WithoutEndedAt_UsesTurnSpanInsteadOfUtcNow()
    {
        var start = DateTime.UtcNow.AddDays(-10);
        var session = new MeetingSession
        {
            StartedAt = start,
            EndedAt = null,
            Turns = new()
            {
                new() { Speaker = "interviewer", Text = "One?", Timestamp = start },
                new() { Speaker = "candidate", Text = "Two.", Timestamp = start.AddMinutes(3) },
            }
        };

        var report = MeetingReportModel.Build(session);
        Assert.InRange(report.DurationSeconds, 179.9, 180.1);
    }

    [Fact]
    public void ReportTextFormatter_IncludesCaptureProblemTextApproachAndEmptySolutionFallback()
    {
        var report = new MeetingReportModel
        {
            ProfileName = "Default Profile",
            Captures = new[]
            {
                new ReportCapture(
                    Guid.NewGuid(),
                    DateTime.UtcNow,
                    "fallback context",
                    "Algorithm",
                    "python",
                    "Find the shortest path in a weighted graph.",
                    ContainsCode: true,
                    SolutionApproach: "Use Dijkstra with a min-heap.",
                    SolutionCode: null)
            }
        };

        var text = ReportTextFormatter.Build(report);
        Assert.Contains("Algorithm", text);
        Assert.Contains("Find the shortest path in a weighted graph.", text);
        Assert.Contains("Use Dijkstra with a min-heap.", text);
        Assert.Contains("No solution was generated for this capture.", text);
    }

    [Fact]
    public void AreaCaptureService_RemoveAt_RemovesSingleAttachment()
    {
        var area = AreaCaptureService.Shared;
        area.Clear();
        try
        {
            using var first = new Bitmap(16, 16);
            using var second = new Bitmap(24, 24);
            Assert.True(area.Append(first));
            Assert.True(area.Append(second));
            Assert.Equal(2, area.Attachments.Count);

            var secondBytes = area.Attachments[1];
            area.RemoveAt(0);

            Assert.Single(area.Attachments);
            Assert.Equal(secondBytes, area.Attachments[0]);
        }
        finally
        {
            area.Clear();
        }
    }
}
