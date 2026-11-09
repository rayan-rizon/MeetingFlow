using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Resume / "start again" from a saved meeting: its notes become one "Last meeting:" line in
/// the meeting-context Reference facts, which already reaches every prompt. The Swift twin is
/// ResumeMeetingTests.swift.
/// </summary>
public sealed class MeetingResumeTests
{
    private static readonly DateTime Nov6 = new(2026, 11, 6, 12, 0, 0);

    [Fact]
    public void NoteNamesTheDayTheTitleAndTheSummary()
    {
        var note = MeetingResume.Note(Nov6, "Scope review", ["Pricing agreed.", "Ana sends the contract."]);
        Assert.Equal("Nov 6: Scope review. Pricing agreed. Ana sends the contract.", note);
    }

    [Fact]
    public void NoteWithoutNotesIsNull()
    {
        Assert.Null(MeetingResume.Note(Nov6, null, []));
        Assert.Null(MeetingResume.Note(Nov6, "  ", [" "]));
    }

    [Fact]
    public void ALongSummaryIsCutAtAWordInsideTheBudget()
    {
        var note = MeetingResume.Note(Nov6, "Launch", Enumerable.Repeat("A decision about the launch plan.", 20).ToList())!;
        Assert.True(note.Length <= MeetingResume.NoteLimit);
        Assert.EndsWith("…", note);
        Assert.False(note[..^1].EndsWith(' '));
    }

    [Fact]
    public void SetLastMeetingKeepsCompanyAndUserLinesAndReplacesTheOldOne()
    {
        var context = new MeetingContextData { Reference = "Budget is 50k" };
        context.SetOtherPartyCompany("Acme");
        context.SetLastMeeting("Nov 6: Scope review.");
        Assert.Equal("Other party's company: Acme\nLast meeting: Nov 6: Scope review.\nBudget is 50k", context.Reference);

        context.SetLastMeeting("Nov 9: Pricing.");
        Assert.Equal("Nov 9: Pricing.", context.LastMeeting());
        Assert.Equal("Acme", context.OtherPartyCompany());
        Assert.EndsWith("Budget is 50k", context.Reference);

        context.SetLastMeeting(null);
        Assert.Null(context.LastMeeting());
        Assert.Equal("Other party's company: Acme\nBudget is 50k", context.Reference);
    }

    [Fact]
    public void TheCompanyStillSurvivesTheFieldLimitWithALastMeeting()
    {
        var context = new MeetingContextData();
        context.SetOtherPartyCompany("Acme");
        context.SetLastMeeting(new string('x', 600));
        Assert.True(context.Reference.Length <= 400);
        Assert.Equal("Acme", context.OtherPartyCompany());
    }

    [Fact]
    public void ResumingAClientCallFillsTheContextAndSwitchesTheType()
    {
        var profile = new UserProfileModel { MeetingType = "Interview", CompanyName = "Keep Me" };
        var changed = MeetingResume.Apply("Client / Support Call", "Nov 6: Scope review.", profile);
        Assert.True(changed);
        Assert.Equal("Client / Support Call", profile.MeetingType);
        Assert.Equal("Nov 6: Scope review.", profile.MeetingContext!.LastMeeting());
        Assert.Equal("Keep Me", profile.CompanyName);
    }

    [Fact]
    public void ResumingAnInterviewKeepsTheProfileAsItIs()
    {
        var profile = new UserProfileModel { MeetingType = "Interview", CompanyName = "Acme", ResumeText = "my résumé" };
        Assert.False(MeetingResume.Apply("Interview", "Nov 6: Round one.", profile));
        Assert.Null(profile.MeetingContext);
    }

    [Fact]
    public void ResumingWithoutNotesClearsAnOlderLastMeeting()
    {
        var context = new MeetingContextData();
        context.SetLastMeeting("Nov 1: Old.");
        var profile = new UserProfileModel { MeetingType = "Client / Support Call", MeetingContext = context };
        MeetingResume.Apply("Client / Support Call", null, profile);
        Assert.Null(profile.MeetingContext!.LastMeeting());
    }

    [Fact]
    public void CarryOverKeepsTheLastHumanTurnsInOrderAndSkipsAnswers()
    {
        var turns = Enumerable.Range(0, 10).Select(i => (Speaker: i % 2 == 0 ? "interviewer" : "candidate", Text: $"line {i}")).ToList();
        turns.Insert(4, (Speaker: "ai", Text: "suggested answer"));
        var kept = MeetingResume.LastHumanTurns(turns, t => t.Speaker, 4);
        Assert.Equal(["line 6", "line 7", "line 8", "line 9"], kept.Select(t => t.Text));
    }

    [Fact]
    public void ARequestOlderThanItsLifetimeIsStale()
    {
        var now = DateTime.UtcNow;
        Assert.False(MeetingResume.IsStale(now.AddMinutes(-9), now));
        Assert.True(MeetingResume.IsStale(now.AddMinutes(-11), now));
    }

    [Fact]
    public void AClientCallStartsAgainWithTheSameCompanyAndTheLastNotes()
    {
        var profile = new UserProfileModel { MeetingType = "Interview", CompanyName = "Keep Me", MeetingContext = new MeetingContextData { Reference = "Budget is 50k" } };
        Assert.True(MeetingResume.ApplyStartAgain("Client / Support Call", "Acme", "Nov 6: Scope review.", profile));
        Assert.Equal("Client / Support Call", profile.MeetingType);
        Assert.Equal("Acme", profile.MeetingContext!.OtherPartyCompany());
        Assert.Equal("Nov 6: Scope review.", profile.MeetingContext.LastMeeting());
        Assert.EndsWith("Budget is 50k", profile.MeetingContext.Reference);
        Assert.Equal("Keep Me", profile.CompanyName);
    }

    [Fact]
    public void AnInterviewStartsAgainWithTheTargetCompanyAndKeepsTheResume()
    {
        var profile = new UserProfileModel { MeetingType = "Client / Support Call", CompanyName = "Old Co", ResumeText = "my résumé", JobDescription = "the job" };
        MeetingResume.ApplyStartAgain("Interview", "Northwind", "Nov 6: Round one.", profile);
        Assert.Equal("Interview", profile.MeetingType);
        Assert.Equal("Northwind", profile.CompanyName);
        Assert.Equal("my résumé", profile.ResumeText);
        Assert.Equal("the job", profile.JobDescription);
    }

    [Fact]
    public void AnUnknownCompanyClearsTheLastOneInsteadOfCarryingItIntoAnotherMeeting()
    {
        var context = new MeetingContextData();
        context.SetOtherPartyCompany("Globex");
        var profile = new UserProfileModel { MeetingType = "Client / Support Call", MeetingContext = context };
        MeetingResume.ApplyStartAgain("Client / Support Call", null, null, profile);
        Assert.Null(profile.MeetingContext!.OtherPartyCompany());
    }

    [Fact]
    public void TheMenuItemNamesTheCompany()
    {
        Assert.Equal("Start Again with Acme", MeetingResume.StartAgainTitle("Acme"));
        Assert.Equal("Start Again", MeetingResume.StartAgainTitle("  "));
        Assert.Equal("Start Again", MeetingResume.StartAgainTitle(null));
    }
}
