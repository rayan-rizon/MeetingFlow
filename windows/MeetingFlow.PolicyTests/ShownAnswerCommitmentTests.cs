using MeetingFlow.WinUI.Services;
using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// Windows mirror of macOS ShownAnswerCommitmentTests and the small-talk test in
/// InterviewReplyContractTests. Text the user has been shown is committed: it may be
/// finished or trimmed, never rewritten or removed, unless it contradicts the profile
/// or is not usable. The decisions are the Rust core's; these check that the Windows
/// lifecycle and recovery ladder honour them. What reaches the screen
/// (<c>StreamAccumulator.PreviewShown</c>) lives in WindowsResponseManager, which
/// needs the WinUI build, so it is not covered here.
/// </summary>
public sealed class ShownAnswerCommitmentTests
{
    private const string Sound = "We should ship the migration on Friday because the rollback plan is already tested and the on-call team has signed off on the checklist before the release window opens.";
    private const string Wrong = "The migration reduced incidents by 59% because we tested the rollback plan and checked every release window with the team before we committed.";
    private const string Fixed = "The migration reduced incidents by 35% because we tested the rollback plan and checked every release window with the team before we committed.";

    private static RefinementTurn Turn(string question = "When should we ship the migration?") =>
        new(question, "en", MeetingType.BusinessMeeting, UtteranceIntent.Question,
            QuestionCategory.Technical, ResponseBand.Standard, 20);

    private static RefinementAnswer Answer(string text, bool shown, bool deep = false, bool conflict = false, float substance = 0) =>
        new(text, new ResponseQualityScore(0.85f, 0, 0, 0, 0, substance, 0, 0, 0), deep, conflict, shown);

    private static async Task<(string? Text, int Retries)> Refine(RefinementAnswer input, RefinementTurn? turn = null, string? retry = null)
    {
        var lifecycle = new AnswerLifecycle(); var id = Guid.NewGuid(); lifecycle.Begin(id);
        int retries = 0;
        var result = await lifecycle.RefineAsync(id, new(input, turn ?? Turn(),
            text => Answer(text, input.shownToUser, conflict: text.Contains("59%")),
            _ => { retries++; return Task.FromResult(retry); }));
        return (result?.Text, retries);
    }

    [Fact]
    public async Task AShownAnswerFailingOnlyAStyleGateAsksTheModelForNothingMore()
    {
        var vague = Turn("what about that?");
        var styles = new (string Name, RefinementAnswer Answer, RefinementTurn? Turn)[]
        {
            ("shallow", Answer(Sound, shown: true, deep: true), null),
            ("off topic", Answer("Sure, sounds good", shown: true), null),
            ("ambiguous follow-up", Answer("The Friday release still fits.", shown: true), vague),
        };
        foreach (var (name, shownAnswer, styleTurn) in styles)
        {
            var result = await Refine(shownAnswer, styleTurn, "A completely different rewrite of the answer.");
            Assert.True(result.Retries == 0, $"{name}: shown text is not rewritten for style");
            Assert.True(result.Text == shownAnswer.text, $"{name}: and it is not withheld either");

            var before = await Refine(shownAnswer with { shownToUser = false }, styleTurn, "A completely different rewrite of the answer.");
            Assert.True(before.Retries == 1, $"{name}: nothing shown, so the retry runs as it always did");
        }
    }

    [Fact]
    public async Task AShownAnswerThatContradictsTheProfileStillGetsTheRetryAndAFailedOneIsWithheld()
    {
        var repaired = await Refine(Answer(Wrong, shown: true, conflict: true), retry: Fixed);
        Assert.Equal(1, repaired.Retries);
        Assert.Equal(Fixed, repaired.Text);

        var kept = await Refine(Answer(Wrong, shown: true, conflict: true), retry: Wrong);
        Assert.Null(kept.Text);
    }

    [Fact]
    public async Task AShownAnswerThatIsNotUsableStillGetsTheRetry()
    {
        var result = await Refine(Answer(Sound, shown: true, substance: 0.9f), retry: Sound + " It is settled.");
        Assert.Equal(1, result.Retries);
    }

