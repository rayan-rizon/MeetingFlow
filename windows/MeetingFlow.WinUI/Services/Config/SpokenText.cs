using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Language-aware text helpers (macOS parity: <c>SpokenWordCount</c>,
/// <c>SpokenLanguageDetector</c> and the language-name table in the shared core).
///
/// Splitting on whitespace treats a whole Japanese or Chinese sentence as one
/// word, which made every length check read those languages as "far too short".
/// And the live engines report no language, so a streamed turn used to be
/// stamped with the language the meeting was <em>configured</em> for rather than
/// the one actually spoken.
/// </summary>
public static class SpokenText
{
    /// <summary>Average characters per word in unspaced scripts (Han, kana, Thai...).</summary>
    public const int CharactersPerUnspacedWord = 2;

    /// <summary>The languages Meeting Flow can answer in, by code. Mirrors the shared core's table.</summary>
    private static readonly (string Code, string Name)[] Languages =
    [
        ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"),
        ("ja", "Japanese"), ("zh", "Chinese (Simplified)"), ("hi", "Hindi"),
        ("pt", "Portuguese"), ("ar", "Arabic"), ("ko", "Korean"), ("it", "Italian"),
        ("nl", "Dutch"), ("ru", "Russian"), ("tr", "Turkish"), ("pl", "Polish"),
        ("sv", "Swedish"), ("da", "Danish"), ("no", "Norwegian"), ("fi", "Finnish"),
        ("bn", "Bengali"),
    ];

    public static string? LanguageName(string? code)
    {
        if (string.IsNullOrEmpty(code)) return null;
        foreach (var (candidate, name) in Languages)
        {
            if (string.Equals(candidate, code, StringComparison.OrdinalIgnoreCase)) return name;
        }
        return null;
    }

    // ── Word counting ─────────────────────────────────────────────────────

    /// <summary>
    /// Words in <paramref name="text"/>, counting unspaced scripts at about two
    /// characters a word. Whitespace-separated languages count exactly as a
    /// whitespace split would.
    /// </summary>
    public static int WordCount(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return 0;
        int total = 0;
        foreach (var token in text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries))
        {
            int unspaced = 0;
            bool otherLetters = false;
            foreach (var rune in token.EnumerateRunes())
            {
                if (IsUnspacedScript(rune.Value)) unspaced++;
                else if (Rune.IsLetterOrDigit(rune)) otherLetters = true;
            }
            total += unspaced == 0
                ? 1
                : (otherLetters ? 1 : 0) + (unspaced + CharactersPerUnspacedWord - 1) / CharactersPerUnspacedWord;
        }
        return total;
    }

    /// <summary>Han, kana and the Southeast Asian scripts. Korean (Hangul) uses spaces and is excluded.</summary>
    public static bool IsUnspacedScript(int codePoint) =>
        codePoint is (>= 0x3040 and <= 0x30FF)     // Hiragana, Katakana
            or (>= 0x31F0 and <= 0x31FF)           // Katakana phonetic extensions
            or (>= 0x3400 and <= 0x4DBF)           // CJK extension A
            or (>= 0x4E00 and <= 0x9FFF)           // CJK unified ideographs
            or (>= 0xF900 and <= 0xFAFF)           // CJK compatibility ideographs
            or (>= 0xFF66 and <= 0xFF9F)           // Halfwidth katakana
            or (>= 0x20000 and <= 0x2A6DF)         // CJK extension B
            or (>= 0x0E00 and <= 0x0EFF)           // Thai, Lao
            or (>= 0x1000 and <= 0x109F)           // Myanmar
            or (>= 0x1780 and <= 0x17FF);          // Khmer

    // ── Spoken-language detection ─────────────────────────────────────────

    /// <summary>
    /// The language <paramref name="text"/> was spoken in, or <paramref name="fallback"/>.
    /// Decided from the script, which is reliable and needs no model. Latin-script
    /// languages cannot be told apart this way without guessing, so they keep the
    /// configured language rather than risk a wrong label.
    /// </summary>
    public static string DetectLanguage(string? text, string fallback)
    {
        string resolvedFallback = string.Equals(fallback, "auto", StringComparison.OrdinalIgnoreCase) ? "en" : fallback;
        if (string.IsNullOrWhiteSpace(text)) return resolvedFallback;

        int kana = 0, han = 0, hangul = 0, arabic = 0, devanagari = 0, bengali = 0, cyrillic = 0, thai = 0, letters = 0;
        foreach (var rune in text.EnumerateRunes())
        {
            if (!Rune.IsLetter(rune)) continue;
            letters++;
            int cp = rune.Value;
            if (cp is >= 0x3040 and <= 0x30FF) kana++;
            else if (cp is (>= 0x3400 and <= 0x4DBF) or (>= 0x4E00 and <= 0x9FFF)) han++;
            else if (cp is (>= 0xAC00 and <= 0xD7AF) or (>= 0x1100 and <= 0x11FF)) hangul++;
            else if (cp is >= 0x0600 and <= 0x06FF) arabic++;
            else if (cp is >= 0x0900 and <= 0x097F) devanagari++;
            else if (cp is >= 0x0980 and <= 0x09FF) bengali++;
            else if (cp is >= 0x0400 and <= 0x04FF) cyrillic++;
            else if (cp is >= 0x0E00 and <= 0x0E7F) thai++;
        }
        if (letters == 0) return resolvedFallback;

        // Japanese mixes kanji with kana, so any kana settles it before Han does.
        (string Code, int Count)[] scripts =
        [
            ("ja", kana > 0 ? kana + han : 0), ("zh", kana == 0 ? han : 0), ("ko", hangul),
            ("ar", arabic), ("hi", devanagari), ("bn", bengali), ("ru", cyrillic), ("th", thai),
        ];
        foreach (var (code, count) in scripts)
        {
            // Over half of the letters, and enough of them to be more than a stray character.
            if (count >= 2 && count * 2 > letters && LanguageName(code) is not null) return code;
        }
        return resolvedFallback;
    }

    // ── Answer language ───────────────────────────────────────────────────

    /// <summary>The system-prompt language rule: the Output Language is the default.</summary>
    public static string LanguageRule(string outputLanguage)
    {
        string name = LanguageName(outputLanguage) ?? $"the language with code: {outputLanguage}";
        return $"Respond in {name}. If the latest question is in another language, answer in that language.";
    }

    /// <summary>
    /// Per-question line naming the language of <em>this</em> question, or null when it
    /// is already the Output Language. Identical to the shared core's text.
    /// </summary>
    public static string? LanguageDirective(string? turnLanguage, string outputLanguage)
    {
        if (string.IsNullOrEmpty(turnLanguage) ||
            string.Equals(turnLanguage, outputLanguage, StringComparison.OrdinalIgnoreCase) ||
            string.Equals(turnLanguage, "auto", StringComparison.OrdinalIgnoreCase)) return null;
        string? spoken = LanguageName(turnLanguage);
        if (spoken is null) return null;
        string output = LanguageName(outputLanguage) ?? outputLanguage;
        return $"The question above is in {spoken}. Answer in {spoken}, not {output}.";
    }
}
