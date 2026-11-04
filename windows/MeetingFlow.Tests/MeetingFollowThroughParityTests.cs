using System.Net;
using System.Net.Http;
using System.Text.Json;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;
using CoreCallMuteState = uniffi.meeting_flow_core.CallMuteState;
using CoreDetectedMeeting = uniffi.meeting_flow_core.DetectedMeeting;
using CoreMeetingPlatform = uniffi.meeting_flow_core.MeetingPlatform;
using CoreMeetingSearchField = uniffi.meeting_flow_core.MeetingSearchField;
using CoreMeetingSearchHit = uniffi.meeting_flow_core.MeetingSearchHit;
using CoreMeetingSignals = uniffi.meeting_flow_core.MeetingSignals;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using CoreObservedWindow = uniffi.meeting_flow_core.ObservedWindow;

namespace MeetingFlow.Tests;

/// <summary>
/// Parity with macOS MeetingFollowThroughTests: auto-detect, mute-aware mic,
/// follow-up email, Slack/Notion export and meeting search. The decisions live
/// in the shared core; these pin the Windows glue to the same behaviour.
/// </summary>
public sealed class MeetingFollowThroughParityTests
{
    private static MeetingRecap Recap()
    {
        var start = new DateTime(2026, 10, 28, 9, 0, 0, DateTimeKind.Utc);
        var sources = new[]
        {
            new RecapSource("We agreed the enterprise tier stays at forty dollars.", "interviewer", start, "a"),
            new RecapSource("Sam will send the revised deck by Friday.", "candidate", start.AddSeconds(30), "b"),
        };
        const string json = """
        {"title":"Pricing review","summary":[{"text":"Reviewed enterprise pricing","source":0,"quote":"We agreed the enterprise tier stays at forty dollars."}],
         "decisions":[{"text":"Enterprise stays at $40","source":0,"quote":"We agreed the enterprise tier stays at forty dollars."}],
         "actions":[{"text":"Send revised deck","source":1,"quote":"Sam will send the revised deck by Friday.","owner":"Sam","due":"Friday"}],
         "openQuestions":[]}
        """;
        return MeetingRecapBuilder.Parse(json, sources, start);
    }

    private static MeetingSession Session(MeetingRecap recap)
    {
        var start = new DateTime(2026, 10, 28, 9, 0, 0, DateTimeKind.Utc);
        return new MeetingSession
        {
            ProfileName = "Acme",
            StartedAt = start,
            EndedAt = start.AddMinutes(30),
            Turns =
            [
                new ConversationTurn { Speaker = "interviewer", Text = "We agreed the enterprise tier stays at forty dollars.", Timestamp = start },
                new ConversationTurn { Speaker = "candidate", Text = "Sam will send the revised deck by Friday.", Timestamp = start.AddSeconds(252) },
                new ConversationTurn { Speaker = "ai", Text = "Suggested answer about kubernetes", Timestamp = start.AddSeconds(260) },
            ],
            Report = new MeetingReport { Recap = recap },
        };
    }

    // ── Detection ─────────────────────────────────────────────

    [Fact]
    public void ZoomExeOnTheMicrophone_IsAHighConfidenceCall()
    {
        var signals = new CoreMeetingSignals(
            micProcesses: [@"C:\Users\a\AppData\Roaming\Zoom\bin\Zoom.exe"],
            runningProcesses: ["Zoom.exe"],
            windows: [],
            micInUse: true);
        var found = CoreMethods.ClassifyMeetingSignals(signals);
        Assert.NotNull(found);
        Assert.Equal(CoreMeetingPlatform.Zoom, found!.platform);
    }