    [Fact]
    public async Task AShownCutOffAnswerIsTrimmedToItsLastSentenceWithoutARequest()
    {
        var result = await Refine(Answer(Sound + " Then we should move the", shown: true), retry: "unused");
        Assert.Equal(0, result.Retries);
        Assert.Equal(Sound, result.Text);
    }

    [Fact]
    public async Task AShownCutOffAnswerWithNothingCompleteToFallBackOnIsWithheld()
    {
        var result = await Refine(Answer("We should ship the migration on Friday because the", shown: true));
        Assert.Null(result.Text);
    }

    [Fact]
    public async Task AnUnseenCutOffAnswerIsStillWithheldAsBefore()
    {
        var result = await Refine(Answer(Sound + " Then we should move the", shown: false));
        Assert.Null(result.Text);
    }

    [Fact]
    public async Task AReplacementTheRetryWroteIsJudgedAsUnseen()
    {
        const string cutReplacement = "The migration reduced incidents by 35% because we tested the rollback plan and checked every release window with the team before we";
        var result = await Refine(Answer(Wrong, shown: true, conflict: true), retry: cutReplacement);
        Assert.Null(result.Text);
    }

    /// <summary>A correct short small-talk reply reads as shallow; shown, that earns no retry.</summary>
    [Fact]
    public async Task AShortSmallTalkReplyOnlyEarnsTheDepthRetryWhenNothingWasShown()
    {
        var talk = new RefinementTurn("So what are you planning to do this coming weekend, anything fun?", "en",
            MeetingType.Interview, UtteranceIntent.Question, QuestionCategory.SmallTalk, ResponseBand.Short, 8);
        foreach (bool shown in new[] { true, false })
        {
            var lifecycle = new AnswerLifecycle(); var id = Guid.NewGuid(); lifecycle.Begin(id);
            int retries = 0;
            var result = await lifecycle.RefineAsync(id, new(Answer("Nothing big, just resting. You?", shown, deep: true), talk,
                text => Answer(text, shown, deep: false),
                _ => { retries++; return Task.FromResult<string?>("Pretty good, thanks for asking. How about you today?"); }));
            Assert.Equal(shown ? 0 : 1, retries);
            Assert.NotNull(result);
        }
    }

    // ---- The recovery ladder (macOS StreamRecovery) ----

    private const string TwoSentences = "We shipped the migration after testing the rollback plan with every team. The release was stable and we monitored it throughout the window.";

    private static async Task<(string? Text, int Ordinary, int Retry)> Recover(
        AnswerStreamRecovery.State state, uint minWords, string? ordinary = null, string? retry = null)
    {
        var lifecycle = new AnswerLifecycle(); var id = Guid.NewGuid(); lifecycle.Begin(id);
        int ordinaryCalls = 0, retryCalls = 0;
        var result = await lifecycle.RecoverAsync(id, new(state, 12,
            () => { ordinaryCalls++; return Task.FromResult(ordinary); },
            () => { retryCalls++; return Task.FromResult(retry); }, minWords));
        return (result?.Text, ordinaryCalls, retryCalls);
    }

    [Fact]
    public async Task AShownStreamThatEndedUncleanKeepsItsLastWholeSentenceWithoutARequest()
    {
        var state = new AnswerStreamRecovery.State(TwoSentences + " And then we started to", FinishedCleanly: false,
            TimedOut: false, Degenerate: false, PreviewShown: true);
        var result = await Recover(state, 30, ordinary: "unused");
        Assert.Equal(TwoSentences, result.Text);
        Assert.Equal((0, 0), (result.Ordinary, result.Retry));
    }

    [Fact]
    public async Task AnUnseenStreamThatEndedUncleanIsRegenerated()
    {
        var state = new AnswerStreamRecovery.State(TwoSentences + " And then we started to", FinishedCleanly: false,
            TimedOut: false, Degenerate: false, PreviewShown: false);
        var result = await Recover(state, 30, ordinary: TwoSentences + " Everyone agreed.");
        Assert.Equal(TwoSentences + " Everyone agreed.", result.Text);
        Assert.Equal(1, result.Ordinary);
    }

