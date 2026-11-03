using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Captured-wire protocol and latency-policy parity with the macOS Flux path.
/// These fixtures intentionally use the provider's real TurnInfo envelope: an
/// invented top-level Update shape previously allowed a silent integration to
/// look correct.
/// </summary>
public sealed class DeepgramFluxParityTests
{
    public readonly record struct LifecycleCase(string EventName, string Expected);
    public readonly record struct ModelCase(string Language, string Expected);
    public readonly record struct CommitDelayCase(
        bool Interviewer,
        string Text,
        UtteranceIntent Intent,
        double Expected);
    public readonly record struct SilenceCase(
        MeetingFlow.WinUI.ViewModels.OverlayViewModel.SilenceGateContext Context,
        bool Expected);

    [Fact]
    public void Parser_ReadsEventFromTurnInfoEnvelope()
    {
        const string captured = """
            {"type":"TurnInfo","request_id":"019ff42a","event":"Update","turn_index":0,"transcript":"So how would you","words":[{"word":"So","confidence":1.0}],"end_of_turn_confidence":0.0053}
            """;

        var parsed = DeepgramFluxProtocol.Parse(captured);

        Assert.NotNull(parsed);
        Assert.Equal(
            (DeepgramFluxEventType.Draft, "So how would you"),
            (parsed.Type, parsed.Text));
        Assert.Null(DeepgramFluxProtocol.Parse("{\"type\":\"Update\",\"transcript\":\"wrong shape\"}"));
    }

    public static TheoryData<LifecycleCase> LifecycleCases => new()
    {
        new("StartOfTurn", "TurnStarted"),
        new("TurnResumed", "TurnResumed"),
        new("EagerEndOfTurn", "EagerEnd"),
        new("EndOfTurn", "TurnEnded")
    };

    [Theory]
    [MemberData(nameof(LifecycleCases))]
    public void Parser_PreservesDistinctTurnLifecycleEvents(LifecycleCase testCase)
    {
        string transcript = testCase.EventName is "StartOfTurn" or "TurnResumed"
            ? string.Empty
            : ",\"transcript\":\"How would you scale this?\"";
        var parsed = DeepgramFluxProtocol.Parse(
            $"{{\"type\":\"TurnInfo\",\"event\":\"{testCase.EventName}\"{transcript}}}");

        Assert.NotNull(parsed);
        Assert.Equal(testCase.Expected, parsed.Type.ToString());
    }

    [Fact]
    public void Parser_DoesNotTreatEndOfTurnConfidenceAsWordConfidence()
    {
        var parsed = DeepgramFluxProtocol.Parse(
            "{\"type\":\"TurnInfo\",\"event\":\"EndOfTurn\",\"transcript\":\"okay sure\",\"end_of_turn_confidence\":0.12}");

        Assert.NotNull(parsed);
        Assert.True(parsed.Confidence > 0.5f);
    }

    [Fact]
    public void Parser_AveragesWordConfidenceWhenPresent()
    {
        var parsed = DeepgramFluxProtocol.Parse(
            "{\"type\":\"TurnInfo\",\"event\":\"EndOfTurn\",\"transcript\":\"yes no\",\"words\":[{\"word\":\"yes\",\"confidence\":0.4},{\"word\":\"no\",\"confidence\":0.6}]}");

        Assert.NotNull(parsed);
        Assert.Equal(0.5f, parsed.Confidence, precision: 4);
    }

    [Fact]
    public void Parser_SurfacesProviderReadinessFrame()
    {
        var parsed = DeepgramFluxProtocol.Parse(
            "{\"type\":\"Connected\",\"request_id\":\"019ff42a\",\"sequence_id\":0}");

        Assert.NotNull(parsed);
        Assert.Equal(DeepgramFluxEventType.Connected, parsed.Type);
    }

