using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// A live lane's hypothesis that has stopped changing. Mirrors macOS
/// <c>StreamedDraftWatchdog</c>.
///
/// A provider that hears fan noise can show a one-word hypothesis and never end the
/// turn: it waits for a silence the noise never gives it. The row stayed under
/// LISTENING and nothing was committed. Real speech moves the hypothesis every
/// second or so, so one that has not changed for <see cref="StaleAfter"/> is over.
/// </summary>
internal sealed class StreamedDraftWatchdog
{
    public const double StaleAfter = 4.0;

    private string _text = string.Empty;
    private DateTime? _changedAt;

    /// <summary>Where the hypothesis's words lie on the stream clock, when the provider times draft words.</summary>
    public (double Start, double End)? Window { get; private set; }

    /// <summary>When the current hypothesis was first heard.</summary>
    public DateTime? HeardAt => _changedAt;

    /// <summary>When the current hypothesis goes stale.</summary>
    public DateTime? Deadline => _changedAt?.AddSeconds(StaleAfter);

    /// <summary>
    /// Returns whether the hypothesis changed. A provider repeats an unchanged
    /// hypothesis many times a second; a repeat must not move the deadline
    /// (2026-11-13: Flux repeated "no" until the next reply).
    /// </summary>
    public bool Hear(string draft, DateTime now, (double Start, double End)? window = null)
    {
        string trimmed = draft.Trim();
        if (trimmed == _text)
        {
            if (window is not null) Window = window;
            return false;
        }
        _text = trimmed;
        _changedAt = trimmed.Length == 0 ? null : now;
        Window = trimmed.Length == 0 ? null : window;
        return true;
    }

    public void Clear()
    {
        _text = string.Empty;
        _changedAt = null;
        Window = null;
    }

    /// <summary>The hypothesis, once it has stood unchanged for <see cref="StaleAfter"/>.</summary>
    public string? StaleDraft(DateTime now) =>
        _text.Length > 0 && _changedAt is { } changed && (now - changed).TotalSeconds >= StaleAfter ? _text : null;
}

/// <summary>
/// A turn committed from a stale hypothesis, kept so the provider's own end of the
/// same turn does not commit it again. Mirrors macOS <c>ForcedStreamEnd</c>.
/// </summary>
internal sealed record ForcedStreamEnd(string Text, DateTime At, (double Start, double End)? Window, DateTime HeardAt)
{
    /// <summary>
    /// Whether words at <paramref name="final"/> (stream clock) are the audio this
    /// hypothesis already committed. Identical text is not enough: two identical
    /// short replies are two turns. With both word windows known, the final repeats
    /// the hypothesis only if it starts before the hypothesis's words ended. Without
    /// draft word times (relayed providers), <paramref name="earliestWallStart"/> —
    /// the earliest the final's words can have begun — decides: a hypothesis shows
    /// only words already spoken, so a final whose words began after it was shown
    /// is new speech. With neither, text decides, as before.
    /// </summary>
    public bool CoversSameAudio((double Start, double End)? final, DateTime? earliestWallStart)
    {
        if (final is { } words && Window is { } shown) return words.Start <= shown.End;
        if (earliestWallStart is { } start) return start <= HeardAt;
        return true;
    }
}
