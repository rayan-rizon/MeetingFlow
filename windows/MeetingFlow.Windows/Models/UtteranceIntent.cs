namespace MeetingFlow.Windows.Models;

/// <summary>
/// Lightweight intent classification for deciding how the app should respond to a spoken turn.
/// Maps to macOS UtteranceIntent enum for cross-platform consistency.
/// </summary>
public enum UtteranceIntent
{
    Question,
    CheckIn,
    Acknowledgement,
    Instruction,
    Scheduling,
    Statement,
    Filler,
    Unknown
}

public static class UtteranceIntentExtensions
{
    public static string DisplayName(this UtteranceIntent intent) => intent switch
    {
        UtteranceIntent.Question => "Question",
        UtteranceIntent.CheckIn => "Check-in",
        UtteranceIntent.Acknowledgement => "Acknowledgement",
        UtteranceIntent.Instruction => "Instruction",
        UtteranceIntent.Scheduling => "Scheduling",
        UtteranceIntent.Statement => "Statement",
        UtteranceIntent.Filler => "Filler",
        _ => "General"
    };

    public static bool PrefersBriefReply(this UtteranceIntent intent) => intent switch
    {
        UtteranceIntent.Question or UtteranceIntent.Statement => false,
        _ => true
    };

    public static string ToFirestoreString(this UtteranceIntent intent) => intent switch
    {
        UtteranceIntent.Question => "question",
        UtteranceIntent.CheckIn => "check_in",
        UtteranceIntent.Acknowledgement => "acknowledgement",
        UtteranceIntent.Instruction => "instruction",
        UtteranceIntent.Scheduling => "scheduling",
        UtteranceIntent.Statement => "statement",
        UtteranceIntent.Filler => "filler",
        _ => "unknown"
    };
}
