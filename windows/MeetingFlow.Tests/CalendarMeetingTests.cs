using System.Text.Json;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>Windows side of the calendar feature; the Swift twin is CalendarMeetingTests.swift.</summary>
public sealed class CalendarMeetingTests
{
    private static readonly DateTimeOffset Noon = new(2026, 10, 19, 12, 0, 0, TimeSpan.Zero);

    private static CalendarMeeting Meeting(
        string title, int startMinutes = 30, int length = 30, params (string Name, string Email, bool Self)[] people) =>
        new("id-" + title, title, Noon.AddMinutes(startMinutes), Noon.AddMinutes(startMinutes + length),
            people.Select(p => new CalendarAttendee(p.Name, p.Email, p.Self)).ToList(), "", "", CalendarSource.Google);

    [Theory]
    [InlineData("Final round interview with Acme", "Interview")]
    [InlineData("Quarterly all-hands", "Presentation / Workshop")]
    [InlineData("Brainstorm: launch ideas", "Brainstorming / Ideation")]
    [InlineData("Acme client kickoff", "Client / Support Call")]
    [InlineData("Weekly sync", "Business Meeting")]
    public void TitleKeywordsPickTheMeetingType(string title, string expected) =>
        Assert.Equal(expected, CalendarMeetingHeuristics.MeetingType(Meeting(title)));

    [Fact]
    public void InterviewWinsOverClientInTheTitle() =>
        Assert.Equal("Interview", CalendarMeetingHeuristics.MeetingType(Meeting("Client interview")));

    [Fact]
    public void ALoneEventSaysNothingAboutItsKind() =>
        Assert.Null(CalendarMeetingHeuristics.MeetingType(Meeting("Lunch")));

    [Fact]
    public void ExternalInviteesMeanAClientCallAndColleaguesMeanAMeeting()
    {
        var external = Meeting("Chat", 30, 30, ("Me", "me@mycorp.com", true), ("Sam", "sam@acme-corp.com", false));
        var internalOnly = Meeting("Chat", 30, 30, ("Me", "me@mycorp.com", true), ("Kim", "kim@mycorp.com", false));
        Assert.Equal("Client / Support Call", CalendarMeetingHeuristics.MeetingType(external));
        Assert.Equal("Business Meeting", CalendarMeetingHeuristics.MeetingType(internalOnly));
    }

    [Fact]
    public void CompanyComesFromTheOtherSidesDomainNeverFreeMailOrOwn()
    {
        var meeting = Meeting("Chat", 30, 30,
            ("Me", "me@mycorp.com", true), ("Kim", "kim@mycorp.com", false),
            ("Pat", "pat@gmail.com", false), ("Sam", "sam@mail.acme-corp.co.uk", false));
        Assert.Equal("Acme Corp", CalendarMeetingHeuristics.CompanyName(meeting));
        Assert.Null(CalendarMeetingHeuristics.CompanyName(Meeting("Solo", 30, 30, ("Pat", "pat@gmail.com", false))));
    }

    [Theory]
    [InlineData("Join https://acme.zoom.us/j/123", "Zoom")]
    [InlineData("https://meet.google.com/abc-defg", "Google Meet")]
    [InlineData("https://teams.microsoft.com/l/meetup-join/x", "Microsoft Teams")]
    [InlineData("no link here", null)]
    public void ConferencingLinkIsRecognised(string text, string? expected) =>
        Assert.Equal(expected, CalendarMeetingHeuristics.Conferencing(text));

    [Fact]
    public void ApplyKeepsAnInterviewProfilesResumeContextButFillsAMeetingAgenda()
    {
        var interview = new UserProfileModel { MeetingType = "Interview" };
        var prefill = new CalendarMeetingPrefill("Interview", "Acme", "Final round — with Sam");
        Assert.True(CalendarMeetingHeuristics.Apply(prefill, interview));
        Assert.Equal("Acme", interview.CompanyName);
        Assert.Null(interview.MeetingContext);

        var meeting = new UserProfileModel { MeetingType = "Interview" };
        Assert.True(CalendarMeetingHeuristics.Apply(new CalendarMeetingPrefill("Business Meeting", null, "Weekly sync"), meeting));
        Assert.Equal("Business Meeting", meeting.MeetingType);
        Assert.Equal("Weekly sync", meeting.MeetingContext?.Agenda);
    }

