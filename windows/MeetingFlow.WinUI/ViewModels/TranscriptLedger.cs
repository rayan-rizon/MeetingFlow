using System;
using System.Collections.ObjectModel;
using System.Collections.Generic;
using System.Linq;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>One committed line of speech, as the overlay is told about it.</summary>
internal readonly record struct CommittedLine(
    string Text,
    SpeakerLabel Speaker,
    Guid? TurnId,
    string? SpeakerIdentityId,
    bool MicrophoneOnly,
    DateTime? AudioStartedAt);

internal enum LedgerOutcome
{
    /// <summary>A new bubble was opened for the line.</summary>
    Added,
    /// <summary>The line continues an earlier turn; that bubble shows it, so no bubble was opened.</summary>
    FoldedIntoEarlierTurn,
    /// <summary>The line repeats one already on screen and was left out.</summary>
    Suppressed,
}

/// <summary>
/// The bubbles on the transcript: one per turn, ordered by when the audio started, with a
/// continuation folded into the earlier bubble and a repeat left out. The lanes can deliver
/// a merge or drop notice before or after the line it concerns, so the ledger remembers both
/// and the order does not matter.
/// </summary>
internal sealed class TranscriptLedger
{
    private readonly ObservableCollection<TranscriptItem> _items;

    /// <summary>Continuations merged into an earlier turn: incoming turn id to earlier id.</summary>
    private readonly Dictionary<Guid, Guid> _mergedInto = new();

    /// <summary>Repeats of the speaker's last line, kept off the transcript.</summary>
    private readonly HashSet<Guid> _droppedTurns = new();

    /// <param name="items">The collection the view binds to; the ledger is the only writer of turns.</param>
    public TranscriptLedger(ObservableCollection<TranscriptItem> items) => _items = items;

    /// <param name="committedText">The full text of an earlier turn as the conversation now holds it,
    /// or <c>null</c> when it is not known.</param>
    public LedgerOutcome Commit(CommittedLine line, Func<Guid, string?> committedText)
    {
        if (line.TurnId is { } dropped && _droppedTurns.Contains(dropped))
            return LedgerOutcome.Suppressed;

        if (line.TurnId is { } incoming
            && _mergedInto.TryGetValue(incoming, out var continuedId)
            && Find(continuedId) is { } merged)
        {
            if (committedText(continuedId) is { } text) merged.Text = text;
            merged.LiveTail = null;
            return LedgerOutcome.FoldedIntoEarlierTurn;
        }

        var item = new TranscriptItem
        {
            Text = line.Text,
            Speaker = line.Speaker,
            TurnId = line.TurnId ?? Guid.NewGuid(),
            SpeakerIdentityId = line.SpeakerIdentityId,
            VoiceNumber = VoiceNumberFor(line.SpeakerIdentityId),
            SpeakerName = NameOfVoice(line.SpeakerIdentityId),
            SpeakerNameAppliesToVoice = true,
            IsMicrophoneOnly = line.MicrophoneOnly,
            Timestamp = (line.AudioStartedAt ?? DateTime.UtcNow).ToLocalTime(),
        };
        _items.Insert(InsertionIndexFor(item.Timestamp), item);
        return LedgerOutcome.Added;
    }

    /// <summary>Folds the continuing line into the earlier bubble instead of keeping two.</summary>
    public void ContinueTurn(Guid continuedId, Guid incomingId, string text)
    {
        _mergedInto[incomingId] = continuedId;
        if (Find(continuedId) is { } target)
        {
            target.Text = text;
            target.LiveTail = null;
        }
        if (Find(incomingId) is { } duplicate) _items.Remove(duplicate);
    }

    /// <summary>The speaker's echo was cut from the user's committed line: show what is left.</summary>
    public void ReplaceText(Guid turnId, string text)
    {
        if (Find(turnId) is { } item) item.Text = text;
    }

    /// <summary>Whichever of this and the line arrives first, no bubble stays for the repeat.</summary>
    public void DropTurn(Guid turnId)
    {
        _droppedTurns.Add(turnId);
        if (Find(turnId) is { } repeat) _items.Remove(repeat);
    }

    /// <summary>Names one turn's speaker, or every bubble of the same voice.</summary>
    public void NameSpeaker(Guid turnId, string name, bool allVoice)
    {
        if (Find(turnId) is not { } selected) return;
        var sameVoice = allVoice && selected.SpeakerIdentityId != null;
        foreach (var item in _items.Where(x => x.TurnId == turnId
                     || (sameVoice && x.SpeakerIdentityId == selected.SpeakerIdentityId)))
        {
            item.SpeakerName = name;
            item.SpeakerNameAppliesToVoice = allVoice;
        }
    }

    private TranscriptItem? Find(Guid turnId) => _items.FirstOrDefault(x => x.TurnId == turnId);

    /// <summary>A voice keeps the number it was first given; a new voice takes the next.</summary>
    private int? VoiceNumberFor(string? identity)
    {
        if (identity == null) return null;
        return _items.FirstOrDefault(x => x.SpeakerIdentityId == identity)?.VoiceNumber
               ?? (_items.Select(x => x.VoiceNumber ?? 0).DefaultIfEmpty().Max() + 1);
    }

    /// <summary>A name given to a voice follows its later lines.</summary>
    private string? NameOfVoice(string? identity) =>
        identity == null
            ? null
            : _items.LastOrDefault(x => x.SpeakerIdentityId == identity && x.SpeakerNameAppliesToVoice)?.SpeakerName;

    /// <summary>After every bubble that started at or before this one.</summary>
    private int InsertionIndexFor(DateTime timestamp)
    {
        var index = 0;
        while (index < _items.Count && _items[index].Timestamp <= timestamp) index++;
        return index;
    }
}
