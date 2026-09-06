using System;
using System.Linq;
using System.Text.RegularExpressions;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// UI-owned turn presence, matching macOS LiveTranscriptPresence. Empty engine
/// frames retain the last words through finalization; activity alone never opens
/// a bubble. Time is supplied by the host so hand-off behavior is testable.
/// </summary>
internal sealed class LiveTranscriptLane
{
    internal static readonly TimeSpan Linger = TimeSpan.FromMilliseconds(650);
    private DateTimeOffset? _hideAt;
    public string Text { get; private set; } = string.Empty;
    public bool IsVisible => Text.Length > 0;
    public bool IsPendingHide => _hideAt.HasValue;

    public void Update(string text, bool hasActivity, DateTimeOffset now)
    {
        var trimmed = text.Trim();
        if (trimmed.Length > 0)
        {
            Text = trimmed;
            _hideAt = null;
        }
        else if (hasActivity)
            _hideAt = null;
        else if (IsVisible)
            _hideAt ??= now + Linger;
    }

    public void Tick(DateTimeOffset now)
    {
        if (_hideAt is { } deadline && now >= deadline) Reset();
    }

    public void Commit(string committedText)
    {
        if (IsVisible && RepresentsSameTurn(committedText.Trim(), Text)) Reset();
    }

    internal static bool RepresentsSameTurn(string committed, string live)
    {
        if (committed.Length == 0 || live.Length == 0) return false;
        var finalWords = Regex.Split(committed.ToLowerInvariant(), @"[^\p{L}\p{N}]+").Where(s => s.Length > 0).ToArray();
        var liveWords = Regex.Split(live.ToLowerInvariant(), @"[^\p{L}\p{N}]+").Where(s => s.Length > 0).ToArray();
        if (finalWords.Length < 3 || liveWords.Length < 3)
            return committed.Equals(live, StringComparison.Ordinal) ||
                committed.StartsWith(live, StringComparison.Ordinal) || committed.EndsWith(live, StringComparison.Ordinal);
        int prefix = finalWords.Zip(liveWords).TakeWhile(pair => pair.First == pair.Second).Count();
        int overlap = finalWords.Intersect(liveWords).Count();
        return prefix >= 3 && overlap / (double)Math.Min(finalWords.Length, liveWords.Length) >= 0.65;
    }

    public void Reset()
    {
        Text = string.Empty;
        _hideAt = null;
    }
}