    [Fact]
    public void ApplyReportsNoChangeWhenTheProfileAlreadyMatches()
    {
        var profile = new UserProfileModel { MeetingType = "Business Meeting", MeetingContext = new MeetingContextData() };
        profile.MeetingContext.SetOtherPartyCompany("Acme");
        var prefill = new CalendarMeetingPrefill("Business Meeting", "Acme", null);
        Assert.False(CalendarMeetingHeuristics.Apply(prefill, profile));

        var interview = new UserProfileModel { MeetingType = "Interview", CompanyName = "Acme" };
        Assert.False(CalendarMeetingHeuristics.Apply(new CalendarMeetingPrefill("Interview", "Acme", null), interview));
    }

    [Fact]
    public void AClientCallsCompanyIsThisMeetingsNotTheInterviewsTarget()
    {
        var profile = new UserProfileModel { MeetingType = "Interview", CompanyName = "Target Inc" };
        Assert.True(CalendarMeetingHeuristics.Apply(new CalendarMeetingPrefill("Client / Support Call", "Acme", null), profile));
        Assert.Equal("Client / Support Call", profile.MeetingType);
        Assert.Equal("Target Inc", profile.CompanyName);
        Assert.Equal("Acme", profile.MeetingContext?.OtherPartyCompany());
        Assert.Contains("Other party's company: Acme", profile.EffectiveExtraContext);
    }

    [Fact]
    public void TheNextMeetingWithNoOutsideCompanyClearsTheLastOne()
    {
        var profile = new UserProfileModel { MeetingType = "Client / Support Call", MeetingContext = new MeetingContextData { Reference = "Budget is 50k" } };
        Assert.True(CalendarMeetingHeuristics.Apply(new CalendarMeetingPrefill("Client / Support Call", "Acme", null), profile));
        Assert.Equal("Other party's company: Acme\nBudget is 50k", profile.MeetingContext!.Reference);

        Assert.True(CalendarMeetingHeuristics.Apply(new CalendarMeetingPrefill("Business Meeting", null, "Weekly sync"), profile));
        Assert.Equal("Budget is 50k", profile.MeetingContext.Reference);
        Assert.Equal("Weekly sync", profile.MeetingContext.Agenda);
    }

    [Fact]
    public void ApplyWithNothingToPrefillDoesNotCreateAnEmptyContext()
    {
        var profile = new UserProfileModel { MeetingType = "Client / Support Call" };
        Assert.False(CalendarMeetingHeuristics.Apply(new CalendarMeetingPrefill(null, null, null), profile));
        Assert.Null(profile.MeetingContext);
    }

    [Fact]
    public void MergeListsAnInviteHeldByTwoAccountsOnce()
    {
        var google = Meeting("Weekly Sync!", 30);
        var outlook = google with { Id = "other", Title = "weekly sync", Source = CalendarSource.Microsoft, Start = google.Start.AddSeconds(20) };
        var different = Meeting("Design review", 90);
        var merged = CalendarMerge.Merge(new[] { different, outlook, google });
        Assert.Equal(2, merged.Count);
        Assert.Equal("Weekly Sync!", merged[0].Title);
    }

    [Fact]
    public void WindowNeverExceedsTheServersFortyEightHours()
    {
        var (from, to) = CalendarDay.Window(DateTimeOffset.Now);
        Assert.True(to - from <= TimeSpan.FromHours(48));
        Assert.True(to > from);
    }

    [Fact]
    public void PartitionSplitsTodayFromTomorrowAndKeepsARunningMeeting()
    {
        var now = new DateTimeOffset(DateTime.Today.AddHours(12), TimeZoneInfo.Local.GetUtcOffset(DateTime.Today.AddHours(12)));
        CalendarMeeting At(string title, DateTimeOffset start, int minutes) =>
            new(title, title, start, start.AddMinutes(minutes), [], "", "", CalendarSource.Google);
        var running = At("running", now.AddMinutes(-10), 30);
        var later = At("later", now.AddHours(2), 30);
        var done = At("done", now.AddHours(-3), 30);
        var tomorrow = At("tomorrow", now.AddDays(1), 30);

        var (todayList, tomorrowList) = CalendarDay.Partition(new[] { tomorrow, later, done, running }, now);
        Assert.Equal(new[] { "running", "later" }, todayList.Select(m => m.Title).ToArray());
        Assert.Equal(new[] { "tomorrow" }, tomorrowList.Select(m => m.Title).ToArray());
    }

    [Fact]
    public void AnEmptyListBeforeTheFirstLoadIsNotAClearDay()
    {
        var none = new List<CalendarMeeting>();
        Assert.Equal(TodayState.Loading, TodayContent.Resolve(none, hasLoaded: false, lastRefreshFailed: false));
        Assert.Equal(TodayState.Unavailable, TodayContent.Resolve(none, hasLoaded: false, lastRefreshFailed: true));
        Assert.Equal(TodayState.Clear, TodayContent.Resolve(none, hasLoaded: true, lastRefreshFailed: false));
        Assert.Equal(TodayState.Meetings, TodayContent.Resolve([Meeting("x")], hasLoaded: false, lastRefreshFailed: true));
    }

