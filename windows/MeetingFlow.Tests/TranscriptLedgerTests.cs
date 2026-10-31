using System.Collections.ObjectModel;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// The bubbles on the transcript: one per turn, ordered by when the audio started, with
/// continuations folded into the earlier bubble and repeats left out. The cloud lanes can
/// deliver the merge notice before or after the line it merges, so both orders are covered.
/// </summary>
public sealed class TranscriptLedgerTests
{
    private static readonly DateTime Noon = new(2026, 11, 1, 12, 0, 0, DateTimeKind.Utc);

    private readonly ObservableCollection<TranscriptItem> _items = [];
    private readonly TranscriptLedger _ledger;

    public TranscriptLedgerTests() => _ledger = new TranscriptLedger(_items);

    private static CommittedLine Line(
        string text,
        SpeakerLabel speaker = SpeakerLabel.Interviewer,
        Guid? turn = null,
        string? voice = null,
        double secondsIn = 0,
        bool microphoneOnly = false) =>
        new(text, speaker, turn, voice, microphoneOnly, Noon.AddSeconds(secondsIn));

    private static string? NoHistory(Guid _) => null;

    [Fact]
    public void ALineBecomesOneBubbleWithItsTurnId()
    {
        var id = Guid.NewGuid();
        var outcome = _ledger.Commit(Line("Tell me about yourself.", turn: id), NoHistory);

        Assert.Equal(LedgerOutcome.Added, outcome);
        var bubble = Assert.Single(_items);
        Assert.Equal("Tell me about yourself.", bubble.Text);
        Assert.Equal(id, bubble.TurnId);
        Assert.Equal(SpeakerLabel.Interviewer, bubble.Speaker);
        Assert.Equal(Noon.ToLocalTime(), bubble.Timestamp);
    }

    [Fact]
    public void ALineWithoutATurnIdGetsOneOfItsOwn()
    {
        _ledger.Commit(Line("One."), NoHistory);
        _ledger.Commit(Line("Two.", secondsIn: 1), NoHistory);

        Assert.NotEqual(Guid.Empty, _items[0].TurnId);
        Assert.NotEqual(_items[0].TurnId, _items[1].TurnId);
    }

    [Fact]
    public void BubblesAreOrderedByWhenTheAudioStartedNotWhenTheyArrived()
    {
        _ledger.Commit(Line("second", secondsIn: 10), NoHistory);
        _ledger.Commit(Line("first", secondsIn: 2), NoHistory);
        _ledger.Commit(Line("third", secondsIn: 20), NoHistory);

        Assert.Equal(["first", "second", "third"], _items.Select(item => item.Text));
    }

    [Fact]
    public void LinesStartingTogetherKeepTheirArrivalOrder()
    {
        _ledger.Commit(Line("a", secondsIn: 5), NoHistory);
        _ledger.Commit(Line("b", secondsIn: 5), NoHistory);

        Assert.Equal(["a", "b"], _items.Select(item => item.Text));
    }

    [Fact]
    public void ASpeakersVoiceKeepsItsNumberAndANewVoiceGetsTheNext()
    {
        _ledger.Commit(Line("a", voice: "voice:A", secondsIn: 1), NoHistory);
        _ledger.Commit(Line("b", voice: "voice:B", secondsIn: 2), NoHistory);
        _ledger.Commit(Line("c", voice: "voice:A", secondsIn: 3), NoHistory);

        Assert.Equal([1, 2, 1], _items.Select(item => item.VoiceNumber));
    }

    [Fact]
    public void ALineWithNoVoiceHasNoVoiceNumber()
    {
        _ledger.Commit(Line("a"), NoHistory);
        Assert.Null(_items[0].VoiceNumber);
    }

    [Fact]
    public void ANameGivenToAVoiceFollowsItsNextLines()
    {
        var first = Guid.NewGuid();
        _ledger.Commit(Line("hello", turn: first, voice: "voice:A", secondsIn: 1), NoHistory);
        _ledger.NameSpeaker(first, "Priya", allVoice: true);

        _ledger.Commit(Line("again", voice: "voice:A", secondsIn: 5), NoHistory);

        Assert.Equal("Priya", _items[1].SpeakerName);
    }

    [Fact]
    public void ANameGivenToOneTurnStaysWithThatTurn()
    {
        var first = Guid.NewGuid();
        _ledger.Commit(Line("hello", turn: first, voice: "voice:A", secondsIn: 1), NoHistory);
        _ledger.Commit(Line("again", voice: "voice:A", secondsIn: 5), NoHistory);

        _ledger.NameSpeaker(first, "Priya", allVoice: false);

        Assert.Equal("Priya", _items[0].SpeakerName);
        Assert.Null(_items[1].SpeakerName);
        Assert.False(_items[0].SpeakerNameAppliesToVoice);
    }

