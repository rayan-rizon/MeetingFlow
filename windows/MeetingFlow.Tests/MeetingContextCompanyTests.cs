using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// The company a calendar event names is a line in Reference facts, the one field outside
/// interviews the user can read and edit. The Swift twin is CalendarMeetingTests.swift.
/// </summary>
public sealed class MeetingContextCompanyTests
{
    [Fact]
    public void TheNextMeetingReplacesTheCompanyAndKeepsTheUsersOwnNotes()
    {
        var context = new MeetingContextData { Reference = "Budget is 50k" };

        context.SetOtherPartyCompany("Acme");
        Assert.Equal("Other party's company: Acme\nBudget is 50k", context.Reference);

        context.SetOtherPartyCompany("Globex");
        Assert.Equal("Other party's company: Globex\nBudget is 50k", context.Reference);

        context.SetOtherPartyCompany(null);
        Assert.Equal("Budget is 50k", context.Reference);
        Assert.Null(context.OtherPartyCompany());
    }

    [Fact]
    public void AnEmptyFieldGetsTheLineAloneAndGivesItBack()
    {
        var context = new MeetingContextData();
        context.SetOtherPartyCompany("Acme");
        Assert.Equal("Other party's company: Acme", context.Reference);

        context.SetOtherPartyCompany(null);
        Assert.Equal("", context.Reference);
    }

    [Fact]
    public void ALongCompanyNameStaysInsideTheFieldsLimits()
    {
        var context = new MeetingContextData { Reference = new string('n', 395) };
        context.SetOtherPartyCompany(new string('A', 200));

        Assert.Equal(80, context.OtherPartyCompany()!.Length);
        Assert.True(context.Reference.Length <= 400);
        Assert.StartsWith("Other party's company: ", context.Reference);
    }

    [Fact]
    public void AUsersLineThatLooksSimilarIsNeverTakenForTheCalendars()
    {
        var context = new MeetingContextData { Reference = "Other party's company is Acme, per Ana" };
        Assert.Null(context.OtherPartyCompany());
        context.SetOtherPartyCompany(null);
        Assert.Equal("Other party's company is Acme, per Ana", context.Reference);
    }

    [Fact]
    public void ThePromptCarriesTheCompanyUnderReferenceFacts()
    {
        var context = new MeetingContextData();
        context.SetOtherPartyCompany("Acme");
        Assert.Contains("Reference facts: Other party's company: Acme", context.PromptText);
    }

    [Fact]
    public void TheMeetingsCompanyIsTheKeytermOutsideInterviewsAndTheTargetInsideThem()
    {
        var context = new MeetingContextData();
        context.SetOtherPartyCompany("Acme Robotics");

        Assert.Equal("Acme Robotics", MeetingModePolicy.KeytermCompany("Client / Support Call", "Target Inc", context));
        Assert.Equal("Target Inc", MeetingModePolicy.KeytermCompany("Interview", "Target Inc", context));
        Assert.Equal("Target Inc", MeetingModePolicy.KeytermCompany("Client / Support Call", "Target Inc", new MeetingContextData()));
        Assert.Equal("", MeetingModePolicy.KeytermCompany("Business Meeting", null, null));
    }
}
