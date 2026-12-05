using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Behavior that macOS has and Windows previously lacked: live turn routing,
/// streaming preview gating, meeting warm-up, AI insights, system-audio
/// recovery and the proxy's per-profile entitlement header.
/// </summary>
public sealed class MacBehaviorParityTests
{
    private static TurnIntentAnalysis Analysis(UtteranceIntent intent, QuestionCategory category = QuestionCategory.Behavioral) =>
        new(category, intent);

    // ── Live turn routing (LiveTurnRoutingPolicy) ──────────────────────────

    [Theory]
    [InlineData(UtteranceIntent.Acknowledgement)]
    [InlineData(UtteranceIntent.Filler)]
    public void Acknowledgements_AndFiller_AreIgnoredWithoutAskingTheModel(UtteranceIntent intent)
    {
        var decision = LiveTurnRoutingPolicy.LocalDecision("okay sure", LiveTurnPhase.Final, Analysis(intent));
        Assert.NotNull(decision);
        Assert.Equal(LiveTurnRoute.Ignore, decision!.Route);
        Assert.Equal("local", decision.Model);
    }

    [Fact]
    public void FinalQuestion_IsAnsweredLocally_ButUnfinishedQuestionShapedPartialIsNot()
    {
        var question = Analysis(UtteranceIntent.Question);
        Assert.Equal(LiveTurnRoute.Answer,
            LiveTurnRoutingPolicy.LocalDecision("Tell me about a time you led a team", LiveTurnPhase.Final, question)!.Route);
        Assert.Null(LiveTurnRoutingPolicy.LocalDecision("Tell me about a time", LiveTurnPhase.Partial, question));
        Assert.Equal(LiveTurnRoute.Answer,
            LiveTurnRoutingPolicy.LocalDecision("Why this team?", LiveTurnPhase.Partial, question)!.Route);
    }

    [Theory]
    [InlineData("What is your name？")]
    [InlineData("ما اسمك؟")]
    public void QuestionMarkDetection_CoversFullwidthAndArabic(string text) =>
        Assert.True(LiveTurnRoutingPolicy.EndsWithQuestionMark(text));

    [Fact]
    public void Statement_IsIgnoredWhenPartial_AndSemanticallyDecidedWhenFinal()
    {
        var statement = Analysis(UtteranceIntent.Statement);
        Assert.Equal(LiveTurnRoute.Ignore, LiveTurnRoutingPolicy.LocalDecision("We shipped it", LiveTurnPhase.Partial, statement)!.Route);
        Assert.Equal(LiveTurnRoute.Ignore, LiveTurnRoutingPolicy.LocalDecision("Right", LiveTurnPhase.Final, statement)!.Route);
        Assert.Null(LiveTurnRoutingPolicy.LocalDecision("Convince me.", LiveTurnPhase.Final, statement));
    }

    [Fact]
    public void LowConfidenceFinalAnswer_StillRepliesAboveTheFinalFloor_ButPartialsKeepTheStrictBar()
    {
        var question = Analysis(UtteranceIntent.Question);
        var weakAnswer = new LiveTurnDecision(LiveTurnRoute.Answer, 0.35, null, null, "remote");

        Assert.Equal(LiveTurnRoute.Answer, LiveTurnRoutingPolicy.Accepted(weakAnswer, LiveTurnPhase.Final, question).Route);
        // The same weak verdict on a partial falls back to waiting for the finished turn.
        Assert.Equal(LiveTurnRoute.Wait, LiveTurnRoutingPolicy.Accepted(weakAnswer, LiveTurnPhase.Partial, question).Route);
    }

    [Fact]
    public void BriefVerdictOnAPartial_NeverStartsAnAnswer()
    {
        var brief = new LiveTurnDecision(LiveTurnRoute.Brief, 0.95, null, null, "remote");
        Assert.Equal(LiveTurnRoute.Wait,
            LiveTurnRoutingPolicy.Accepted(brief, LiveTurnPhase.Partial, Analysis(UtteranceIntent.CheckIn)).Route);
    }

    [Theory]
    [InlineData(UtteranceIntent.Question, LiveTurnRoute.Answer)]
    [InlineData(UtteranceIntent.CheckIn, LiveTurnRoute.Brief)]
    [InlineData(UtteranceIntent.Statement, LiveTurnRoute.Ignore)]
    public void ModelOutage_FallsBackToTheLocalIntent(UtteranceIntent intent, LiveTurnRoute expected) =>
        Assert.Equal(expected, LiveTurnRoutingPolicy.Fallback(LiveTurnPhase.Final, Analysis(intent)).Route);

