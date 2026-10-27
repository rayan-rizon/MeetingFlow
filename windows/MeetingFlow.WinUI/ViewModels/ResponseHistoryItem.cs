namespace MeetingFlow.WinUI.ViewModels;

/// <summary>A historical AI response for response navigation.</summary>
public class ResponseHistoryItem
{
    public string Text { get; set; } = string.Empty;
    /// <summary>The question this answer was for, so stepping back shows the right one.</summary>
    public string Question { get; set; } = string.Empty;
    public string Category { get; set; } = "General";
    public double LatencyMs { get; set; }
    public int EstimatedTokens { get; set; }
}
