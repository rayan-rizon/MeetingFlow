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
    /// <summary>When this line became visible.</summary>
    public DateTimeOffset StartedAt { get; private set; }
    // macOS sameStartTolerance, widened for a lane that starts when its first
    // words show rather than at the turn's audio onset.
    internal static readonly TimeSpan SameStartTolerance = TimeSpan.FromSeconds(0.75);
    public bool IsVisible => Text.Length > 0;
    public bool IsPendingHide => _hideAt.HasValue;

    public void Update(string text, bool hasActivity, DateTimeOffset now)
    {
        var trimmed = text.Trim();
        if (trimmed.Length > 0)
        {
            if (!IsVisible) StartedAt = now;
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

    /// <param name="committedAudioStart">When the committed turn's audio began.</param>
    public void Commit(string committedText, DateTimeOffset? committedAudioStart = null)
    {
        if (!IsVisible) return;
        // The committed turn began before this line showed its first words: it is
        // the same turn, whatever words the final settled on. Words alone missed
        // a final that rewrote the opening, and the live line stayed beside its
        // own committed bubble: two bubbles, then one.
        bool sameTurn = committedAudioStart is { } start
            && start <= StartedAt + SameStartTolerance && start >= StartedAt - TimeSpan.FromSeconds(30);
        if (sameTurn || RepresentsSameTurn(committedText.Trim(), Text)) Reset();
    }

    internal static bool RepresentsSameTurn(string committed, string live)
    {
        if (committed.Length == 0 || live.Length == 0) return false;
        var finalWords = Regex.Split(committed.ToLowerInvariant(), @"[^\p{L}\p{N}]+").Where(s => s.Length > 0).ToArray();
        var liveWords = Regex.Split(live.ToLowerInvariant(), @"[^\p{L}\p{N}]+").Where(s => s.Length > 0).ToArray();
        if (finalWords.Length < 3 || liveWords.Length < 3)
            return committed.Equals(live, StringComparison.Ordinal) ||
                committed.StartsWith(live, StringComparison.Ordinal) || committed.EndsWith(live, StringComparison.Ordinal);
        int overlap = finalWords.Intersect(liveWords).Count();
        return LiveOpeningAppears(liveWords, finalWords)
            && overlap / (double)Math.Min(finalWords.Length, liveWords.Length) >= 0.65;
    }

    /// <summary>
    /// The live line's first three words anywhere in the committed line, not only
    /// at its start: a continuation is committed as the end of the earlier turn.
    /// </summary>
    internal static bool LiveOpeningAppears(string[] live, string[] committed)
    {
        if (live.Length < 3 || committed.Length < 3) return false;
        for (int i = 0; i + 3 <= committed.Length; i++)
            if (committed[i] == live[0] && committed[i + 1] == live[1] && committed[i + 2] == live[2]) return true;
        return false;
    }

    public void Reset()
    {
        Text = string.Empty;
        StartedAt = default;
        _hideAt = null;
    }
}