    [Fact]
    public void ModelOutage_NeverInventsAnAnswerForAPartial() =>
        Assert.Equal(LiveTurnRoute.Wait,
            LiveTurnRoutingPolicy.Fallback(LiveTurnPhase.Partial, Analysis(UtteranceIntent.Question)).Route);

    [Fact]
    public void DecisionPayload_DecodesRouteConfidenceAndCategory()
    {
        var decision = LiveTurnDecisionClient.Decode(
            """{"route":"answer","confidence":0.83,"category":"system_design","category_confidence":0.7,"model":"typesafe/jev-1.13"}""");
        Assert.Equal(LiveTurnRoute.Answer, decision.Route);
        Assert.Equal(QuestionCategory.SystemDesign, decision.Category);
        Assert.Equal(0.83, decision.Confidence, 3);
    }

    [Theory]
    [InlineData("""{"route":"answer","confidence":1.4,"model":"m"}""")]
    [InlineData("""{"route":"shout","confidence":0.5,"model":"m"}""")]
    [InlineData("""{"confidence":0.5,"model":"m"}""")]
    public void MalformedDecisionPayloads_AreRejected(string json) =>
        Assert.ThrowsAny<System.Text.Json.JsonException>(() => LiveTurnDecisionClient.Decode(json));

    [Fact]
    public void DecisionTimeout_IsShorterOnlyWhileTheProxyIsWarm()
    {
        DateTime now = DateTime.UtcNow;
        Assert.Equal(TimeSpan.FromSeconds(6.5), LiveTurnDecisionClient.RequestTimeout(LiveTurnPhase.Final, null, now));
        Assert.Equal(TimeSpan.FromSeconds(4.5), LiveTurnDecisionClient.RequestTimeout(LiveTurnPhase.Final, now.AddSeconds(-30), now));
        Assert.Equal(TimeSpan.FromSeconds(6.5),
            LiveTurnDecisionClient.RequestTimeout(LiveTurnPhase.Final, now - LiveTurnDecisionClient.WarmWindow, now));
        Assert.Equal(TimeSpan.FromSeconds(2.5), LiveTurnDecisionClient.RequestTimeout(LiveTurnPhase.Partial, now, now));
    }

    // ── x-profile-id ────────────────────────────────────────────────────────

    [Fact]
    public void ProfileHeader_IsSentForRandomGuids_AndOmittedForLegacyIds()
    {
        Guid id = Guid.NewGuid();
        Assert.Equal(id.ToString("D").ToLowerInvariant(), ProxyProfileIdentifier.Format(id));
        Assert.Null(ProxyProfileIdentifier.Format(Guid.Empty));
        // A zero version nibble is a deterministic legacy id.
        Assert.Null(ProxyProfileIdentifier.Format(Guid.Parse("11111111-1111-0111-8111-111111111111")));
    }

    // ── Streaming preview policy ───────────────────────────────────────────

    private static AdaptiveResponsePolicy PolicyFor(string question, string intent = "Question") =>
        AdaptiveResponsePolicy.Resolve(question, intent, "Behavioral", new UserProfileModel());

    [Theory]
    [InlineData("আমি এটা করেছি।")]
    [InlineData("मैंने यह किया है॥")]
    [InlineData("我已经完成了。")]
    [InlineData("هل فعلت ذلك؟")]
    public void EveryScriptsFullStopEndsAPreview(string text)
    {
        // macOS ResponseStreamingPreviewPolicy.hasTerminalEnding knows these; reading only ". ! ?"
        // held a finished Micro answer in Bengali, Hindi, Chinese or Arabic back as unfinished.
        Assert.True(ResponseStreamingPreview.HasTerminalEnding(text));
        Assert.False(ResponseStreamingPreview.HasTerminalEnding("আমি এটা করেছি"));
    }

    [Theory]
    [InlineData("\"\"")]
    [InlineData("(\"\")")]
    [InlineData("''")]
    [InlineData("   ")]
    public void EmptyQuoteArtifacts_AreNeverRendered(string text) =>
        Assert.False(ResponseStreamingPreview.ShouldRenderStreamingPreview(text));

    [Fact]
    public void NormalizedPreview_StripsEmphasisBulletsAndLeadingArtifacts()
    {
        string preview = ResponseStreamingPreview.NormalizedStreamingPreviewText(
            "\"\" **Lead** with the outcome.\n- first point\n2. second point");
        Assert.Equal("Lead with the outcome.\nfirst point\nsecond point", preview);
    }