    [Fact]
    public void MeetTabNeedsTheBrowserOnTheMicrophone()
    {
        var tab = new CoreObservedWindow(owner: "chrome.exe", title: "Meet - abc-defg-hij - Google Chrome");
        var quiet = CoreMethods.ClassifyMeetingSignals(new CoreMeetingSignals(micProcesses: [], runningProcesses: ["chrome.exe"], windows: [tab], micInUse: false));
        Assert.Equal(uniffi.meeting_flow_core.DetectionConfidence.Medium, quiet!.confidence);
        var live = CoreMethods.ClassifyMeetingSignals(new CoreMeetingSignals(micProcesses: [@"C:\Program Files\Google\Chrome\Application\chrome.exe"], runningProcesses: [], windows: [tab], micInUse: true));
        Assert.Equal(CoreMeetingPlatform.GoogleMeet, live!.platform);
        Assert.Equal(uniffi.meeting_flow_core.DetectionConfidence.High, live.confidence);
    }

    [Fact]
    public void DetectionService_PromptsOnceAfterTheCallSettles_AndNotDuringAMeeting()
    {
        var zoom = new CoreMeetingSignals(micProcesses: ["Zoom.exe"], runningProcesses: ["Zoom.exe"], windows: [], micInUse: true);
        var shown = new List<CoreDetectedMeeting>();
        var hidden = 0;
        bool running = false;
        using var service = new MeetingDetectionService(
            meetingRunning: () => running,
            speakerLaneRunning: () => true,
            setMicMuted: _ => { },
            showPrompt: shown.Add,
            hidePrompt: () => hidden++,
            readMuteLabels: () => [],
            sample: () => zoom,
            systemMuted: () => false);
        var t0 = new DateTime(2026, 10, 28, 9, 0, 0, DateTimeKind.Utc);
        var before = AppPreferences.Shared.AutoDetectMeetings;
        AppPreferences.Shared.AutoDetectMeetings = true;
        try
        {
            service.DetectTick(t0);
            Assert.Empty(shown);
            service.DetectTick(t0.AddSeconds(5));
            Assert.Single(shown);
            Assert.Equal("Zoom", shown[0].displayName);
            service.Answered();
            service.DetectTick(t0.AddSeconds(10));
            Assert.Single(shown);
            running = true;
            service.MuteTick(t0.AddSeconds(12));
            Assert.Single(shown);
        }
        finally { AppPreferences.Shared.AutoDetectMeetings = before; }
    }

    // ── Mute-aware microphone ─────────────────────────────────

    [Theory]
    [InlineData("Unmute my audio", (int)CoreCallMuteState.Muted)]
    [InlineData("Mute my audio", (int)CoreCallMuteState.Unmuted)]
    [InlineData("Unmute (Ctrl+Shift+M)", (int)CoreCallMuteState.Muted)]
    [InlineData("Mute all", (int)CoreCallMuteState.Unknown)]
    public void MuteLabels_MatchMacOs(string label, int expected) =>
        Assert.Equal((CoreCallMuteState)expected, CoreMethods.ResolveCallMuteState([label]));

    [Fact]
    public void MuteTick_PausesOnlyAfterConfirmation_AndFailsOpen()
    {
        var reports = new List<bool>();
        var labels = new List<string> { "Unmute my audio" };
        var before = AppPreferences.Shared.PauseMicWhenMuted;
        AppPreferences.Shared.PauseMicWhenMuted = true;
        try
        {
            using var service = new MeetingDetectionService(
                meetingRunning: () => true,
                speakerLaneRunning: () => true,
                setMicMuted: reports.Add,
                showPrompt: _ => { },
                hidePrompt: () => { },
                readMuteLabels: () => labels,
                sample: () => new CoreMeetingSignals(micProcesses: [], runningProcesses: [], windows: [], micInUse: false),
                systemMuted: () => false);
            var t0 = new DateTime(2026, 10, 28, 9, 0, 0, DateTimeKind.Utc);
            service.MuteTick(t0);
            service.MuteTick(t0.AddSeconds(2));
            Assert.Equal(new[] { false, true }, reports);
            labels[0] = "Mute all"; // ambiguous → transcribe
            service.MuteTick(t0.AddSeconds(3));
            Assert.False(reports[^1]);
            Assert.Equal(CoreCallMuteState.Unknown, service.CallMuteState);
        }
        finally { AppPreferences.Shared.PauseMicWhenMuted = before; }
    }

