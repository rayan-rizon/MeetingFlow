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

    public void Hear(string draft, DateTime now)
    {
        string trimmed = draft.Trim();
        if (trimmed == _text) return;
        _text = trimmed;
        _changedAt = trimmed.Length == 0 ? null : now;
    }

    public void Clear()
    {
        _text = string.Empty;
        _changedAt = null;
    }

    /// <summary>The hypothesis, once it has stood unchanged for <see cref="StaleAfter"/>.</summary>
    public string? StaleDraft(DateTime now) =>
        _text.Length > 0 && _changedAt is { } changed && (now - changed).TotalSeconds >= StaleAfter ? _text : null;
}