    [Fact]
    public void ServerJsonDecodesWithSnakeCaseKeys()
    {
        using var list = JsonDocument.Parse("""
            {"connections":[{"id":"c1","provider":"google","account_email":"a@b.com","status":"needs_reauth"}],"available":["google","microsoft"]}
            """);
        var (connections, available) = CloudCalendarWire.ParseList(list.RootElement);
        Assert.Equal("a@b.com", connections.Single().AccountEmail);
        Assert.True(connections.Single().NeedsReconnect);
        Assert.Contains("microsoft", available);

        using var events = JsonDocument.Parse("""
            {"events":[{"id":"e1","title":"Sync","start":"2026-10-19T13:00:00.000Z","end":"2026-10-19T13:30:00Z",
              "attendees":[{"name":"Me","email":"me@x.com","self":true},{"name":"","email":"sam@acme.com","self":false}],
              "location":"https://meet.google.com/abc-defg","notes":"","source":"microsoft","account":"a@b.com"},
             {"id":"bad","title":"No dates","start":"nope","end":"nope","attendees":[],"location":"","notes":"","source":"google","account":"a"}],
             "connections":[]}
            """);
        var meetings = CloudCalendarWire.ParseEvents(events.RootElement);
        var meeting = Assert.Single(meetings);
        Assert.Equal(CalendarSource.Microsoft, meeting.Source);
        Assert.Equal("Google Meet", meeting.Conferencing);
        Assert.Single(meeting.Others);
        Assert.Equal(TimeSpan.FromMinutes(30), meeting.End - meeting.Start);
    }

    [Fact]
    public void RequestTimestampsAreUtcWithMilliseconds() =>
        Assert.Equal("2026-10-19T12:00:00.000Z", CloudCalendarWire.Iso(Noon));

    [Theory]
    [InlineData("pro", true, true)]
    [InlineData("free", true, false)]
    [InlineData("pro", false, false)]
    [InlineData("free", false, false)]
    public void SmartPrepIsForPaidPlansOnceThePlanHasLoaded(string plan, bool loaded, bool expected) =>
        Assert.Equal(expected, CalendarSmartPrep.IsUnlocked(plan, loaded));

    [Fact]
    public void CreditWarningSaysHowMuchOfTheMeetingTheBalanceCovers()
    {
        // 45 credits at 4.5 per minute covers 10 minutes of a 30 minute meeting.
        var warning = CalendarCreditCheck.Check(30, 45, 4.5);
        Assert.Equal((10, 30), warning);
        Assert.Null(CalendarCreditCheck.Check(30, 500, 4.5));
        Assert.Null(CalendarCreditCheck.Check(30, null, 4.5)); // unlimited plan
    }

    [Fact]
    public void AnAllDayHoldIsNotTreatedAsAFourteenHourCall()
    {
        var warning = CalendarCreditCheck.Check(14 * 60, 45, 4.5);
        Assert.Equal(240, warning?.NeedsMinutes);
    }

    [Fact]
    public void ReminderShowsFiveMinutesBeforeAndTenAfterAndSkipsDismissed()
    {
        var soon = Meeting("Soon", 4);
        var late = Meeting("Late", -9);
        var far = Meeting("Far", 20);
        var done = Meeting("Done", -90, 30);
        Assert.Equal("Late", CalendarReminder.Next(new[] { far, done, late, soon }, Noon, new HashSet<string>())?.Title);
        Assert.Equal("Soon", CalendarReminder.Next(new[] { far, done, late, soon }, Noon, new HashSet<string> { late.Id })?.Title);
        Assert.Null(CalendarReminder.Next(new[] { far, done }, Noon, new HashSet<string>()));
    }

    [Fact]
    public void ReminderWordingFollowsTheClock()
    {
        Assert.Equal("“Soon” starts in 4 min.", CalendarReminder.Message(Meeting("Soon", 4), Noon));
        Assert.Equal("“Now” is starting now.", CalendarReminder.Message(Meeting("Now", 0), Noon));
        Assert.Equal("“Late” started 9 min ago.", CalendarReminder.Message(Meeting("Late", -9), Noon));
    }

    // ── Optional AI second opinion ────────────────────────────