    [Fact]
    public void RelayUri_UsesOnlyAuthenticatedMeetingFlowRelay()
    {
        Uri uri = DeepgramFluxEngine.RelayUri(FluxAudioLane.SystemAudio, "bn-BD");

        Assert.Equal(
            ("wss", "rapewbvtyyscdjrmpqxc.supabase.co", "/functions/v1/flux-relay"),
            (uri.Scheme, uri.Host, uri.AbsolutePath));
        Assert.Contains("lane=system-audio", uri.Query);
        Assert.Contains("language=bn", uri.Query);
        Assert.DoesNotContain("deepgram.com", uri.AbsoluteUri);
        Assert.DoesNotContain("key", uri.Query, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void RelayUri_OnlyLanesThatLabelOtherPeopleAskForDiarization()
    {
        Assert.Contains("diarization=1", DeepgramFluxEngine.RelayUri(FluxAudioLane.SystemAudio, "en", "soniox").Query);
        Assert.DoesNotContain("diarization", DeepgramFluxEngine.RelayUri(FluxAudioLane.Microphone, "en", "soniox").Query);
        Assert.Contains("diarization=1", DeepgramFluxEngine.RelayUri(FluxAudioLane.Microphone, "en", "soniox", diarizeSpeakers: true).Query);
    }

    [Fact]
    public void RelayUri_SelectsSonioxOnlyWhenChosen()
    {
        Uri soniox = DeepgramFluxEngine.RelayUri(FluxAudioLane.Microphone, "en", "soniox");
        Uri flux = DeepgramFluxEngine.RelayUri(FluxAudioLane.Microphone, "en", "deepgram_flux");

        Assert.Contains("engine=soniox", soniox.Query);
        Assert.Equal("rapewbvtyyscdjrmpqxc.supabase.co", soniox.Host);
        Assert.DoesNotContain("soniox.com", soniox.AbsoluteUri);
        Assert.DoesNotContain("engine=", flux.Query);
    }

    [Fact]
    public void SonioxRelayFrames_ParseAsFluxTurns()
    {
        // Exact frames the relay emits for a Soniox lane (flux-relay/soniox.ts).
        var ended = DeepgramFluxProtocol.Parse(
            """{"type":"TurnInfo","event":"EndOfTurn","turn_index":0,"transcript":"What would you do?","confidence":0.91}""");
        Assert.NotNull(ended);
        Assert.Equal(DeepgramFluxEventType.TurnEnded, ended.Type);
        Assert.Equal("What would you do?", ended.Text);
    }

    public static TheoryData<ModelCase> ModelCases => new()
    {
        new("en", "flux-general-en"),
        new("en-US", "flux-general-en"),
        new("bn", "flux-general-multi")
    };

    [Theory]
    [MemberData(nameof(ModelCases))]
    public void ModelSelection_MatchesMacLanguagePolicy(ModelCase testCase)
    {
        Assert.Equal(testCase.Expected, DeepgramFluxEngine.ModelFor(testCase.Language));
    }

    [Fact]
    public void FluxFrames_UseProviderRecommendedEightyMilliseconds()
    {
        Assert.Equal(1_280, DeepgramFluxEngine.RecommendedFrameSampleCount);
    }

    [Fact]
    public void PartialWindow_IsBoundedAndKeepsNewestCoherentSuffix()
    {
        float[] samples = Enumerable.Range(0, 20).Select(value => (float)value).ToArray();

        float[] window = WindowsSpeechPipeline.SelectPartialWindow(new(samples, 8));

        Assert.Equal(Enumerable.Range(12, 8).Select(value => (float)value), window);
        Assert.Equal(8.0, AppConfig.MaxPartialAudioSeconds);
    }

    [Fact]
    public void NovaPartials_UseLocalCadenceThenBoundedCloudFallback()
    {
        var local = WindowsSpeechPipeline.ResolveStreamingPartialPolicy(new(
            UsesBatchNova: true,
            IsLocalDraftLaneAvailable: true));
        Assert.Equal(
            new WindowsSpeechPipeline.StreamingPartialPolicy(0.3, 0.3, 8.0, null),
            local);

        var fallback = WindowsSpeechPipeline.ResolveStreamingPartialPolicy(new(
            UsesBatchNova: true,
            IsLocalDraftLaneAvailable: false));
        Assert.Equal(
            new WindowsSpeechPipeline.StreamingPartialPolicy(1.0, 2.4, 4.0, 4),
            fallback);
        Assert.Equal(0.5, AppConfig.SubscriptionReadinessWaitSeconds);
    }

    [Theory]
    [InlineData(true, true, false)]   // Nova finals, local drafts working → draft locally.
    [InlineData(true, false, true)]   // Local draft lane has failed → bounded Nova drafts.
    [InlineData(false, true, false)]
    [InlineData(false, false, false)]
    public void DraftLaneChoiceMatchesTheCadenceThatWasPlannedForIt(
        bool usesBatchNova,
        bool isLocalDraftLaneAvailable,
        bool expectsNovaDrafts)
    {
        var context = new WindowsSpeechPipeline.DraftLaneContext(
            usesBatchNova,
            isLocalDraftLaneAvailable);

        Assert.Equal(expectsNovaDrafts, WindowsSpeechPipeline.ShouldDraftWithNova(context));

        // The metered per-segment cap belongs to the Nova lane and only to it. When the
        // executor drafted with Nova while the policy handed out the unmetered local
        // cadence, the speaker's live text stopped after four partials and stayed frozen
        // for the rest of the question.
        var policy = WindowsSpeechPipeline.ResolveStreamingPartialPolicy(context);
        Assert.Equal(expectsNovaDrafts, policy.MaximumRequestsPerSegment is not null);
    }

    public static TheoryData<CommitDelayCase> CommitDelayCases => new()
    {
        new(true, "How would you scale this?", UtteranceIntent.Question, 0.35),
        new(true, "How would you scale this", UtteranceIntent.Question, 1.2),
        new(false, "How would you scale this?", UtteranceIntent.Question, 1.2),
        new(true, "Really?", UtteranceIntent.CheckIn, 1.2)
    };

    [Theory]
    [MemberData(nameof(CommitDelayCases))]
    public void CompletedQuestionCommitDelay_MatchesMacPolicy(CommitDelayCase testCase)
    {
        Assert.Equal(
            testCase.Expected,
            WindowsSpeechPipeline.PostFinalCommitDelaySeconds(new(
                testCase.Interviewer,
                testCase.Text,
                testCase.Intent)),
            precision: 3);
    }

    [Fact]
    public void SpeculativeQuestionPolicy_MatchesMacThresholdAndSimilarity()
    {
        Assert.True(WindowsResponseManager.IsLikelyQuestion(
            "How would you approach scaling this service safely under peak load"));
        Assert.False(WindowsResponseManager.IsLikelyQuestion(
            "I would approach scaling this service safely under peak load"));

        double closeMatch = WindowsResponseManager.JaccardWordSimilarity(
            "How would you approach scaling this service safely under peak load",
            "How would you approach scaling this service safely under peak load today");
        Assert.True(closeMatch >= AppConfig.SpeculativeSimilarityThreshold);
    }

    [Fact]
    public void ResponseBudgetsAndRetryPlan_UseSharedMacPolicy()
    {
        var profile = UserProfileModel.CreateDefault();
        var policy = AdaptiveResponsePolicy.Resolve(
            "How would you design a globally distributed rate limiter?",
            "Question",
            "System Design",
            profile);
        var model = CoreMappings.ParseGeminiModel(AppConfig.PrimaryGeminiModel);
        var category = CoreMappings.ParseQuestionCategory("System Design");

        uint live = uniffi.meeting_flow_core.MeetingFlowCoreMethods.LiveTokenBudget(
            model,
            policy.Core,
            category);
        uint retry = uniffi.meeting_flow_core.MeetingFlowCoreMethods.QualityRetryTokenBudget(
            model,
            policy.Core,
            category);

        // Standard design answers reserve 320 text tokens and 200 diagram
        // tokens, matching the shared Rust and macOS streaming contract.
        Assert.Equal(520u, live);
        Assert.Equal(320u, uniffi.meeting_flow_core.MeetingFlowCoreMethods.LiveTokenBudget(
            model, policy.Core, CoreMappings.ParseQuestionCategory("Technical")));
        // macOS ResponseQualityRetryCoordinator uses the shared live budget;
        // shortening a repair request can reproduce the original truncation.
        Assert.Equal(live, retry);
        // A reply that failed the quality checks is retried on the more accurate
        // model, never stepped down to the fallback.
        Assert.Equal(
            AppConfig.PrimaryGeminiModel,
            uniffi.meeting_flow_core.MeetingFlowCoreMethods.QualityRetryModel(model).ToModelId());
    }

    [Fact]
    public void AlternativeParser_FiltersShortAndDuplicateAnswersLikeMac()
    {
        const string answer = "This is a complete alternative answer with enough useful detail.";
        var parsed = uniffi.meeting_flow_core.MeetingFlowCoreMethods.ParseResponseAlternatives(
            $"tiny\n---\n{answer}\n---\n{answer}!",
            minimumLength: 20);

        Assert.Single(parsed);
        Assert.Equal(answer, parsed[0]);
    }

    [Fact]
    public void Finalizer_RejectsProviderErrorsInsteadOfRenderingTemplateProse()
    {
        var profile = UserProfileModel.CreateDefault();
        var turn = CoreMappings.ToCoreTurn(
            "How would you handle this incident?",
            SpeakerLabel.Interviewer,
            1.0f,
            "en",
            "Situational",
            "Question");

        string finalized = uniffi.meeting_flow_core.MeetingFlowCoreMethods.FinalizeResponseText(
            "ERROR: provider timed out",
            turn,
            profile.ToCoreProfile(),
            priorResponse: null);

        Assert.Empty(finalized);
    }

    public static TheoryData<string[], string> DeltaCases => new()
    {
        { new[] { "id", "empot", "ent" }, "idempotent" },
        { new[] { " at", "-", "least", "-", "once" }, " at-least-once" },
        { new[] { "**id", "empot", "ent**" }, "**idempotent**" },
        { new[] { "你", "好", "世界" }, "你好世界" },
        { new[] { "Hello", ",", " world", "!" }, "Hello, world!" },
        { new[] { "## Plan\n", "- ", "Retry", "\n", "- ", "Commit" }, "## Plan\n- Retry\n- Commit" }
    };

    [Theory]
    [MemberData(nameof(DeltaCases))]
    public void StreamingDeltasPreserveExactProviderBytesLikeMacVerbatimMode(string[] deltas, string expected)
    {
        var accumulated = new System.Text.StringBuilder();
        foreach (var delta in deltas) Assert.Equal(delta, WindowsResponseManager.AppendStreamDelta(accumulated, delta));
        Assert.Equal(expected, accumulated.ToString());
    }

    public static TheoryData<SilenceCase> SilenceGateCases => new()
    {
        new(new(true, false, false, 30.01), true),
        new(new(true, false, false, 30.00), false),
        new(new(true, true, false, 45.00), false),
        new(new(false, false, false, 45.00), false),
        new(new(true, false, true, 45.00), false)
    };

    [Theory]
    [MemberData(nameof(SilenceGateCases))]
    public void SilenceCoach_UsesMacThirtySecondActivityGate(SilenceCase testCase)
    {
        Assert.Equal(
            testCase.Expected,
            MeetingFlow.WinUI.ViewModels.OverlayViewModel.ShouldEnterProlongedSilence(
                testCase.Context));
    }
}
