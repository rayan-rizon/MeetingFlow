namespace MeetingFlow.Windows.Models;

/// <summary>
/// Analysis result containing both category and intent of a turn.
/// Maps to macOS TurnIntentAnalysis struct for cross-platform consistency.
/// </summary>
public record TurnIntentAnalysis
{
    public QuestionCategory Category { get; }
    public UtteranceIntent Intent { get; }

    public TurnIntentAnalysis(QuestionCategory category, UtteranceIntent intent)
    {
        Category = category;
        Intent = intent;
    }
}