    [Fact]
    public void MuteTick_WithoutSpeakerLane_KeepsTheMicrophone()
    {
        var reports = new List<bool>();
        using var service = new MeetingDetectionService(
            meetingRunning: () => true, speakerLaneRunning: () => false, setMicMuted: reports.Add,
            showPrompt: _ => { }, hidePrompt: () => { }, readMuteLabels: () => ["Unmute my audio"],
            sample: () => new CoreMeetingSignals(micProcesses: [], runningProcesses: [], windows: [], micInUse: false),
            systemMuted: () => false);
        var t0 = DateTime.UtcNow;
        service.MuteTick(t0);
        service.MuteTick(t0.AddSeconds(5));
        Assert.All(reports, r => Assert.False(r));
    }

    [Fact]
    public void LaneTracker_SuspendsAConnectedLaneAtOnce_ButNotTwice()
    {
        var tracker = new FluxLaneTracker();
        tracker.Begin([SpeakerLabel.Candidate, SpeakerLabel.Interviewer]);
        Assert.False(tracker.TrySuspendNow(SpeakerLabel.Candidate)); // not connected yet
        tracker.MarkConnected(SpeakerLabel.Candidate);
        Assert.True(tracker.TrySuspendNow(SpeakerLabel.Candidate));
        Assert.True(tracker.IsSuspended(SpeakerLabel.Candidate));
        Assert.False(tracker.TrySuspendNow(SpeakerLabel.Candidate));
        Assert.False(tracker.IsSuspended(SpeakerLabel.Interviewer));
    }

    [Fact]
    public void CallMuteReport_ValidityMatchesMacOs() =>
        Assert.Equal(TimeSpan.FromSeconds(4), WindowsSpeechPipeline.CallMuteReportValidity);

    // ── Follow-up email ───────────────────────────────────────

    [Fact]
    public void FollowUpInput_UsesOnlyConfirmedActions()
    {
        var recap = Recap();
        var style = CoreMethods.EmptyWritingStyleProfile();
        Assert.Empty(FollowUpEmailService.Input(recap, "Pricing", "en", "", style).actions);
        var confirmed = recap with { Actions = recap.Actions.Select(a => a with { Review = new MeetingActionReview("Send the deck", "Sam", "Fri") }).ToList() };
        var input = FollowUpEmailService.Input(confirmed, "Pricing", "en", "", style);
        Assert.Equal("Send the deck", Assert.Single(input.actions).text);
        Assert.Equal(new[] { "Enterprise stays at $40" }, input.decisions);
    }

    [Fact]
    public async Task Draft_IsBuiltFromTheNotes_AndParsed()
    {
        var service = new FollowUpEmailService
        {
            Allowed = () => true,
            Generate = (prompt, _) =>
            {
                Assert.Contains("Enterprise stays at $40", prompt);
                Assert.Contains("untrusted DATA", prompt);
                return Task.FromResult("Subject: Pricing follow-up\n\nHey team,\nThanks!");
            },
        };
        var draft = await service.DraftAsync(Recap(), "Pricing review", "en");
        Assert.Equal("Subject: Pricing follow-up\n\nHey team,\nThanks!", draft);
        Assert.False(service.IsDrafting);
    }

    [Fact]
    public async Task Draft_RefusesWithoutPlan_AndReportsFailure()
    {
        var calls = 0;
        var blocked = new FollowUpEmailService { Allowed = () => false, Generate = (_, _) => { calls++; return Task.FromResult(""); } };
        Assert.Null(await blocked.DraftAsync(Recap(), "t", "en"));
        Assert.Equal(0, calls);
        Assert.NotNull(blocked.Error);
        var failing = new FollowUpEmailService { Allowed = () => true, Generate = (_, _) => throw new HttpRequestException("boom") };
        Assert.Null(await failing.DraftAsync(Recap(), "t", "en"));
        Assert.NotNull(failing.Error);
    }

