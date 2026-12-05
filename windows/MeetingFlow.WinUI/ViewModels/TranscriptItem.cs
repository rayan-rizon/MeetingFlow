using System;
using System.ComponentModel;
using System.Linq;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>A single transcript entry displayed in the overlay.</summary>
public class TranscriptItem : INotifyPropertyChanged
{
    private bool _isPinned;
    public Guid TurnId { get; set; }
    public string? SpeakerIdentityId { get; set; }
    public int? VoiceNumber { get; set; }
    public bool SpeakerNameAppliesToVoice { get; set; }
    private string? _speakerName;
    public string? SpeakerName { get => _speakerName; set { _speakerName = value; PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(SpeakerDisplayName))); } }

    private string _text = string.Empty;
    /// <summary>Notifies so a question corrected with "Fix" updates in place.</summary>
    public string Text
    {
        get => _text;
        set
        {
            if (_text == value) return;
            _text = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Text)));
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(DisplayText)));
        }
    }

    private string? _liveTail;
    /// <summary>
    /// Words still being spoken that continue this turn (macOS TranscriptRow.liveTail).
    /// They stream inside this bubble instead of opening a second one that
    /// collapses into it when the continuation is merged.
    /// </summary>
    public string? LiveTail
    {
        get => _liveTail;
        set
        {
            if (_liveTail == value) return;
            _liveTail = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(DisplayText)));
        }
    }

    /// <summary>The bubble's words: the turn, then any live continuation with its caret.</summary>
    public string DisplayText => string.IsNullOrWhiteSpace(_liveTail) ? _text : $"{_text} {_liveTail.Trim()} \u258C";
    public SpeakerLabel Speaker { get; set; } = SpeakerLabel.Candidate;
    public DateTime Timestamp { get; set; } = DateTime.Now;

    public string TimestampText
    {
        get
        {
            var delta = DateTime.Now - Timestamp;
            if (delta.TotalSeconds < 5) return "just now";
            if (delta.TotalSeconds < 60) return $"{(int)delta.TotalSeconds}s ago";
            if (delta.TotalMinutes < 60) return $"{(int)delta.TotalMinutes}m ago";
            return $"{(int)delta.TotalHours}h ago";
        }
    }

    /// <summary>Microphone audio with no speaker capture running; not proven to be the candidate.</summary>
    public bool IsMicrophoneOnly { get; set; }

    /// <summary>Left-hand lane: the meeting speaker and any unattributed microphone audio.</summary>
    public bool IsSpeaker => Speaker == SpeakerLabel.Interviewer || IsUnattributedMicrophone;

    /// <summary>Microphone audio that is not proven to be the candidate (never true for the interviewer).</summary>
    public bool IsUnattributedMicrophone => IsMicrophoneOnly && Speaker != SpeakerLabel.Interviewer;

    public string SpeakerDisplayName => !string.IsNullOrWhiteSpace(SpeakerName) ? SpeakerName : SpeakerIdentityId is { } identity ? "Voice " + (VoiceNumber?.ToString() ?? identity.Split(':').Last()) : IsUnattributedMicrophone ? "Microphone" : RowTitle(Speaker);

    /// <summary>The row header's name, in title case like macOS ("Speaker", "You"); DisplayName() is the uppercase caption.</summary>
    private static string RowTitle(SpeakerLabel label) => label switch
    {
        SpeakerLabel.Interviewer => "Speaker",
        SpeakerLabel.Candidate => "You",
        _ => label.DisplayName(),
    };

    public bool IsPinned
    {
        get => _isPinned;
        set
        {
            if (_isPinned != value)
            {
                _isPinned = value;
                PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(IsPinned)));
            }
        }
    }

    public event PropertyChangedEventHandler? PropertyChanged;
}
