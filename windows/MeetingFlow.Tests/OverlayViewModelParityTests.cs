using System.Collections.ObjectModel;
using System.Text.Json;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>Visible outcomes shared with macOS, using the actual Windows lane/history implementations.</summary>
public sealed class OverlayViewModelParityTests
{
    public sealed class CaptionCase
    {
        public string Name { get; init; } = "";
        public bool Listening { get; init; }
        public string LiveText { get; init; } = "";
        public string CommittedText { get; init; } = "";
        public bool JustCommitted { get; init; }
        public bool Visible { get; init; }
        public override string ToString() => Name;
    }

    public static IEnumerable<object[]> AcceptedCaptionCases()
    {
        var json = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "overlay-caption-parity.json"));
        var cases = JsonSerializer.Deserialize<CaptionCase[]>(json, new JsonSerializerOptions { PropertyNameCaseInsensitive = true })!;
        return cases.Select(test => new object[] { test });
    }

    [Theory]
    [MemberData(nameof(AcceptedCaptionCases))]
    public void AcceptedCaptionHandoffMatchesSharedDesktopCases(CaptionCase test)
    {
        var lane = new LiveTranscriptLane();
        lane.Update(test.LiveText, true, DateTimeOffset.UnixEpoch);
        if (test.JustCommitted) lane.Commit(test.CommittedText);
        Assert.Equal(test.Visible, OverlayViewModel.ShouldShowCandidateLiveBubble(test.Listening, lane.IsVisible));
    }

    [Theory]
    [InlineData(0)] [InlineData(1)] [InlineData(2)] [InlineData(3)]
    [InlineData(4)] [InlineData(5)] [InlineData(6)] [InlineData(7)]
    public void DetectorAndProviderFlagsCannotOpenBlankRowsOrRetractAcceptedWords(int flags)
    {
        var lane = new LiveTranscriptLane();
        var now = DateTimeOffset.UnixEpoch;
        bool activity = (flags & 1) != 0 || (flags & 2) != 0 || (flags & 4) != 0;
        lane.Update("", activity, now);
        Assert.False(OverlayViewModel.ShouldShowCandidateLiveBubble(true, lane.IsVisible));
        lane.Update("An accepted candidate reply", activity, now);
        lane.Update("", activity, now.AddMilliseconds(100));
        lane.Tick(now.AddMilliseconds(101));
        Assert.True(OverlayViewModel.ShouldShowCandidateLiveBubble(true, lane.IsVisible));
        lane.Commit("An accepted candidate reply");
        Assert.False(OverlayViewModel.ShouldShowCandidateLiveBubble(true, lane.IsVisible));
    }

    [Fact]
    public void SeparateRepeatedRepliesRemainTwoTurnsAndTheOtherLaneSurvivesFinalization()
    {
        var items = new ObservableCollection<TranscriptItem>();
        var ledger = new TranscriptLedger(items);
        var candidate = new LiveTranscriptLane();
        var speaker = new LiveTranscriptLane();
        var now = DateTimeOffset.UnixEpoch;
        speaker.Update("A question still being spoken", true, now);
        for (var turn = 0; turn < 2; turn++)
        {
            var start = now.AddSeconds(turn * 5);
            candidate.Update("Yes, I did", true, start);
            var line = new CommittedLine("Yes, I did", SpeakerLabel.Candidate, Guid.NewGuid(), null, false, start.UtcDateTime);
            Assert.Equal(LedgerOutcome.Added, ledger.Commit(line, _ => null));
            candidate.Commit(line.Text, start);
            Assert.False(candidate.IsVisible);
            Assert.True(speaker.IsVisible);
        }
        Assert.Equal(2, items.Count);
        Assert.All(items, item => Assert.False(item.IsSpeaker));
    }

    [Fact]
    public void RefinementRetainsTheQuestionAndReturningToLatestRestoresNavigation()
    {
        var history = new AnswerHistory();
        history.Record(new ResponseHistoryItem { Text = "First", Question = "First question" }, false);
        history.Record(new ResponseHistoryItem { Text = "Second", Question = "Second question" }, false);
        Assert.True(history.StepEarlier());
        Assert.Equal("First question", history.Current!.Question);
        Assert.True(history.JumpToNewest());
        history.Record(new ResponseHistoryItem { Text = "Refined", Question = history.Latest!.Question }, true);
        Assert.Equal(2, history.Count);
        Assert.Equal("Second question", history.Current!.Question);
        Assert.Equal("2 of 2", history.PositionText);
        Assert.True(history.CanGoEarlier);
        Assert.False(history.CanGoNewer);
    }

    [Fact]
    public void ShortcutChipsKeepTheirSlotAndOnlyRevealNumbersForNumberedActions()
    {
        var action = new MeetingAction("shorter", "Shorter");
        var hidden = MeetingActionChip.For(action, 2, true);
        var revealed = MeetingActionChip.For(action, 2, true, true);
        var unnumbered = MeetingActionChip.For(action, 2, false, true);
        Assert.Equal("3", hidden.Number);
        Assert.Equal("Shorter (Ctrl+Alt+3)", hidden.ToolTip);
        Assert.Equal(0, hidden.NumberOpacity);
        Assert.Equal(1, hidden.IconOpacity);
        Assert.Equal("intent-shorter", hidden.Icon);
        Assert.Equal(hidden.Number, revealed.Number);
        Assert.Equal(1, revealed.NumberOpacity);
        Assert.Equal(0, revealed.IconOpacity);
        Assert.False(unnumbered.HasNumber);
        Assert.Equal(0, unnumbered.NumberOpacity);
        Assert.Equal(1, unnumbered.IconOpacity);
        Assert.Equal("Shorter", unnumbered.ToolTip);
    }

    [Fact]
    public void AnswerLeadingKeepsMacSevenPointSpacingAtNormalAndLargeTextSizes()
    {
        Assert.Equal(25, MeetingFlow.WinUI.Controls.FormattedResponseText.AnswerLineHeight(15));
        Assert.Equal(35, MeetingFlow.WinUI.Controls.FormattedResponseText.AnswerLineHeight(23));
    }
}