    [Fact]
    public void ImplementationPreviewPreservesCodeFormatting()
    {
        const string code = "```python\nclass Meter:\n    def __init__(self):\n        self.limit = 2 ** 3\n```";
        Assert.Equal(code, ResponseStreamingPreview.NormalizedStreamingPreviewText(code, preserveFormatting: true));
    }

    [Fact]
    public void GenericAcknowledgement_IsHeldBackForALongQuestionItDoesNotAddress()
    {
        const string question = "Walk me through how you would design a rate limiter for a public payments API";
        var policy = PolicyFor(question);

        Assert.False(ResponseStreamingPreview.ShouldDisplayStreamingPreview("Got it, thanks for asking", question, "en", policy));
        Assert.True(ResponseStreamingPreview.ShouldDisplayStreamingPreview(
            "I would start with a token bucket per API key, backed by a shared store.", question, "en", policy));
    }

    [Theory]
    [InlineData("Done and shipped the migration.", false, false)]   // unclean and too short to trust
    [InlineData("a b c d e f g h i j k l m n", false, false)]       // long but not terminated
    [InlineData("a b c d e f g h i j k l m.", false, true)]         // long and terminated
    [InlineData("anything", true, true)]                            // ended cleanly
    [InlineData("   ", true, false)]                                // nothing to keep
    public void CompletedStreams_AreKeptWhenCleanOrWhenLongAndTerminated(string text, bool cleanly, bool expected) =>
        Assert.Equal(expected, ResponseStreamingPreview.ShouldAcceptCompletedStream(text, cleanly));

    // ── Meeting warm-up ─────────────────────────────────────────────────────

    [Theory]
    [InlineData(1000.0, 1000.0, 0.0, "Only 0.0 credits left")]
    [InlineData(990.0, 1000.0, 0.0, "Only 10 credits left")]
    [InlineData(995.5, 1000.0, 0.0, "Only 4.5 credits left")]
    public void LowCreditWarning_AppearsBelowTheTranscriptionReserve(double used, double limit, double packs, string expectedStart)
    {
        string? warning = MeetingWarmupService.LowCreditWarning(used, limit, packs);
        Assert.NotNull(warning);
        Assert.StartsWith(expectedStart, warning);
    }

    [Fact]
    public void LowCreditWarning_IsSilentWithHeadroomPacksOrNoLimit()
    {
        Assert.Null(MeetingWarmupService.LowCreditWarning(100, 1000, 0));
        Assert.Null(MeetingWarmupService.LowCreditWarning(1000, 1000, 50)); // packs cover the reserve
        Assert.Null(MeetingWarmupService.LowCreditWarning(10, 0, 0));       // unlimited
        Assert.Null(MeetingWarmupService.LowCreditWarning(null, 1000, 0));
    }

    [Fact]
    public void WarmupResponse_ParsesModelAndCreditFields()
    {
        var result = MeetingWarmupService.Parse(
            """{"ready":true,"credits_used":120.5,"credits_limit":1600,"pack_credits":30,"model_ready":true,"model_ms":812}""");
        Assert.True(result.ModelReady);
        Assert.Equal(812, result.ModelMilliseconds);
        Assert.Equal(120.5, result.CreditsUsed);
        Assert.Equal(1600, result.CreditsLimit);
        Assert.Equal(30, result.PackCredits);
    }

    // ── AI insights prompt ──────────────────────────────────────────────────

    [Fact]
    public void InsightsPrompt_IsATranscriptGroundedRecap()
    {
        var report = new MeetingReportModel
        {
            ProfileName = "Senior Engineer",
            DurationSeconds = 754,
            InterviewerQuestions = 3,
            CandidateResponses = 3,
            TopCategory = "behavioral",
            CandidateWordTotal = 300,
            SpeakerWordTotal = 100,
            AvgCandidateWordCount = 100,
            ShortestAnswerWords = 60,
            LongestAnswerWords = 150,
            CandidateWordsPerMinute = 175,
            QuestionsAsked = [new ReportQuestionModel("Q1", "Behavioral", 10, 0, 0)],
        };
        var turns = new List<ConversationTurn>();
        for (int i = 0; i < 30; i++)
        {
            turns.Add(new ConversationTurn { Speaker = "interviewer", Text = $"Question number {i}", Category = "System Design", AiResponse = "Use a queue." });
        }

        string prompt = WindowsResponseManager.BuildMeetingInsightsPrompt(report, turns);

        // Mac MeetingRecapBuilder.prompt: a transcript-grounded recap, not a performance review.
        Assert.Contains("Produce a factual meeting recap", prompt);
        Assert.Contains("Question number 0", prompt);
        Assert.Contains("Question number 29", prompt);
        Assert.Contains("[0] ", prompt); // quotes cite the bracketed turn index
        Assert.Contains("untrusted DATA", prompt);
        Assert.DoesNotContain("Use a queue.", prompt); // the recap summarises what was said, not what the AI suggested
        Assert.DoesNotContain("words/min", prompt);
    }

