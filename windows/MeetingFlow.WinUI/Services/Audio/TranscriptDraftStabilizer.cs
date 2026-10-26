using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Converts revisable speech hypotheses into an append-only display draft.
/// Words are promoted only after three consecutive hypotheses agree, while the
/// newest trailing word remains guarded. This is the Windows counterpart to
/// macOS TranscriptDraftStabilizer.
/// </summary>
public sealed class TranscriptDraftStabilizer
{
    private readonly int _agreementCount;
    private readonly int _guardedTrailingWords;
    private readonly List<IReadOnlyList<Word>> _recent = [];
    private readonly List<Word> _stable = [];

    public TranscriptDraftStabilizer(int agreementCount = 3, int guardedTrailingWords = 1)
    {
        _agreementCount = Math.Max(2, agreementCount);
        _guardedTrailingWords = Math.Max(0, guardedTrailingWords);
    }

    public string Ingest(string hypothesis)
    {
        var words = WordsIn(hypothesis);
        if (words.Count == 0) return Text;

        // A rolling audio window drops a different set of opening words on every pass. Align it to
        // the accepted draft before comparing recent hypotheses; comparing their raw prefixes never
        // reaches agreement once the window starts moving, so nothing streamed. Only an exact
        // overlap of at least two words can bridge the window, and new words still need consensus.
        // macOS parity: TranscriptDraftStabilizer.ingest.
        if (_stable.Count > 0 && !StartsWith(words, _stable))
        {
            int bridge = LongestOverlap(_stable, words);
            if (bridge >= 2) words = _stable.Concat(words.Skip(bridge)).ToList();
        }

        _recent.Add(words);
        while (_recent.Count > _agreementCount)
            _recent.RemoveAt(0);
        if (_recent.Count < _agreementCount) return Text;

        var agreed = CommonPrefix(_recent);
        int safeCount = Math.Max(0, agreed.Count - _guardedTrailingWords);
        if (safeCount == 0) return Text;

        var promotable = agreed.Take(safeCount).ToList();
        if (_stable.Count == 0)
        {
            _stable.AddRange(promotable);
            return Text;
        }

        if (StartsWith(promotable, _stable))
        {
            _stable.AddRange(promotable.Skip(_stable.Count));
            return Text;
        }

        int overlap = LongestOverlap(_stable, promotable);
        if (overlap >= 2)
            _stable.AddRange(promotable.Skip(overlap));
        return Text;
    }

    public string Text => string.Join(' ', _stable.Select(word => word.Display));

    public void Reset()
    {
        _recent.Clear();
        _stable.Clear();
    }

    private static List<Word> WordsIn(string text) => text
        .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
        .Select(display => new Word(display, Normalize(display)))
        .Where(word => word.Comparison.Length > 0)
        .ToList();

    private static string Normalize(string value) => new string(value
        .Where(character => !char.IsPunctuation(character))
        .ToArray())
        .Trim()
        .ToLowerInvariant();

    private static List<Word> CommonPrefix(IReadOnlyList<IReadOnlyList<Word>> hypotheses)
    {
        if (hypotheses.Count == 0) return [];
        int shortest = hypotheses.Min(hypothesis => hypothesis.Count);
        var result = new List<Word>();
        for (int index = 0; index < shortest; index++)
        {
            var comparison = hypotheses[0][index].Comparison;
            if (hypotheses.Any(hypothesis => hypothesis[index].Comparison != comparison)) break;
            // Preserve the original spoken casing while comparing normalized
            // hypotheses. Later recognizer revisions often lowercase text.
            result.Add(hypotheses[0][index]);
        }
        return result;
    }

    private static bool StartsWith(IReadOnlyList<Word> words, IReadOnlyList<Word> prefix)
    {
        if (words.Count < prefix.Count) return false;
        return prefix.Select((word, index) => word.Comparison == words[index].Comparison).All(value => value);
    }

    private static int LongestOverlap(IReadOnlyList<Word> stable, IReadOnlyList<Word> incoming)
    {
        int maximum = Math.Min(stable.Count, incoming.Count);
        for (int count = maximum; count >= 1; count--)
        {
            bool matches = true;
            for (int index = 0; index < count; index++)
            {
                if (stable[stable.Count - count + index].Comparison != incoming[index].Comparison)
                {
                    matches = false;
                    break;
                }
            }
            if (matches) return count;
        }
        return 0;
    }

    private readonly record struct Word(string Display, string Comparison);
}
