using System;

namespace MeetingFlow.WinUI.Models;

/// <summary>Text-only capture result persisted with a session, matching macOS ReportCapture.</summary>
public sealed record ReportCapture(
    Guid Id,
    DateTime CapturedAt,
    string ScreenContext,
    string ProblemType,
    string Language,
    string ProblemText,
    bool ContainsCode,
    string? SolutionApproach = null,
    string? SolutionCode = null);