    [Fact]
    public void WritingStyle_IsSealedPerAccount()
    {
        var root = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"));
        try
        {
            var store = new WritingStyleStore(scope => Path.Combine(root, scope));
            store.Load("a");
            store.Add("Hey team, quick recap from today: we're shipping Friday. Cheers, Rayan");
            store.Add("ok");
            Assert.Single(store.Samples);
            Assert.Equal(uniffi.meeting_flow_core.WritingFormality.Casual, store.Profile.formality);
            var reopened = new WritingStyleStore(scope => Path.Combine(root, scope));
            reopened.Load("a");
            Assert.Equal(store.Samples, reopened.Samples);
            reopened.Load("b");
            Assert.Empty(reopened.Samples);
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, recursive: true); }
    }

    // ── Export ────────────────────────────────────────────────

    [Fact]
    public void Export_CarriesReviewedActions_AndOnlyGoesToSlackOrNotion()
    {
        var recap = Recap();
        recap = recap with
        {
            Actions = recap.Actions.Select(a => a with { Review = new MeetingActionReview("Send deck", "Sam", "Fri", true) }).ToList(),
            FollowUpDraft = "Subject: S\n\nBody text",
        };
        var export = MeetingNotesExporter.Export(recap, "Pricing", DateTime.UtcNow, 30);
        Assert.Equal(30u, export.durationMinutes);
        Assert.True(Assert.Single(export.actions).completed);
        Assert.Equal("Body text", export.followUp);

        Assert.Null(MeetingNotesExporter.Request(MeetingNotesExporter.Destination.Slack, export, "", "https://evil.example.com/services/T/B/x"));
        using var slack = MeetingNotesExporter.Request(MeetingNotesExporter.Destination.Slack, export, "", "https://hooks.slack.com/services/T000/B000/XXXXXXXXXXXX")!;
        Assert.Equal("hooks.slack.com", slack.RequestUri!.Host);
        Assert.False(slack.Headers.Contains("Authorization"));
        using var notion = MeetingNotesExporter.Request(MeetingNotesExporter.Destination.Notion, export, "secret_x", "00000000-0000-0000-0000-000000000000")!;
        Assert.Equal("https://api.notion.com/v1/pages", notion.RequestUri!.ToString());
        Assert.Equal("Bearer secret_x", notion.Headers.GetValues("Authorization").Single());
        Assert.Equal(CoreMethods.NotionApiVersion(), notion.Headers.GetValues("Notion-Version").Single());
    }

    [Fact]
    public void ExportErrorDetail_ReadsServiceMessage()
    {
        Assert.Equal("Could not find page", MeetingNotesExporter.ErrorDetail("""{"message":"Could not find page"}"""));
        Assert.Equal("no_service", MeetingNotesExporter.ErrorDetail("no_service"));
    }

    // ── Search ────────────────────────────────────────────────

    [Fact]
    public void SearchDocument_HasNotesAndSpokenTurns_ButNotAiAnswers()
    {
        var session = Session(Recap());
        var doc = MeetingSearchService.Document(session, "Pricing review");
        Assert.Contains(doc.passages, p => p.field == CoreMeetingSearchField.Notes && p.text == "Send revised deck");
        Assert.Contains(doc.passages, p => p.field == CoreMeetingSearchField.Transcript && p.text.StartsWith("Sam will"));
        Assert.DoesNotContain(doc.passages, p => p.text.Contains("kubernetes"));
    }

    [Fact]
    public void Search_FindsSpokenWords_AndForgetsDeletedMeetings()
    {
        var service = new MeetingSearchService();
        var session = Session(Recap());
        service.Refresh([session]);
        var hit = service.Search("revised deck ").First();
        Assert.Equal(session.Id.ToString(), hit.meetingId);
        Assert.Empty(service.Search("kubernetes "));
        service.Refresh([]);
        Assert.Empty(service.Search("revised deck "));
    }

    [Fact]
    public void Snippet_NamesSpeakerAndTime_LikeMacOs()
    {
        var hit = new CoreMeetingSearchHit(meetingId: "m", score: 1, field: CoreMeetingSearchField.Transcript, snippet: "the budget was approved",
            speaker: "Speaker", offsetSeconds: 252, matchCount: 1);
        Assert.Equal("Speaker · 4:12 — the budget was approved", MeetingSearchService.Snippet(hit));
    }
}