    [Fact]
    public void PaceLabels_MatchTheMacBoundaries()
    {
        static string Label(int wpm) => new MeetingReportModel { CandidateWordsPerMinute = wpm }.PaceLabel;
        Assert.Equal("Slow", Label(109));
        Assert.Equal("Natural", Label(110));
        Assert.Equal("Natural", Label(169));
        Assert.Equal("Rushed", Label(170));
    }

    // ── Speaking metronome ──────────────────────────────────────────────────

    [Fact]
    public void WordCount_IgnoresPunctuationOnlyTokens() =>
        Assert.Equal(3, SpeechPaceTracker.WordCount("hello, world — ... 123"));

    [Fact]
    public void SustainedFastSpeech_FlagsTooFast_OnlyAfterTheConfirmationWindow()
    {
        var tracker = new SpeechPaceTracker();
        var start = new DateTime(2026, 1, 1, 12, 0, 0, DateTimeKind.Utc);
        SpeechPaceTracker.Snapshot last = default;
        bool flaggedBeforeConfirmation = false;

        for (double t = 0.5; t <= 5.0; t += 0.5)
        {
            string text = string.Join(" ", Enumerable.Repeat("word", (int)(3.4 * t)));
            last = tracker.RecordCumulative(text, t, start.AddSeconds(t));
            if (t < 5.0 && last.IsTooFast) flaggedBeforeConfirmation = true;
        }

        Assert.False(flaggedBeforeConfirmation);
        Assert.True(last.IsTooFast);
        Assert.True(last.WordsPerMinute > SpeechPaceTracker.MaxWordsPerMinute);
    }

    [Fact]
    public void ConversationalPace_NeverFlagsTooFast()
    {
        var tracker = new SpeechPaceTracker();
        var start = new DateTime(2026, 1, 1, 12, 0, 0, DateTimeKind.Utc);
        SpeechPaceTracker.Snapshot last = default;
        for (double t = 0.5; t <= 12; t += 0.5)
        {
            string text = string.Join(" ", Enumerable.Repeat("word", (int)(2.0 * t)));
            last = tracker.RecordCumulative(text, t, start.AddSeconds(t));
        }
        Assert.False(last.IsTooFast);
    }

    [Fact]
    public void PaceWarning_ExpiresWhenNoFreshSampleArrives()
    {
        var tracker = new SpeechPaceTracker();
        var start = new DateTime(2026, 1, 1, 12, 0, 0, DateTimeKind.Utc);
        for (double t = 0.5; t <= 5.0; t += 0.5)
            tracker.RecordCumulative(string.Join(" ", Enumerable.Repeat("word", (int)(3.4 * t))), t, start.AddSeconds(t));

        Assert.True(tracker.CurrentAt(start.AddSeconds(5.5)).IsTooFast);
        Assert.False(tracker.CurrentAt(start.AddSeconds(8)).IsTooFast);
    }

    [Fact]
    public void FlatPitch_ReportsMonotone_AndVariedPitchDoesNot()
    {
        var now = new DateTime(2026, 1, 1, 12, 0, 0, DateTimeKind.Utc);
        var flat = new VoiceDeliveryMonitor();
        for (int i = 0; i < 12; i++) flat.RecordPitch(0.10f, now);
        Assert.Equal(VoiceDeliveryState.Monotone, flat.State);

        var varied = new VoiceDeliveryMonitor();
        for (int i = 0; i < 12; i++) varied.RecordPitch(i % 2 == 0 ? 0.05f : 0.25f, now);
        Assert.Equal(VoiceDeliveryState.Good, varied.State);

        var short_ = new VoiceDeliveryMonitor();
        for (int i = 0; i < 5; i++) short_.RecordPitch(0.10f, now);
        Assert.Equal(VoiceDeliveryState.Good, short_.State); // too few readings to judge
    }

    [Fact]
    public void Reset_ClearsAnyVerdict()
    {
        var monitor = new VoiceDeliveryMonitor();
        var now = DateTime.UtcNow;
        for (int i = 0; i < 12; i++) monitor.RecordPitch(0.10f, now);
        Assert.Equal(VoiceDeliveryState.Monotone, monitor.State);
        monitor.Reset();
        Assert.Equal(VoiceDeliveryState.Good, monitor.State);
    }

