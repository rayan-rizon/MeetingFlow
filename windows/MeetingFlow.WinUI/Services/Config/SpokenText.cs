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
    /// Identify spoken language with the shared offline detector, including
    /// Latin-script language switches. Ambiguous snippets retain the fallback.
    /// </summary>
    public static string DetectLanguage(string? text, string fallback) =>
        uniffi.meeting_flow_core.MeetingFlowCoreMethods.DetectSpokenLanguage(text ?? string.Empty, fallback);

    // ── Typed questions ───────────────────────────────────────────────────

    /// <summary>Whether answers follow the question's language (Auto-detect) rather than the Answer Language.</summary>
    public static bool FollowsQuestion(string meetingLanguageCode) =>
        string.Equals(meetingLanguageCode, "auto", StringComparison.OrdinalIgnoreCase);

    /// <summary>
    /// The language a typed question is written in, read the way live speech is, so the
    /// answer follows it exactly as it would if the question had been spoken. A typed turn
    /// used to be stamped with the Answer Language whatever it said, so an English question
    /// in a Bangla profile was answered in Bangla under Auto-detect. A specific Meeting Audio
    /// Language keeps the Answer Language (macOS parity: <c>typedLanguage</c>). Text too short
    /// to tell keeps the meeting language.
    /// </summary>
    public static string TypedLanguage(string? text, string meetingLanguageCode, string outputLanguage) =>
        FollowsQuestion(meetingLanguageCode) ? DetectLanguage(text, "en") : outputLanguage;

    /// <summary>
    /// The LANGUAGE line for a typed question about a screenshot, or null when the question is
    /// already in the Answer Language or nothing was typed (the default question is ours).
    /// </summary>
    public static string? TypedQuestionLanguageLine(string? typed, string meetingLanguageCode, string outputLanguage)
    {
        if (string.IsNullOrWhiteSpace(typed)) return null;
        string language = DetectLanguage(typed, FollowsQuestion(meetingLanguageCode) ? "en" : meetingLanguageCode);
        return LanguageDirective(language, outputLanguage, FollowsQuestion(meetingLanguageCode));
    }

    /// <summary>
    /// The language name to answer a typed note in, when it is written in a different language than
    /// the answer on screen and answers follow the question (Auto-detect); otherwise null.
    /// </summary>
    public static string? SteeringNoteLanguage(string? note, string answerLanguage, string meetingLanguageCode)
    {
        if (!FollowsQuestion(meetingLanguageCode)) return null;
        string language = DetectLanguage(note, answerLanguage);
        return string.Equals(language, answerLanguage, StringComparison.OrdinalIgnoreCase) ? null : LanguageName(language);
    }

    // ── Answer language ───────────────────────────────────────────────────

    /// <summary>The system-prompt language rule: the Output Language is the default.</summary>
    public static string LanguageRule(string outputLanguage)
    {
        string name = LanguageName(outputLanguage) ?? $"the language with code: {outputLanguage}";
        return $"Respond in {name}. A LANGUAGE line on the latest question, when present, names the language to answer in instead.";
    }

    /// <summary>
    /// Per-question line naming the language of <em>this</em> question, or null when it
    /// is already the Output Language. Identical to the shared core's text.
    /// </summary>
    public static string? LanguageDirective(string? turnLanguage, string outputLanguage, bool followsQuestion = true) =>
        BuildLanguageDirective(new LanguageDirectiveRequest(turnLanguage, outputLanguage, followsQuestion));

    private readonly record struct LanguageDirectiveRequest(
        string? QuestionLanguage, string AnswerLanguage, bool FollowQuestion);

    private static bool NeedsLanguageDirective(LanguageDirectiveRequest request)
    {
        if (string.IsNullOrEmpty(request.QuestionLanguage)) return false;
        if (string.Equals(request.QuestionLanguage, request.AnswerLanguage, StringComparison.OrdinalIgnoreCase)) return false;
        return !FollowsQuestion(request.QuestionLanguage);
    }

    private static string? BuildLanguageDirective(LanguageDirectiveRequest request)
    {
        if (!NeedsLanguageDirective(request)) return null;
        string? spoken = LanguageName(request.QuestionLanguage);
        if (spoken is null) return null;
        string output = LanguageName(request.AnswerLanguage) ?? request.AnswerLanguage;
        // With a specific Meeting Audio Language the Answer Language always wins; only
        // Auto-detect follows the question. macOS parity: ConversationContextManager.languageDirective.
        if (!request.FollowQuestion)
            return $"The question above is in {spoken}, but answer in {output}, the language chosen for answers.";
        return $"The question above is in {spoken}. Answer in {spoken}, not {output}.";
    }
}
