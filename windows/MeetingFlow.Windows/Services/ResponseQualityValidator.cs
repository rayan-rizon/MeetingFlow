using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Mid-stream health status for early degenerate output detection.
/// </summary>
public enum StreamHealth
{
    Healthy,
    Warning,
    Degenerate
}

/// <summary>
/// Lightweight post-generation quality validator.
/// Runs pure heuristics on completed response text — no API calls needed.
/// </summary>
public readonly struct ResponseQualityScore
{
    public float BaseConfidence { get; init; }
    public float LengthAdherencePenalty { get; init; }
    public float FillerPenalty { get; init; }
    public float PlaceholderPenalty { get; init; }
    public float QuestionEchoPenalty { get; init; }
    public float SubstancePenalty { get; init; }
    public float LanguageMismatchPenalty { get; init; }
    public float CoherencePenalty { get; init; }

    public float TotalPenalty =>
        LengthAdherencePenalty + FillerPenalty + PlaceholderPenalty +
        QuestionEchoPenalty + SubstancePenalty + LanguageMismatchPenalty +
        CoherencePenalty;

    public float AdjustedConfidence => Math.Max(0f, BaseConfidence - TotalPenalty);

    public bool RequiresReplacement => AdjustedConfidence < 0.40f;
}

public static class ResponseQualityValidator
{
    private static readonly string[] FillerPhrases =
    {
        "Great question!", "Great question.", "That's a great question",
        "Certainly!", "Certainly,", "Absolutely!", "Absolutely,",
        "Sure!", "Sure,", "Of course!", "Of course,",
        "That's an excellent question", "What a great question",
        "I'm glad you asked", "Thanks for asking", "Thank you for asking",
        "Well, that's a really good question", "So, great question",
    };

