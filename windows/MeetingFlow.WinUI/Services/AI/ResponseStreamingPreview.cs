using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Decides when streamed text is worth showing and when a finished stream is
/// worth keeping. Port of <c>ResponseStreamingPreviewPolicy</c> (macOS). Without
/// it Windows displayed every raw delta: stray <c>""</c> artifacts, one-word
/// fragments of a short reply, and a generic "Got it" opener for a question it
/// had not yet addressed all flashed on screen before the real answer.
/// </summary>
internal static class ResponseStreamingPreview
{
    private static readonly HashSet<string> KnownArtifacts = ["\"\"", "(\"\")", "“”", "('')", "''"];
    private static readonly string[] PrefixArtifacts = ["(\"\")", "\"\"", "“”", "('')", "''"];
    private static readonly HashSet<string> Exclusions = ["...", "---", "==="];
    private static readonly char[] TerminalCharacters = [
        '.', '!', '?', ')', ']', '}', '"', '\'', '»', '”', '’',
        // Every script's full stop, as on macOS: the danda, CJK and Arabic marks.
        '।', '॥', '。', '！', '？', '．', '؟', '۔',
    ];

    private static readonly Regex LeadingBullet = new(
        "(?m)^(\\s*)[\\-\\u2022\\*]\\s*(?=[A-Za-z\"'\\u201C])",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);

    private static readonly Regex OrderedListPrefix = new(
        @"^[0-9]+\.\s+",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);

    private static readonly string[] GenericOpeners =
        ["got it", "absolutely", "sure", "understood", "makes sense", "thanks", "thank you"];

    private static readonly HashSet<string> StopWords =
    [
        "that", "this", "with", "have", "your", "you", "and", "the", "for", "are", "will",
        "would", "could", "should", "throughout",
    ];

    /// <summary>A completed stream is accepted when it ended cleanly, or is long and ends like prose.</summary>
    public static bool ShouldAcceptCompletedStream(string fullText, bool finishedCleanly)
    {
        string trimmed = (fullText ?? string.Empty).Trim();
        if (trimmed.Length == 0) return false;
        if (finishedCleanly) return true;
        return WordCount(trimmed) >= 12 && HasTerminalEnding(trimmed);
    }

    public static bool HasTerminalEnding(string text)
    {
        string trimmed = (text ?? string.Empty).Trim();
        return trimmed.Length > 0 && Array.IndexOf(TerminalCharacters, trimmed[^1]) >= 0;
    }

    public static bool ShouldRenderStreamingPreview(string text)
    {
        string trimmed = (text ?? string.Empty).Trim();
        if (trimmed.Length == 0) return false;

        if (KnownArtifacts.Contains(trimmed.Replace(" ", string.Empty))) return false;
        if (trimmed.Any(char.IsLetterOrDigit)) return true;

        bool meaningful = trimmed
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
            .Select(word => word.Trim(PunctuationCharacters(word)))
            .Any(word => word.Length >= 3 && !Exclusions.Contains(word));
        return meaningful || trimmed.Length >= 6;
    }

    public static bool ShouldDisplayStreamingPreview(
        string previewText,
        string question,
        string? expectedLanguage,
        AdaptiveResponsePolicy policy)
    {
        string trimmed = (previewText ?? string.Empty).Trim();
        if (!ShouldRenderStreamingPreview(trimmed)) return false;

        int wordCount = WordCount(trimmed);
        return ShouldDisplayMicroPreview(trimmed, policy)
            && ShouldDisplayRelevantPreview(trimmed, question, expectedLanguage, wordCount)
            && ShouldDisplayShortPreview(trimmed, wordCount, policy);
    }

    private static bool ShouldDisplayMicroPreview(string text, AdaptiveResponsePolicy policy) =>
        policy.Band != AdaptiveResponseBand.Micro || HasTerminalEnding(text);

    private static bool ShouldDisplayRelevantPreview(string text, string question, string? expectedLanguage, int wordCount)
    {
        if (wordCount > 24) return true;
        if (ResponseQualityValidator.IsLikelyGenericOffTopic(text, question, expectedLanguage)) return false;
        return !IsGenericAcknowledgementPreview(text, question);
    }

    private static bool ShouldDisplayShortPreview(string text, int wordCount, AdaptiveResponsePolicy policy) =>
        policy.Band != AdaptiveResponseBand.Short || HasTerminalEnding(text) || wordCount >= 4;

    private static bool IsGenericAcknowledgementPreview(string text, string question)
    {
        string lowered = text.ToLowerInvariant();
        if (!GenericOpeners.Any(opener => lowered.StartsWith(opener, StringComparison.Ordinal))) return false;

        var questionWords = SplitLettersAndDigits((question ?? string.Empty).ToLowerInvariant());
        if (questionWords.Count < 8) return false;

        var promptKeywords = questionWords
            .Where(word => word.Length >= 5 && !StopWords.Contains(word))
            .ToHashSet(StringComparer.Ordinal);
        if (promptKeywords.Count == 0) return true;

        return !promptKeywords.Any(keyword => lowered.Contains(keyword, StringComparison.Ordinal));
    }

    /// <summary>Strip markdown emphasis, list markers and empty-quote artifacts from streamed text.</summary>
    public static string NormalizedStreamingPreviewText(string text, bool preserveFormatting = false)
    {
        if (preserveFormatting) return text;
        string output = NormalizedResponseText(text);
        output = LeadingBullet.Replace(output, "$1");

        return string.Join(
            "\n",
            output.Split(new[] { "\r\n", "\n", "\r" }, StringSplitOptions.None).Select(NormalizedPreviewLine));
    }

    public static string NormalizedResponseText(string text)
    {
        string output = text ?? string.Empty;
        foreach (string artifact in PrefixArtifacts)
        {
            if (!output.StartsWith(artifact, StringComparison.Ordinal)) continue;
            output = output[artifact.Length..].TrimStart();
        }

        return output.Replace("**", string.Empty).Replace("__", string.Empty);
    }

    private static string NormalizedPreviewLine(string line)
    {
        int indentLength = 0;
        while (indentLength < line.Length && (line[indentLength] == ' ' || line[indentLength] == '\t')) indentLength++;
        string indent = line[..indentLength];
        string trimmed = line.Trim(' ', '\t');

        foreach (string prefix in new[] { "- ", "* ", "• " })
        {
            if (trimmed.StartsWith(prefix, StringComparison.Ordinal)) return indent + trimmed[2..];
        }

        Match ordered = OrderedListPrefix.Match(trimmed);
        return ordered.Success ? indent + trimmed[ordered.Length..] : line;
    }

    private static int WordCount(string text) =>
        text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length;

    private static List<string> SplitLettersAndDigits(string text)
    {
        var words = new List<string>();
        var current = new System.Text.StringBuilder();
        foreach (char ch in text)
        {
            if (char.IsLetterOrDigit(ch)) { current.Append(ch); continue; }
            if (current.Length > 0) { words.Add(current.ToString()); current.Clear(); }
        }
        if (current.Length > 0) words.Add(current.ToString());
        return words;
    }

    private static char[] PunctuationCharacters(string word) =>
        word.Where(char.IsPunctuation).Distinct().ToArray();
}
