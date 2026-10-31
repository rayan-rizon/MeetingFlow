using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// The answers the overlay can step back through: a bounded list and the one on screen. Stepping,
/// replacing the latest (a refinement) and the 200-answer window are decided here, not in the view model.
/// </summary>
public sealed class AnswerHistoryTests
{
    private static ResponseHistoryItem Answer(int n) => new() { Text = $"answer {n}", Question = $"question {n}" };

    private static AnswerHistory WithAnswers(int count)
    {
        var history = new AnswerHistory();
        for (var n = 1; n <= count; n++) history.Record(Answer(n), replacesLatest: false);
        return history;
    }

    [Fact]
    public void AnEmptyHistoryHasNothingToShowOrStepTo()
    {
        var history = new AnswerHistory();

        Assert.Null(history.Current);
        Assert.Null(history.Latest);
        Assert.False(history.CanGoEarlier);
        Assert.False(history.CanGoNewer);
        Assert.False(history.IsBrowsingEarlier);
        Assert.Equal(string.Empty, history.IndexText);
        Assert.False(history.JumpToNewest());
    }

    [Fact]
    public void ANewAnswerIsTheOneOnScreen()
    {
        var history = WithAnswers(3);

        Assert.Equal("answer 3", history.Current!.Text);
        Assert.Equal("3/3", history.IndexText);
        Assert.Equal("3 of 3", history.PositionText);
        Assert.True(history.IsAtNewest);
        Assert.True(history.HasMultiple);
    }

    [Fact]
    public void SteppingBackAndForthStopsAtTheEnds()
    {
        var history = WithAnswers(3);

        Assert.True(history.StepEarlier());
        Assert.Equal("answer 2", history.Current!.Text);
        Assert.True(history.IsBrowsingEarlier);
        Assert.True(history.StepEarlier());
        Assert.False(history.StepEarlier());
        Assert.Equal("answer 1", history.Current!.Text);
        Assert.False(history.CanGoEarlier);

        Assert.True(history.StepNewer());
        Assert.True(history.StepNewer());
        Assert.False(history.StepNewer());
        Assert.Equal("answer 3", history.Current!.Text);
        Assert.False(history.IsBrowsingEarlier);
    }

    [Fact]
    public void ReturningToTheLatestAnswerWorksFromAnywhere()
    {
        var history = WithAnswers(4);
        history.StepEarlier();
        history.StepEarlier();

        Assert.True(history.JumpToNewest());
        Assert.Equal("answer 4", history.Current!.Text);
    }

    [Fact]
    public void ANewAnswerPullsTheViewBackToTheLatest()
    {
        var history = WithAnswers(3);
        history.StepEarlier();

        history.Record(Answer(4), replacesLatest: false);

        Assert.Equal("answer 4", history.Current!.Text);
        Assert.Equal(4, history.Count);
    }

    [Fact]
    public void ARefinementReplacesTheAnswerItReshapes()
    {
        var history = WithAnswers(2);

        history.Record(new ResponseHistoryItem { Text = "tighter", Question = "question 2" }, replacesLatest: true);

        Assert.Equal(2, history.Count);
        Assert.Equal("tighter", history.Current!.Text);
        Assert.Equal("answer 1", history.Preceding(includeCurrent: false)[0].Text);
    }

    [Fact]
    public void ReplacingTheLatestOfAnEmptyHistoryJustAddsIt()
    {
        var history = new AnswerHistory();
        history.Record(Answer(1), replacesLatest: true);
        Assert.Equal(1, history.Count);
    }

    [Fact]
    public void OnlyTheNewestTwoHundredAnswersAreKept()
    {
        var history = WithAnswers(AnswerHistory.Limit + 5);

        Assert.Equal(AnswerHistory.Limit, history.Count);
        Assert.Equal($"answer {AnswerHistory.Limit + 5}", history.Current!.Text);
        history.JumpToNewest();
        while (history.StepEarlier()) { }
        Assert.Equal("answer 6", history.Current!.Text);
    }

    [Fact]
    public void TheAnswersBeforeTheCurrentOneComeNewestFirst()
    {
        var history = WithAnswers(5);
        history.StepEarlier();
        history.StepEarlier();

        Assert.Equal(["answer 2", "answer 1"], history.Preceding(includeCurrent: false).Select(a => a.Text));
    }

    [Fact]
    public void WhileAnAnswerIsBeingWrittenEverythingFinishedIsEarlier()
    {
        var history = WithAnswers(5);

        Assert.Equal(["answer 5", "answer 4"], history.Preceding(includeCurrent: true).Select(a => a.Text));
        Assert.Empty(WithAnswers(1).Preceding(includeCurrent: false));
    }

    [Fact]
    public void TheRecentAnswersAreOldestFirstAndBounded()
    {
        var history = WithAnswers(20);

        var recent = history.Recent(15);

        Assert.Equal(15, recent.Count);
        Assert.Equal("answer 6", recent[0].Text);
        Assert.Equal("answer 20", recent[^1].Text);
        Assert.Equal(2, WithAnswers(2).Recent(15).Count);
    }

    [Fact]
    public void RestoringAfterUndoShowsTheLatestAndKeepsTheWindow()
    {
        var history = WithAnswers(2);
        var saved = history.Snapshot();
        history.Clear();
        Assert.Equal(0, history.Count);
        Assert.Null(history.Current);

        history.Restore(saved);

        Assert.Equal(2, history.Count);
        Assert.Equal("answer 2", history.Current!.Text);

        history.Restore(Enumerable.Range(1, AnswerHistory.Limit + 3).Select(Answer));
        Assert.Equal(AnswerHistory.Limit, history.Count);
    }

    [Fact]
    public void TheSnapshotIsACopyThatLaterAnswersDoNotChange()
    {
        var history = WithAnswers(1);
        var saved = history.Snapshot();

        history.Record(Answer(2), replacesLatest: false);

        Assert.Single(saved);
    }
}