    private static readonly Regex PlaceholderPattern = new(
        @"\[(?:Company|Insert|Your|X|Role|Position|Team|Project|Name|Placeholder).*?\]",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    public static ResponseQualityScore Validate(
        string responseText,
        string question,
        AdaptiveResponsePolicy policy,
        string? expectedLanguage = null,
        float baseConfidence = 0.85f)
    {
        var trimmed = responseText.Trim();
        var words = trimmed.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        var wordCount = words.Length;

        return new ResponseQualityScore
        {
            BaseConfidence = baseConfidence,
            LengthAdherencePenalty = CheckLengthAdherence(wordCount, policy),
            FillerPenalty = CheckFillerOpening(trimmed),
            PlaceholderPenalty = CheckPlaceholders(trimmed),
            QuestionEchoPenalty = CheckQuestionEcho(trimmed, question),
            SubstancePenalty = CheckMinimumSubstance(wordCount, policy.Band),
            LanguageMismatchPenalty = 0f, // Windows: skip NL language detection
            CoherencePenalty = 0f,
        };
    }

    /// <summary>
    /// Auto-fix common quality issues (filler stripping, placeholder removal).
    /// </summary>
    public static string AutoFix(string responseText)
    {
        var text = responseText;

        // Strip filler openings
        foreach (var filler in FillerPhrases)
        {
            if (text.StartsWith(filler, StringComparison.OrdinalIgnoreCase))
            {
                text = text[filler.Length..].TrimStart();
                if (text.Length > 0)
                    text = char.ToUpper(text[0]) + text[1..];
                break;
            }
        }

        // Remove placeholder brackets
        text = PlaceholderPattern.Replace(text, "").Trim();

        return text;
    }

    /// <summary>
    /// Mid-stream health check for early degenerate output detection.
    /// Checks for repetition and off-topic drift.
    /// </summary>
    public static StreamHealth StreamCheckpoint(
        string partialText,
        string question,
        string? expectedLanguage = null)
    {
        if (partialText.Length < 100)
            return StreamHealth.Healthy;

        // Repetition detection: compare trailing windows
        var threshold = AppConfig.StreamRepetitionThreshold;
        const int windowSize = 50;

        if (partialText.Length >= 100)
        {
            var lastStart = Math.Max(0, partialText.Length - windowSize);
            var lastWindow = partialText[lastStart..];

            var prevEnd = lastStart;
            var prevStart = Math.Max(0, prevEnd - windowSize);
            var prevWindow = partialText[prevStart..prevEnd];

            if (prevWindow.Length > 0)
            {
                var similarity = JaccardCharSimilarity(prevWindow, lastWindow);
                if (similarity > threshold)
                {
                    // Check a third window for confirmation
                    if (partialText.Length >= 150)
                    {
                        var thirdEnd = prevStart;
                        var thirdStart = Math.Max(0, thirdEnd - windowSize);
                        var thirdWindow = partialText[thirdStart..thirdEnd];
                        if (thirdWindow.Length > 0 && JaccardCharSimilarity(thirdWindow, lastWindow) > threshold)
                            return StreamHealth.Degenerate;
                    }
                    return StreamHealth.Warning;
                }
            }
        }

        // Off-topic detection (after 150+ chars)
        if (partialText.Length >= 150)
        {
            var questionWords = question.ToLowerInvariant()
                .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
                .Where(w => w.Length > 3)
                .ToHashSet();

            if (questionWords.Count >= 3)
            {
                var responseLower = partialText.ToLowerInvariant();
                var matchCount = questionWords.Count(w => responseLower.Contains(w));
                if (matchCount == 0)
                    return StreamHealth.Warning;
            }
        }

        return StreamHealth.Healthy;
    }

    /// <summary>
    /// Check if a new response is too similar to recent previous responses in the session.
    /// </summary>
    public static float CheckSessionCoherence(string newResponse, IReadOnlyList<string> previousResponses)
    {
        if (previousResponses.Count == 0) return 0f;

        var newWords = newResponse.ToLowerInvariant()
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
            .ToHashSet();

        if (newWords.Count < 10) return 0f;

        foreach (var previous in previousResponses)
        {
            var prevWords = previous.ToLowerInvariant()
                .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
                .ToHashSet();

            if (prevWords.Count == 0) continue;

            var intersection = newWords.Intersect(prevWords).Count();
            var union = newWords.Union(prevWords).Count();
            if (union == 0) continue;

            var similarity = (double)intersection / union;
            if (similarity > 0.60)
                return 0.10f;
        }
        return 0f;
    }

    private static float CheckLengthAdherence(int wordCount, AdaptiveResponsePolicy policy)
    {
        return (wordCount < policy.MinWords || wordCount > policy.MaxWords) ? 0.10f : 0f;
    }

    private static float CheckFillerOpening(string text)
    {
        var lowered = text.ToLowerInvariant();
        foreach (var filler in FillerPhrases)
        {
            if (lowered.StartsWith(filler.ToLowerInvariant()))
                return 0.15f;
        }
        return 0f;
    }

    private static float CheckPlaceholders(string text)
    {
        return PlaceholderPattern.IsMatch(text) ? 0.25f : 0f;
    }

    private static float CheckQuestionEcho(string responseText, string question)
    {
        if (string.IsNullOrWhiteSpace(question)) return 0f;

        // Extract first sentence
        var dotIdx = responseText.IndexOf('.');
        var qIdx = responseText.IndexOf('?');
        var endIdx = dotIdx >= 0 ? dotIdx : (qIdx >= 0 ? qIdx : Math.Min(100, responseText.Length));
        var firstSentence = responseText[..endIdx].ToLowerInvariant();

        var questionWords = question.ToLowerInvariant()
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
            .ToHashSet();
        var responseWords = firstSentence
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
            .ToHashSet();

        if (questionWords.Count == 0) return 0f;

        var overlap = (double)questionWords.Intersect(responseWords).Count() / questionWords.Count;
        return overlap > 0.70 ? 0.10f : 0f;
    }

    private static float CheckMinimumSubstance(int wordCount, AdaptiveResponseBand band)
    {
        return band switch
        {
            AdaptiveResponseBand.Standard or AdaptiveResponseBand.Expanded when wordCount < 10 => 0.30f,
            AdaptiveResponseBand.Short when wordCount < 5 => 0.20f,
            _ => 0f
        };
    }

    private static double JaccardCharSimilarity(string a, string b)
    {
        var aChars = new HashSet<char>(a.ToLowerInvariant());
        var bChars = new HashSet<char>(b.ToLowerInvariant());
        if (aChars.Count == 0 && bChars.Count == 0) return 0;
        var intersection = aChars.Intersect(bChars).Count();
        var union = aChars.Union(bChars).Count();
        return union == 0 ? 0 : (double)intersection / union;
    }
}
