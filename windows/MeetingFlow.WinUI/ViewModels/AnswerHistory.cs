using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>
/// The answers the overlay can step back through, and the one on screen.
///
/// Bounded like macOS: the transcript and the saved meeting report stay the long-lived
/// records, and this is only the in-memory picker. A new answer always pulls the view back
/// to the latest, and a refinement replaces the answer it reshapes.
/// </summary>
internal sealed class AnswerHistory
{
    public const int Limit = 200;

    private readonly List<ResponseHistoryItem> _items = [];
    private int _cursor = -1;

    public int Count => _items.Count;
    public bool HasMultiple => _items.Count > 1;

    /// <summary>The answer on screen, or <c>null</c> before the first one.</summary>
    public ResponseHistoryItem? Current => _cursor >= 0 && _cursor < _items.Count ? _items[_cursor] : null;

    public ResponseHistoryItem? Latest => _items.Count > 0 ? _items[^1] : null;

    public bool IsAtNewest => _cursor == _items.Count - 1;
    public bool IsBrowsingEarlier => _cursor >= 0 && _cursor < _items.Count - 1;
    public bool CanGoEarlier => _cursor > 0;
    public bool CanGoNewer => _cursor < _items.Count - 1;

    public string IndexText => _items.Count > 0 ? $"{_cursor + 1}/{_items.Count}" : string.Empty;
    public string PositionText => $"{Math.Max(1, _cursor + 1)} of {_items.Count}";

    /// <summary>Adds an answer and shows it. <paramref name="replacesLatest"/> swaps out the newest
    /// answer first, for a refinement or a corrected question.</summary>
    public void Record(ResponseHistoryItem answer, bool replacesLatest)
    {
        if (replacesLatest && _items.Count > 0) _items.RemoveAt(_items.Count - 1);
        _items.Add(answer);
        Trim();
        _cursor = _items.IndexOf(answer);
        if (_cursor < 0) _cursor = _items.Count - 1;
    }

    /// <summary>Puts back answers saved before a clear, showing the latest.</summary>
    public void Restore(IEnumerable<ResponseHistoryItem> answers)
    {
        _items.Clear();
        _items.AddRange(answers);
        Trim();
        _cursor = _items.Count - 1;
    }

    public void Clear()
    {
        _items.Clear();
        _cursor = -1;
    }

    public bool StepEarlier()
    {
        if (_cursor <= 0) return false;
        _cursor--;
        return true;
    }

    public bool StepNewer()
    {
        if (_cursor >= _items.Count - 1) return false;
        _cursor++;
        return true;
    }

    public bool JumpToNewest()
    {
        if (_items.Count == 0) return false;
        _cursor = _items.Count - 1;
        return true;
    }

    /// <summary>A copy, so a clear that is later undone brings back exactly these answers.</summary>
    public IReadOnlyList<ResponseHistoryItem> Snapshot() => [.. _items];

    /// <summary>The newest <paramref name="count"/> answers, oldest first.</summary>
    public IReadOnlyList<ResponseHistoryItem> Recent(int count) =>
        _items.Skip(Math.Max(0, _items.Count - count)).ToList();

    /// <summary>The two answers before the one on screen, newest first. While a new answer is
    /// being written every finished answer is earlier.</summary>
    public IReadOnlyList<ResponseHistoryItem> Preceding(bool includeCurrent) =>
        _items.Take(includeCurrent ? _items.Count : Math.Max(0, _cursor)).TakeLast(2).Reverse().ToArray();

    private void Trim()
    {
        var excess = _items.Count - Limit;
        if (excess > 0) _items.RemoveRange(0, excess);
    }
}
