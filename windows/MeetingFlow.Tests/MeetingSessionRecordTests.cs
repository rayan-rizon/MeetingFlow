using System;
using System.Collections.Generic;
using MeetingFlow.WinUI.Models;
using Xunit;

namespace MeetingFlow.Tests;

public class MeetingSessionRecordTests
{
    private static readonly DateTime Start = new(2026, 10, 27, 10, 0, 0, DateTimeKind.Utc);

    [Fact]
    public void CarriesLengthQuestionsAndNoInventedSummary()
    {
        var id = Guid.NewGuid();
        var record = MeetingSessionRecord.From(id, "Interview", 7, Start, Start.AddMinutes(25.4), null);
        Assert.Equal(id, record.SessionId);
        Assert.Equal("Interview", record.MeetingType);
        Assert.Equal(7, record.QuestionCount);
        Assert.Equal(25, record.DurationMinutes);
        Assert.Null(record.Summary);
    }

    [Fact]
    public void SummaryIsRecapTitleAndFirstPointCappedAt500()
    {
        var recap = new MeetingRecap { Title = "First round", Summary = new List<MeetingRecapEntry> { new() { Text = new string('a', 900) } } };
        var record = MeetingSessionRecord.From(Guid.NewGuid(), null, 0, Start, Start, recap);
        Assert.StartsWith("First round — aaa", record.Summary);
        Assert.Equal(500, record.Summary!.Length);
        Assert.Equal("Business Meeting", record.MeetingType);
    }
}
