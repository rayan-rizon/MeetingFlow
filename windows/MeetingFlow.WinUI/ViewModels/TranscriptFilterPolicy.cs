using System;

namespace MeetingFlow.WinUI.ViewModels;

internal static class TranscriptFilterPolicy
{
    internal static bool Includes(TranscriptItem item, string? query, bool onlyPinned)
    {
        if (onlyPinned && !item.IsPinned) return false;
        var matches = string.IsNullOrWhiteSpace(query) ||
            item.Text.IndexOf(query, StringComparison.OrdinalIgnoreCase) >= 0;
        return onlyPinned ? matches : matches || item.IsPinned;
    }
}
