namespace MeetingFlow.WinUI.Models;

/// <summary>
/// What a finished meeting sends to <c>record_user_session</c> for the web
/// dashboard's Recent sessions: length, question count and a one-line summary.
/// The transcript and full notes stay on this PC. macOS parity:
/// <c>MeetingReportService.sessionRecord(for:)</c>.
/// </summary>
public sealed record MeetingSessionRecord(
    Guid SessionId,
    string MeetingType,
    int QuestionCount,
    int DurationMinutes,
    DateTime StartedAtUtc,
    DateTime EndedAtUtc,
    string? Summary)
{
    /// <summary>The live recap's title and first point when there is one; otherwise
    /// no summary rather than a made-up one.</summary>
    public static MeetingSessionRecord From(Guid sessionId, string? meetingType, int questions,
        DateTime startedAtUtc, DateTime endedAtUtc, MeetingRecap? recap)
    {
        var duration = Math.Max(0, (endedAtUtc - startedAtUtc).TotalMinutes);
        var line = string.Join(" — ", new[] { recap?.Title, recap?.Summary.FirstOrDefault()?.Text }
            .Select(part => part?.Trim())
            .Where(part => !string.IsNullOrEmpty(part)));
        var type = string.IsNullOrWhiteSpace(meetingType) ? "Business Meeting" : meetingType.Trim();
        return new MeetingSessionRecord(
            sessionId,
            type.Length > 80 ? type[..80] : type,
            Math.Max(0, questions),
            (int)Math.Min(1440, Math.Round(duration)),
            startedAtUtc,
            endedAtUtc,
            line.Length == 0 ? null : (line.Length > 500 ? line[..500] : line));
    }
}
