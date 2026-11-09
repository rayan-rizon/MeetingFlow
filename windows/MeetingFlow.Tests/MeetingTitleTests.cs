using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>A meeting is named for what it was about, then who it was with; never for the first thing said. The Swift twin is SessionTitleTests.swift.</summary>
public sealed class MeetingTitleTests
{
    [Theory]
    [InlineData(null, "Interview")]
    [InlineData("Interview", "Interview")]
    [InlineData("Client / Support Call", "Client call")]
    [InlineData("Sales / Client Meeting", "Client call")]
    [InlineData("Presentation / Workshop", "Presentation")]
    [InlineData("Casual Conversation", "Conversation")]
    [InlineData("Brainstorming / Ideation", "Brainstorm")]
    [InlineData("Business Meeting", "Team meeting")]
    [InlineData("Something else", "Meeting")]
    public void EachKindHasOneShortName(string? type, string label) => Assert.Equal(label, MeetingTitle.Label(type));

    [Fact]
    public void ContextIsTheKindAndWhoItWasWith()
    {
        Assert.Equal("Client call · Acme", MeetingTitle.Context("Client / Support Call", "Acme"));
        Assert.Equal("Client call", MeetingTitle.Context("Client / Support Call", "  "));
        Assert.Equal("Interview", MeetingTitle.Context(null, null));
    }

    [Fact]
    public void NotesNameTheMeetingAndWithoutThemTheKindAndCompanyDo()
    {
        Assert.Equal("Rescheduling tomorrow's plans", MeetingTitle.Display("Rescheduling tomorrow's plans", true, "Client / Support Call", "Acme"));
        Assert.Equal("Client call · Acme", MeetingTitle.Display(null, false, "Client / Support Call", "Acme"));
        Assert.Equal("Client call", MeetingTitle.Display("Hello, can you hear me?", false, "Client / Support Call", null));
    }

    [Fact]
    public void AnInterviewsCompanyIsTheTargetAndOtherwiseTheOtherParty()
    {
        var context = new MeetingContextData();
        context.SetOtherPartyCompany("Acme");
        Assert.Equal("Northwind", MeetingTitle.Company("Interview", "Northwind", context));
        Assert.Equal("Acme", MeetingTitle.Company("Client / Support Call", "Old Co", context));
        Assert.Null(MeetingTitle.Company("Client / Support Call", "Old Co", null));
        Assert.Null(MeetingTitle.Company("Interview", "  ", null));
    }
}
