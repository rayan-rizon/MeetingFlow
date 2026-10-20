using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>The Today strip's pure rules; macOS twins are in TodayMeetingsView.swift and CalendarPresentation.swift.</summary>
public sealed class CalendarStripTests
{
    private static readonly DateTimeOffset Now = new(2026, 10, 21, 12, 0, 0, TimeSpan.Zero);

    private static CalendarMeeting At(double startMinutes, double length = 30) =>
        new("id", "Weekly sync", Now.AddMinutes(startMinutes), Now.AddMinutes(startMinutes + length), [], "", "", CalendarSource.Google);

    [Fact]
    public void ARunningMeetingSaysNow() =>
        Assert.Equal("Now", TodayMeetingsStrip.StatusText(At(-12), Now));

    [Theory]
    [InlineData(4, "In 4 min")]
    [InlineData(15, "In 15 min")]
    public void AMeetingWithinTheQuarterHourCountsDown(double minutes, string expected) =>
        Assert.Equal(expected, TodayMeetingsStrip.StatusText(At(minutes), Now));

    [Fact]
    public void ALaterMeetingShowsNoChipBecauseTheCardShowsItsClockTime() =>
        Assert.Equal(string.Empty, TodayMeetingsStrip.StatusText(At(95), Now));

    [Fact]
    public void ACountdownNeverReadsZeroMinutes() =>
        Assert.Equal("In 1 min", TodayMeetingsStrip.StatusText(At(0.4), Now));

    [Theory]
    [InlineData("Priya Nair", "priya@acme-corp.com", "PN")]
    [InlineData("", "tom@acme-corp.com", "TA")]
    [InlineData("Lee", "lee@globex.io", "L")]
    [InlineData("", "", "?")]
    public void InitialsComeFromTheNameThenTheAddress(string name, string email, string expected) =>
        Assert.Equal(expected, CalendarVisuals.Initials(new CalendarAttendee(name, email, false)));

    [Fact]
    public void ThePersonKeepsTheirColourAcrossRefreshes()
    {
        var one = CalendarVisuals.AvatarTint(new CalendarAttendee("Priya", "priya@acme-corp.com", false));
        var again = CalendarVisuals.AvatarTint(new CalendarAttendee("P. Nair", "priya@acme-corp.com", false));
        var other = CalendarVisuals.AvatarTint(new CalendarAttendee("Tom", "tom@acme-corp.com", false));
        Assert.Equal(one, again);
        Assert.NotEqual(one, other);
    }

    [Fact]
    public void HueZeroAtTheMacSaturationAndBrightnessIsAMutedRed()
    {
        // SwiftUI Color(hue: 0, saturation: 0.26, brightness: 0.62) → (158, 117, 117).
        var color = CalendarVisuals.FromHsb(0, 0.26, 0.62);
        Assert.Equal((158, 117, 117), (color.R, color.G, color.B));
    }

    [Theory]
    [InlineData("Interview", "Interview")]
    [InlineData("Business Meeting", "Team meeting")]
    [InlineData("Client / Support Call", "Client call")]
    [InlineData("Presentation / Workshop", "Presentation")]
    [InlineData("Brainstorming / Ideation", "Brainstorm")]
    [InlineData("Casual Conversation", "Conversation")]
    [InlineData(null, "Meeting")]
    public void EachKindHasAShortNeutralLabel(string? type, string label) =>
        Assert.Equal(label, CalendarVisuals.Kind(type).Label);
}