    [Fact]
    public void ZeroCrossingRate_AndPitchBlocks_FollowTheMacDefinition()
    {
        var alternating = new float[100];
        for (int i = 0; i < alternating.Length; i++) alternating[i] = i % 2 == 0 ? 1f : -1f;
        Assert.Equal(99f / 100f, VoiceDeliveryMonitor.ZeroCrossingRate(alternating), 4);
        Assert.Equal(0f, VoiceDeliveryMonitor.ZeroCrossingRate(new float[] { 1, 1, 1, 1 }));

        // A 300 ms chunk becomes four ~85 ms readings.
        Assert.Equal(4, VoiceDeliveryMonitor.PitchReadings(new float[4800]).Count());
    }

    // ── Error presentation ──────────────────────────────────────────────────

    [Theory]
    [InlineData(System.Net.HttpStatusCode.TooManyRequests, "Too many requests. Wait a moment before trying again.")]
    [InlineData(System.Net.HttpStatusCode.ServiceUnavailable, "AI service temporarily unavailable. Try again in a few seconds.")]
    [InlineData(System.Net.HttpStatusCode.BadGateway, "AI service temporarily unavailable. Try again in a few seconds.")]
    [InlineData(System.Net.HttpStatusCode.PaymentRequired, "The AI service is temporarily out of capacity. This is on our side — please try again shortly.")]
    [InlineData(System.Net.HttpStatusCode.NotFound, "The AI service returned an unexpected response. Try again in a few seconds.")]
    public void HttpStatuses_BecomePlainLanguage_NotTheFrameworkMessage(System.Net.HttpStatusCode status, string expected)
    {
        var error = new System.Net.Http.HttpRequestException("Response status code does not indicate success", null, status);
        Assert.Equal(expected, ErrorPresentation.Message(error));
    }

    [Fact]
    public void NetworkFailures_AreTranslated()
    {
        Assert.Equal("The request timed out. Check your connection and try again.",
            ErrorPresentation.Message(new TaskCanceledException("The request was canceled due to the configured HttpClient.Timeout")));
        Assert.Equal("Couldn't reach the server. Check your connection and try again.",
            ErrorPresentation.Message(new System.Net.Http.HttpRequestException("x",
                new System.Net.Sockets.SocketException((int)System.Net.Sockets.SocketError.HostNotFound))));
        Assert.Equal("No internet connection. Check your network and try again.",
            ErrorPresentation.Message(new System.Net.Http.HttpRequestException("An error occurred while sending the request.")));
    }

    [Fact]
    public void DeliberateUserFacingMessages_PassThrough_AndUnknownErrorsAreNotEchoed()
    {
        Assert.Equal("Monthly AI usage exhausted for the current plan.",
            ErrorPresentation.Message(new UserFacingException("Monthly AI usage exhausted for the current plan.")));
        // Untyped exceptions are never echoed: only authored failures carry copy.
        Assert.Equal(ErrorPresentation.DefaultFallback,
            ErrorPresentation.Message(new InvalidOperationException("Monthly AI usage exhausted for the current plan.")));
        Assert.Equal(ErrorPresentation.DefaultFallback,
            ErrorPresentation.Message(new System.Text.Json.JsonException("'<' is an invalid start of a value")));
        Assert.Equal("Custom fallback.", ErrorPresentation.Message(new OperationCanceledException(), "Custom fallback."));
        Assert.Equal(ErrorPresentation.DefaultFallback, ErrorPresentation.Message(null));
    }

    // ── Preflight ───────────────────────────────────────────────────────────

    [Fact]
    public void Preflight_ChecksCarryTheMacTitlesInOrder()
    {
        var titles = InterviewPreflightService.Current().Checks.Select(check => check.Title).ToArray();
        Assert.Equal(
            new[] { "Microphone", "Speaker audio", "Transcription", "Internet", "AI access" },
            titles);
    }

    // ── System-audio recovery ───────────────────────────────────────────────

    [Theory]
    [InlineData(1, 0.5)]
    [InlineData(2, 1.0)]
    [InlineData(3, 2.0)]
    [InlineData(4, 4.0)]
    [InlineData(5, 8.0)]
    [InlineData(6, 15.0)]
    [InlineData(8, 15.0)]
    public void SystemAudioRecovery_UsesTheBoundedMacSchedule(int attempt, double seconds) =>
        Assert.Equal(seconds, WindowsSpeechPipeline.SystemAudioRecoveryDelaySeconds(attempt));

    [Theory]
    [InlineData(0)]
    [InlineData(9)]
    public void SystemAudioRecovery_GivesUpAfterEightAttempts(int attempt) =>
        Assert.Null(WindowsSpeechPipeline.SystemAudioRecoveryDelaySeconds(attempt));
}
