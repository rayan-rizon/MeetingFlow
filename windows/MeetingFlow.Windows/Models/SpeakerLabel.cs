namespace MeetingFlow.Windows.Models;

/// <summary>
/// Speaker labels for conversation participants.
/// </summary>
public enum SpeakerLabel
{
    Interviewer,
    Candidate,
    Ai,
    Unknown
}

public static class SpeakerLabelExtensions
{
    public static string DisplayName(this SpeakerLabel label) => label switch
    {
        SpeakerLabel.Interviewer => "SPEAKER",
        SpeakerLabel.Candidate => "YOU",
        SpeakerLabel.Ai => "AI",
        _ => "Unknown"
    };

    public static string ToFirestoreString(this SpeakerLabel label) => label switch
    {
        SpeakerLabel.Interviewer => "interviewer",
        SpeakerLabel.Candidate => "candidate",
        SpeakerLabel.Ai => "ai",
        _ => "unknown"
    };
}