    [Fact]
    public async Task AShownStreamWithTooLittleUsableTextIsReplaced()
    {
        var state = new AnswerStreamRecovery.State("We started to", FinishedCleanly: false, TimedOut: true,
            Degenerate: false, PreviewShown: true);
        var result = await Recover(state, 30, ordinary: TwoSentences);
        Assert.Equal(TwoSentences, result.Text);
        Assert.Equal(1, result.Ordinary);
    }

    [Fact]
    public async Task ADegenerateShownStreamIsJudgedByTheBandNotTheFortyWordBar()
    {
        // Two whole sentences (about 24 words) are shown: under 40 words, but plenty for a
        // 30-word band. Unseen, the same text still goes to the quality retry.
        string degenerate = TwoSentences + " And then and then and";
        var shown = await Recover(new(degenerate, false, false, true, PreviewShown: true), 30, retry: "Retried answer text that is long enough to stand.");
        Assert.Equal(TwoSentences, shown.Text);
        Assert.Equal(0, shown.Retry);
        var unseen = await Recover(new(degenerate, false, false, true, PreviewShown: false), 30, retry: "Retried answer text that is long enough to stand.");
        Assert.Equal(1, unseen.Retry);
    }

    // ---- Interview small talk is short (shared core policy; no native copy on Windows) ----

    private static AdaptiveResponsePolicy Resolve(string text, QuestionCategory category, MeetingType meeting, ResponseLength length)
    {
        var turn = new uniffi.meeting_flow_core.ConversationTurn("t", SpeakerLabel.Interviewer, text, 0, 0.95f, "en",
            category, UtteranceIntent.Question);
        var profile = new UserProfile("p", "p", "", "", "", meeting, ResponseTone.Balanced, length, false, false,
            "", "", "", "", "", "en", null);
        return MeetingFlowCoreMethods.ResolveAdaptivePolicy(turn, profile, "en");
    }

    [Fact]
    public void InterviewSmallTalkIsAnsweredBrieflyWhateverTheChosenStyle()
    {
        foreach (var meeting in new[] { MeetingType.Interview, MeetingType.Unknown })
        foreach (var length in new[] { ResponseLength.Concise, ResponseLength.Detailed, ResponseLength.Comprehensive })
        foreach (int count in new[] { 3, 8, 14 })
        {
            string text = string.Join(' ', Enumerable.Repeat("topic", count));
            var policy = Resolve(text, QuestionCategory.SmallTalk, meeting, length);
            Assert.True(policy.band is ResponseBand.Micro or ResponseBand.Short, $"{meeting}/{length}/{count}: {policy.band}");
            Assert.False(policy.prefersBullets, $"{meeting}/{length}/{count}");
        }
    }

    [Fact]
    public void OtherInterviewCategoriesKeepTheChosenStyleBand()
    {
        var concise = Resolve("tell me about a hard migration you led", QuestionCategory.Behavioral, MeetingType.Interview, ResponseLength.Concise);
        var comprehensive = Resolve("tell me about a hard migration you led", QuestionCategory.Behavioral, MeetingType.Interview, ResponseLength.Comprehensive);
        Assert.True(concise.band >= ResponseBand.Short);
        Assert.True(comprehensive.maxWords > concise.maxWords);
    }

    [Fact]
    public void PleasantriesAreClassifiedAsSmallTalkAndWorkQuestionsAreNot()
    {
        foreach (var text in new[] { "What's up?", "How's it going?", "How's your week been so far?", "Any plans for the weekend?", "How's the weather over there?" })
            Assert.Equal(QuestionCategory.SmallTalk, MeetingFlowCoreMethods.ClassifyQuestion(text));
        foreach (var text in new[] { "How is it going with the migration to Postgres?", "What are you doing to improve test coverage?", "What do you do in your spare time?" })
            Assert.NotEqual(QuestionCategory.SmallTalk, MeetingFlowCoreMethods.ClassifyQuestion(text));
    }
}