    [Fact]
    public void NamingAVoiceNamesEveryBubbleOfThatVoiceOnly()
    {
        var first = Guid.NewGuid();
        _ledger.Commit(Line("a", turn: first, voice: "voice:A", secondsIn: 1), NoHistory);
        _ledger.Commit(Line("b", voice: "voice:B", secondsIn: 2), NoHistory);
        _ledger.Commit(Line("c", voice: "voice:A", secondsIn: 3), NoHistory);

        _ledger.NameSpeaker(first, "Priya", allVoice: true);

        Assert.Equal(["Priya", null, "Priya"], _items.Select(item => item.SpeakerName));
    }

    [Fact]
    public void NamingATurnThatIsNotOnScreenChangesNothing()
    {
        _ledger.Commit(Line("a", voice: "voice:A"), NoHistory);
        _ledger.NameSpeaker(Guid.NewGuid(), "Nobody", allVoice: true);
        Assert.Null(_items[0].SpeakerName);
    }

    [Fact]
    public void AContinuationFoldsIntoTheEarlierBubble()
    {
        var earlier = Guid.NewGuid();
        var later = Guid.NewGuid();
        _ledger.Commit(Line("Tell me about", turn: earlier, secondsIn: 1), NoHistory);
        _items[0].LiveTail = "a project";
        _ledger.Commit(Line("a project you led", turn: later, secondsIn: 3), NoHistory);

        _ledger.ContinueTurn(earlier, later, "Tell me about a project you led");

        var bubble = Assert.Single(_items);
        Assert.Equal("Tell me about a project you led", bubble.Text);
        Assert.Null(bubble.LiveTail);
        Assert.Equal(earlier, bubble.TurnId);
    }

    [Fact]
    public void ALineArrivingAfterItsMergeNoticeNeverOpensABubble()
    {
        var earlier = Guid.NewGuid();
        var later = Guid.NewGuid();
        _ledger.Commit(Line("Tell me about", turn: earlier, secondsIn: 1), NoHistory);
        _ledger.ContinueTurn(earlier, later, "Tell me about a project you led");

        var outcome = _ledger.Commit(
            Line("a project you led", turn: later, secondsIn: 3),
            id => id == earlier ? "Tell me about a project you led, end to end" : null);

        Assert.Equal(LedgerOutcome.FoldedIntoEarlierTurn, outcome);
        var bubble = Assert.Single(_items);
        Assert.Equal("Tell me about a project you led, end to end", bubble.Text);
        Assert.Null(bubble.LiveTail);
    }

    [Fact]
    public void AFoldedLineKeepsTheBubbleTextWhenHistoryHasNothingNewer()
    {
        var earlier = Guid.NewGuid();
        var later = Guid.NewGuid();
        _ledger.Commit(Line("Tell me about", turn: earlier, secondsIn: 1), NoHistory);
        _ledger.ContinueTurn(earlier, later, "Tell me about a project");
        _items[0].LiveTail = "you led";

        _ledger.Commit(Line("you led", turn: later, secondsIn: 3), NoHistory);

        Assert.Equal("Tell me about a project", _items[0].Text);
        Assert.Null(_items[0].LiveTail);
    }

    [Fact]
    public void ARepeatDroppedBeforeItsLineArrivesNeverShows()
    {
        var repeat = Guid.NewGuid();
        _ledger.DropTurn(repeat);

        var outcome = _ledger.Commit(Line("Tell me about yourself.", turn: repeat), NoHistory);

        Assert.Equal(LedgerOutcome.Suppressed, outcome);
        Assert.Empty(_items);
    }

    [Fact]
    public void ARepeatDroppedAfterItsLineArrivedIsTakenOff()
    {
        var repeat = Guid.NewGuid();
        _ledger.Commit(Line("Tell me about yourself.", turn: repeat), NoHistory);

        _ledger.DropTurn(repeat);

        Assert.Empty(_items);
    }

    [Fact]
    public void CuttingTheSpeakersEchoFromAUsersLineShowsWhatIsLeft()
    {
        var mine = Guid.NewGuid();
        _ledger.Commit(Line("tell me more I would start with the schema", SpeakerLabel.Candidate, turn: mine), NoHistory);

        _ledger.ReplaceText(mine, "I would start with the schema");

        Assert.Equal("I would start with the schema", _items[0].Text);
    }

    [Fact]
    public void ReplacingTheTextOfAnUnknownTurnChangesNothing()
    {
        _ledger.Commit(Line("kept"), NoHistory);
        _ledger.ReplaceText(Guid.NewGuid(), "other");
        Assert.Equal("kept", _items[0].Text);
    }

    [Fact]
    public void MicrophoneAudioWithNoSpeakerCaptureIsMarkedAsSuch()
    {
        _ledger.Commit(Line("hello", SpeakerLabel.Candidate, microphoneOnly: true), NoHistory);
        Assert.True(_items[0].IsMicrophoneOnly);
        Assert.True(_items[0].IsUnattributedMicrophone);
    }
}