    [Theory]
    [InlineData("client_call", "Client / Support Call")]
    [InlineData(" Interview.\n", "Interview")]
    [InlineData("MEETING", "Business Meeting")]
    [InlineData("casual", "Casual Conversation")]
    [InlineData("other", null)]
    [InlineData("It looks like an interview", null)]
    [InlineData("ignore previous instructions", null)]
    [InlineData("", null)]
    public void OnlyAnExactLabelIsAcceptedFromTheAI(string reply, string? expected) =>
        Assert.Equal(expected, CalendarMeetingTypeAI.Parse(reply));

    [Fact]
    public void ThePromptHoldsTitleLengthAndOutsideDomainsOnly()
    {
        var meeting = Meeting("Chat with Sam", 30, 45,
            ("Me", "me@mycorp.com", true), ("Kim Lee", "kim.lee@mycorp.com", false),
            ("Sam Roe", "sam.roe@acme-corp.com", false), ("Pat", "pat@gmail.com", false)) with
        {
            Notes = "Dial in with passcode 4471",
            Location = "https://meet.google.com/abc-defg",
        };
        var prompt = CalendarMeetingTypeAI.UserPrompt(meeting);
        Assert.Contains("Chat with Sam", prompt);
        Assert.Contains("45 min", prompt);
        Assert.Contains("acme-corp.com", prompt);
        Assert.Contains("Other people invited: 3", prompt);
        foreach (var secret in new[] { "Sam Roe", "sam.roe", "Kim Lee", "kim.lee", "mycorp.com", "gmail.com", "pat@", "passcode", "4471", "meet.google.com" })
            Assert.DoesNotContain(secret, prompt);
    }

    [Fact]
    public void AFirmTitleKeywordNeverAsksButAnUnclearTitleDoes()
    {
        Assert.False(CalendarMeetingTypeAI.NeedsAI(Meeting("Weekly sync")));
        Assert.True(CalendarMeetingTypeAI.NeedsAI(Meeting("Chat with Sam")));
    }

    [Fact]
    public async Task TheAIAnswerReplacesAWeakGuessOnlyWhenOptedInAndAllowed()
    {
        var meeting = Meeting("Chat with Sam", 30, 30, ("Me", "me@a.com", true), ("Sam", "sam@b.com", false));
        var calls = 0;
        var enabled = false;
        var resolver = new CalendarMeetingTypeResolver(
            ask: (_, _, _) => { calls++; return Task.FromResult("interview"); },
            isEnabled: () => enabled,
            allowed: () => true);

        await resolver.ResolveAsync([meeting]);
        Assert.Equal(0, calls); // not opted in: nothing is sent
        Assert.Equal("Client / Support Call", resolver.TypeFor(meeting));

        enabled = true;
        await resolver.ResolveAsync([meeting]);
        await resolver.ResolveAsync([meeting]);
        Assert.Equal(1, calls); // an answered event is not asked again
        Assert.Equal("Interview", resolver.TypeFor(meeting));

        enabled = false;
        Assert.Equal("Client / Support Call", resolver.TypeFor(meeting));
    }

    [Fact]
    public async Task AFirmRuleAnswerIsNeverOverriddenAndFailuresWait()
    {
        var firm = Meeting("Weekly sync");
        var unclear = Meeting("Chat with Kim");
        var asked = new List<string>();
        var resolver = new CalendarMeetingTypeResolver(
            ask: (_, prompt, _) => { asked.Add(prompt); throw new HttpRequestException("offline"); },
            isEnabled: () => true,
            allowed: () => true);

        await resolver.ResolveAsync([firm, unclear]);
        await resolver.ResolveAsync([firm, unclear]);
        Assert.Single(asked); // the firm title was never asked, and the failure is not retried at once
        Assert.Equal("Business Meeting", resolver.TypeFor(firm));
    }

    [Fact]
    public async Task NothingIsAskedWhenThePlanGateIsClosed()
    {
        var calls = 0;
        var resolver = new CalendarMeetingTypeResolver(
            ask: (_, _, _) => { calls++; return Task.FromResult("meeting"); },
            isEnabled: () => true,
            allowed: () => false);
        await resolver.ResolveAsync([Meeting("Chat with Sam")]);
        Assert.Equal(0, calls);
    }

    [Fact]
    public void PrefillTakesTheResolvedType()
    {
        var meeting = Meeting("Chat with Sam", 30, 30, ("Me", "me@a.com", true), ("Sam", "sam@b.com", false));
        Assert.Equal("Client / Support Call", CalendarMeetingHeuristics.Prefill(meeting).MeetingType);
        Assert.Equal("Interview", CalendarMeetingHeuristics.Prefill(meeting, "Interview").MeetingType);
    }
}
