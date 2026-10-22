using System.Collections.Generic;
using System.Text;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Words for deciding whether two transcripts are the same speech, as heard by the
/// microphone (through the speakers) and by speaker capture. Mirrors macOS
/// <c>ComparisonTokens</c>: unspaced scripts (Chinese, Japanese, Thai…) are compared
/// as character pairs, because space-splitting made a whole Japanese sentence one
/// token and two copies differing by one character never matched. macOS also folds
/// Traditional to Simplified Chinese; .NET has no portable transform for that.
/// </summary>
internal static class ComparisonTokens
{
    public static List<string> Tokens(string text)
    {
        var tokens = new List<string>();
        var spaced = new StringBuilder();
        var unspaced = new List<string>();

        void FlushSpaced()
        {
            if (spaced.Length > 1) tokens.Add(spaced.ToString());
            spaced.Clear();
        }
        void FlushUnspaced()
        {
            if (unspaced.Count == 1) tokens.Add(unspaced[0]);
            for (int i = 0; i + 1 < unspaced.Count; i++) tokens.Add(unspaced[i] + unspaced[i + 1]);
            unspaced.Clear();
        }

        foreach (var rune in text.ToLowerInvariant().EnumerateRunes())
        {
            if (Rune.IsLetterOrDigit(rune) || Rune.GetUnicodeCategory(rune) is System.Globalization.UnicodeCategory.NonSpacingMark or System.Globalization.UnicodeCategory.SpacingCombiningMark)
            {
                if (IsUnspacedScript(rune.Value))
                {
                    FlushSpaced();
                    unspaced.Add(rune.ToString());
                }
                else
                {
                    FlushUnspaced();
                    spaced.Append(rune.ToString());
                }
            }
            else
            {
                FlushSpaced();
                FlushUnspaced();
            }
        }
        FlushSpaced();
        FlushUnspaced();
        return tokens;
    }

    /// <summary>Same ranges as macOS <c>SpokenWordCount.isUnspacedScript</c>.</summary>
    internal static bool IsUnspacedScript(int value) =>
        value is (>= 0x3040 and <= 0x30FF) or (>= 0x31F0 and <= 0x31FF) or (>= 0x3400 and <= 0x4DBF)
            or (>= 0x4E00 and <= 0x9FFF) or (>= 0xF900 and <= 0xFAFF) or (>= 0xFF66 and <= 0xFF9F)
            or (>= 0x20000 and <= 0x2A6DF) or (>= 0x0E00 and <= 0x0E7F) or (>= 0x0E80 and <= 0x0EFF)
            or (>= 0x1000 and <= 0x109F) or (>= 0x1780 and <= 0x17FF);
}
