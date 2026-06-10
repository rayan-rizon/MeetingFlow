using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using CoreResponseBand = uniffi.meeting_flow_core.ResponseBand;
using CoreStreamHealth = uniffi.meeting_flow_core.StreamHealth;

namespace MeetingFlow.WinUI.Services;

// ── Stream health ─────────────────────────────────────────────────────────────

/// <summary>
/// Mid-stream health status for early degenerate output detection.
/// Port of StreamHealth (macOS).
/// </summary>
public enum StreamHealth
{
    Healthy,
    Warning,
    Degenerate
}

// ── Quality score ─────────────────────────────────────────────────────────────

/// <summary>
/// Lightweight quality score returned after validating a completed AI response.
/// Port of ResponseQualityScore (macOS). Matches all fields 1:1.
/// </summary>
public readonly struct ResponseQualityScore
{
    public float BaseConfidence          { get; init; }
    public float LengthAdherencePenalty  { get; init; }
    public float FillerPenalty           { get; init; }
    public float PlaceholderPenalty      { get; init; }
    public float QuestionEchoPenalty     { get; init; }
    public float SubstancePenalty        { get; init; }
    public float LanguageMismatchPenalty { get; init; }
    public float CoherencePenalty        { get; init; }
    public float TruncationPenalty       { get; init; }

    public float TotalPenalty =>
        LengthAdherencePenalty + FillerPenalty + PlaceholderPenalty +
        QuestionEchoPenalty + SubstancePenalty + LanguageMismatchPenalty +
        CoherencePenalty + TruncationPenalty;

    public float AdjustedConfidence => MathF.Max(0f, BaseConfidence - TotalPenalty);

    /// <summary>
    /// Whether the response quality is too low and should trigger regeneration or template fallback.
    /// Threshold 0.25 — macOS parity. Only truly degenerate output falls back.
    /// </summary>
    public bool RequiresReplacement => AdjustedConfidence < 0.25f || TruncationPenalty >= 0.35f;
}

// ── Validator ─────────────────────────────────────────────────────────────────

/// <summary>
/// Lightweight, synchronous post-generation quality validator.
/// Runs pure heuristics on completed response text — no API calls needed.
/// Full port of ResponseQualityValidator.swift (macOS). All checks match macOS exactly.
/// </summary>
public static class ResponseQualityValidator
{
    // ── Client-call jargon ────────────────────────────────────────────────

    private static readonly string[] ClientCallJargonTerms =
    [
        "kafka", "kubernetes", "redis", "cassandra", "graphql", "microservices",
        "event-driven", "latency", "throughput", "sharding", "cqrs", "saga",
        "distributed tracing", "grpc", "terraform", "helm", "istio"
    ];

    private static readonly string[] ClientCallSelfFocusedPrefixes =
    [
        "i have experience with",
        "i have a lot of experience",
        "my experience with",
        "my background in",
        "in my experience,",
        "i've spent years",
        "i've worked extensively",
        "i've been doing this",
        "i spent several years",
        "i led the",
        "i built the",
        "i managed the",
        "at my previous company",
        "at my last company"
    ];

    private static readonly string[] ClientCallPreferredOpeners =
    [
        "absolutely", "happy to help", "it sounds like", "from your perspective",
        "for your situation", "the key thing for you", "that makes sense"
    ];

    private static readonly string[] KnownMergedFragments =
    [
        "thekey", "themost", "focuson", "goingwell", "digginginto", "directlytranslates",
        "toreproduce", "confirmthe", "meantthat", "duringpeak", "wherethe",
        "increasedoperational", "latencyona", "stabledelivery", "criticalincidents",
        "apidesigns", "directlydrive", "thismeant", "thisallowed", "myapproach",
        "asituation", "irecall", "forthat", "andthe"
    ];

    // ── Relevance guard ───────────────────────────────────────────────────

    /// <summary>
    /// Detect short, generic acknowledgements that fail to answer the actual question.
    /// Port of isLikelyGenericOffTopic (macOS).
    /// </summary>
    public static bool IsLikelyGenericOffTopic(string responseText, string question, string? expectedLanguage)
    {
        var response = responseText.Trim();
        var questionTrimmed = question.Trim();
        if (string.IsNullOrEmpty(response) || string.IsNullOrEmpty(questionTrimmed)) return false;

        // Only run strict check for English content
        if (!string.IsNullOrEmpty(expectedLanguage) && expectedLanguage != "en")
            return false;

        var responseLower = response.ToLowerInvariant();
        var responseWords = responseLower.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length;

        string[] genericOpeners =
        [
            "that sounds like", "sounds like a great", "great plan",
            "that's a great", "good plan", "excellent plan"
        ];
        bool hasGenericOpening = genericOpeners.Any(responseLower.Contains);

        var stopWords = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for",
            "of", "with", "it", "is", "are", "was", "were", "be", "been", "being",
            "this", "that", "these", "those", "you", "your", "i"
        };

        var questionKeywords = questionTrimmed
            .ToLowerInvariant()
            .Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .Select(w => w.Trim('.', ',', '?', '!', ';', ':'))
            .Where(w => w.Length > 3 && !stopWords.Contains(w))
            .ToHashSet(StringComparer.OrdinalIgnoreCase);

        if (questionKeywords.Count < 3) return false;

        int keywordMatches = questionKeywords.Count(k => responseLower.Contains(k));
        bool isCompleteSentence = responseLower.Contains('.') || responseLower.Contains('!') || responseLower.Contains('?');

        if (keywordMatches == 0 && responseWords <= 14 && !isCompleteSentence)
            return true;

        if (hasGenericOpening && responseWords <= 24 && keywordMatches == 0 && !isCompleteSentence)
            return true;

        return false;
    }

    // ── Client-call guards ────────────────────────────────────────────────

    public static bool HasUnpromptedClientCallJargon(string responseText, string question)
    {
        var response = responseText.ToLowerInvariant();
        var prompt = question.ToLowerInvariant();
        return ClientCallJargonTerms.Any(j => response.Contains(j) && !prompt.Contains(j));
    }

    public static bool HasSelfFocusedClientCallOpening(string responseText)
    {
        var firstSentence = responseText
            .Split(new[] { '.', '!', '?' }, StringSplitOptions.RemoveEmptyEntries)
            .FirstOrDefault()
            ?.Trim()
            .ToLowerInvariant() ?? string.Empty;

        if (string.IsNullOrEmpty(firstSentence)) return false;
        if (ClientCallPreferredOpeners.Any(firstSentence.StartsWith)) return false;
        return ClientCallSelfFocusedPrefixes.Any(firstSentence.StartsWith);
    }

    public static bool HasTextIntegrityIssues(string responseText)
    {
        var lowered = responseText.ToLowerInvariant();
        if (KnownMergedFragments.Any(lowered.Contains)) return true;
        if (Regex.IsMatch(responseText, @"(^|\n)[\-•\*][A-Za-z]")) return true;
        if (Regex.IsMatch(responseText, @"[a-z][A-Z][a-z]")) return true;
        return false;
    }

    // ── Main validation ───────────────────────────────────────────────────

    /// <summary>Map the WinUI response band to the shared-core <see cref="CoreResponseBand"/>.</summary>
    private static CoreResponseBand ToCoreBand(AdaptiveResponseBand band) => band switch
    {
        AdaptiveResponseBand.Micro => CoreResponseBand.Micro,
        AdaptiveResponseBand.Short => CoreResponseBand.Short,
        AdaptiveResponseBand.Standard => CoreResponseBand.Standard,
        AdaptiveResponseBand.Expanded => CoreResponseBand.Expanded,
        _ => CoreResponseBand.Standard,
    };

    /// <summary>
    /// Derive the response's "detected" dominant-language code for the core's
    /// expected-vs-detected language-mismatch comparison. Windows has no
    /// NLLanguageRecognizer, so this reuses the native Latin-ratio surrogate:
    /// when a non-Latin language is expected and the response is &gt;85% Latin,
    /// report "en" (≠ expected → mismatch); otherwise report the expected code
    /// (match → no penalty). Mirrors how macOS feeds a native-detected code to
    /// the core (e04d11f7), keeping the language pass native.
    /// </summary>
    private static string? DetectDominantLanguageForMismatch(string responseText, string? expectedLanguage)
    {
        if (string.IsNullOrEmpty(expectedLanguage) || expectedLanguage == "en")
            return expectedLanguage;

        bool isNonLatinExpected = expectedLanguage is "bn" or "hi" or "ar" or "zh" or "ja" or "ko" or "ru";
        if (!isNonLatinExpected)
            return expectedLanguage;

        var sample = responseText.Length > 200 ? responseText[..200] : responseText;
        int total = sample.Count(char.IsLetter);
        if (total == 0)
            return expectedLanguage;

        int latin = sample.Count(c => char.IsLetter(c) && c <= '\u024F');
        return (double)latin / total > 0.85 ? "en" : expectedLanguage;
    }

    /// <summary>
    /// Validate a completed AI response and return an adjusted quality score.
    ///
    /// The pure heuristics are delegated to the shared Rust core
    /// (<c>ValidateResponseQuality</c>, byte-exact). Language detection stays
    /// native (Windows Latin-ratio surrogate) and its result is handed to the
    /// core. Mirrors macOS e04d11f7. The native checks are retained as
    /// <see cref="ValidateNative"/> for WinUIParityTests / fallback.
    /// </summary>
    public static ResponseQualityScore Validate(
        string responseText,
        string question,
        AdaptiveResponsePolicy policy,
        string? expectedLanguage = null,
        float baseConfidence = 0.85f)
    {
        var trimmed = responseText.Trim();
        var detectedLanguage = DetectDominantLanguageForMismatch(trimmed, expectedLanguage);

        var score = CoreMethods.ValidateResponseQuality(
            trimmed,
            question,
            policy.MinWords,
            policy.MaxWords,
            ToCoreBand(policy.Band),
            policy.IsBrief,
            AdaptiveResponsePolicy.IsRolePlay(question),
            expectedLanguage,
            detectedLanguage,
            baseConfidence);

        return new ResponseQualityScore
        {
            BaseConfidence          = score.baseConfidence,
            LengthAdherencePenalty  = score.lengthAdherencePenalty,
            FillerPenalty           = score.fillerPenalty,
            PlaceholderPenalty      = score.placeholderPenalty,
            QuestionEchoPenalty     = score.questionEchoPenalty,
            SubstancePenalty        = score.substancePenalty,
            LanguageMismatchPenalty = score.languageMismatchPenalty,
            CoherencePenalty        = score.coherencePenalty,
            TruncationPenalty       = score.truncationPenalty,
        };
    }

    /// <summary>
    /// Native (pre-Rust) validation. Retained for WinUIParityTests comparison and
    /// as a fallback if the core is unavailable.
    /// </summary>
    private static ResponseQualityScore ValidateNative(
        string responseText,
        string question,
        AdaptiveResponsePolicy policy,
        string? expectedLanguage = null,
        float baseConfidence = 0.85f)
    {
        var trimmed = responseText.Trim();
        var words = trimmed.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        int wordCount = words.Length;

        bool isRolePlay = AdaptiveResponsePolicy.IsRolePlay(question);

        float lengthPenalty      = CheckLengthAdherence(wordCount, policy);
        float fillerPenalty      = CheckFillerOpening(trimmed);
        float blocklistPenalty   = CheckVerbatimBlocklist(trimmed);
        float dupSentPenalty     = CheckDuplicateSentences(trimmed);
        float placeholderPenalty = CheckPlaceholders(trimmed);
        float echoPenalty        = CheckQuestionEcho(trimmed, question);
        float substancePenalty   = CheckMinimumSubstance(wordCount, policy.Band, trimmed, isRolePlay);
        float langPenalty        = CheckLanguageMismatch(trimmed, expectedLanguage);
        float truncationPenalty  = CheckTruncationArtifact(trimmed, policy, isRolePlay);

        return new ResponseQualityScore
        {
            BaseConfidence          = baseConfidence,
            LengthAdherencePenalty  = lengthPenalty,
            FillerPenalty           = fillerPenalty + blocklistPenalty + dupSentPenalty,
            PlaceholderPenalty      = placeholderPenalty,
            QuestionEchoPenalty     = echoPenalty,
            SubstancePenalty        = substancePenalty,
            LanguageMismatchPenalty = langPenalty,
            CoherencePenalty        = 0f,
            TruncationPenalty       = truncationPenalty,
        };
    }

    /// <summary>
    /// Attempt to auto-fix common quality issues (filler stripping, placeholder removal).
    /// Returns the cleaned text. Port of autoFix(_:) (macOS).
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
                    text = char.ToUpperInvariant(text[0]) + text[1..];
                break;
            }
        }

        // Strip verbatim blocklist phrases (can be anywhere in body)
        foreach (var verbatim in VerbatimBlocklist)
        {
            text = text.Replace(verbatim, string.Empty, StringComparison.OrdinalIgnoreCase);
            text = text.Replace("  ", " ");
        }

        // Remove placeholder brackets
        text = Regex.Replace(
            text,
            @"\[(?:Company Name|Insert|Your|X|Company|Role|Position|Team|Project|Name|Placeholder).*?\]",
            string.Empty,
            RegexOptions.IgnoreCase).Trim();

        return text;
    }

    // ── Individual checks ─────────────────────────────────────────────────

    private static float CheckLengthAdherence(int wordCount, AdaptiveResponsePolicy policy)
    {
        if (wordCount < policy.MinWords)
        {
            double ratio = (double)wordCount / Math.Max(1, policy.MinWords);
            if (ratio < 0.35) return 0.45f;
            if (ratio < 0.60) return 0.30f;
            return 0.15f;
        }
        if (wordCount > policy.MaxWords)
        {
            double ratio = (double)wordCount / Math.Max(1, policy.MaxWords);
            if (ratio > 1.6) return 0.20f;
            return 0.08f;
        }
        return 0f;
    }

    private static float CheckVerbatimBlocklist(string text)
    {
        foreach (var verbatim in VerbatimBlocklist)
        {
            if (text.Contains(verbatim, StringComparison.OrdinalIgnoreCase))
                return 0.25f; // High enough to trigger RequiresReplacement
        }
        return 0f;
    }

    private static float CheckDuplicateSentences(string text)
    {
        var sentences = text.Split(new[] { '.', '?', '!' }, StringSplitOptions.RemoveEmptyEntries);
        var seen = new HashSet<string>();
        foreach (var raw in sentences)
        {
            string normalized = new string(raw.ToLowerInvariant()
                .Where(char.IsLetterOrDigit).ToArray());
            if (normalized.Length < 25) continue; // ~5 words minimum
            if (!seen.Add(normalized))
                return 0.30f; // Major penalty for duplicated sentence
        }
        return 0f;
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
        const string pattern = @"\[(?:Company|Insert|Your|X|Role|Position|Team|Project|Name|Placeholder|Previous|Specific|mention).*?\]";
        return Regex.IsMatch(text, pattern, RegexOptions.IgnoreCase) ? 0.25f : 0f;
    }

    private static float CheckQuestionEcho(string responseText, string question)
    {
        if (string.IsNullOrEmpty(question)) return 0f;

        int dotIdx = responseText.IndexOf('.');
        int qIdx   = responseText.IndexOf('?');
        int endIdx = dotIdx >= 0 ? dotIdx : qIdx;
        string firstSentence = endIdx >= 0
            ? responseText[..(endIdx + 1)].ToLowerInvariant()
            : responseText[..Math.Min(100, responseText.Length)].ToLowerInvariant();

        var questionWords = question.ToLowerInvariant()
            .Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .ToHashSet(StringComparer.OrdinalIgnoreCase);
        var responseWords = firstSentence
            .Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .ToHashSet(StringComparer.OrdinalIgnoreCase);

        if (questionWords.Count == 0) return 0f;
        double overlap = (double)questionWords.Intersect(responseWords).Count() / questionWords.Count;
        return overlap > 0.70 ? 0.10f : 0f;
    }

    private static float CheckMinimumSubstance(int wordCount, AdaptiveResponseBand band, string text, bool isRolePlay = false)
    {
        var trimmed = text.Trim();
        bool isComplete = trimmed.EndsWith('.') || trimmed.EndsWith('!') || trimmed.EndsWith('?');

        if (isRolePlay && wordCount >= 3 && isComplete)
            return 0f;

        return band switch
        {
            AdaptiveResponseBand.Standard or AdaptiveResponseBand.Expanded =>
                wordCount < 5  ? 0.40f :
                wordCount < 10 && !isComplete ? 0.30f : 0f,
            AdaptiveResponseBand.Short => wordCount < 3 ? 0.20f : 0f,
            _ => 0f // Micro: can be very short
        };
    }

    private static float CheckLanguageMismatch(string responseText, string? expectedLanguage)
    {
        // Windows doesn't have NLLanguageRecognizer.
        // Surrogate: if expected is a non-Latin-script language AND response is >85% Latin → mismatch.
        if (string.IsNullOrEmpty(expectedLanguage) || expectedLanguage == "en")
            return 0f;

        bool isNonLatinExpected = expectedLanguage is "bn" or "hi" or "ar" or "zh" or "ja" or "ko" or "ru";
        if (!isNonLatinExpected) return 0f;

        var sample = responseText.Length > 200 ? responseText[..200] : responseText;
        int total = sample.Count(char.IsLetter);
        if (total == 0) return 0f;

        int latin = sample.Count(c => char.IsLetter(c) && c <= '\u024F');
        return (double)latin / total > 0.85 ? 0.20f : 0f;
    }

    private static float CheckTruncationArtifact(string text, AdaptiveResponsePolicy policy, bool isRolePlay = false)
    {
        int minWordsForSignal = Math.Max(4, Math.Min(24, policy.MinWords / 3));
        return IsLikelyCutOffNative(text, minWordsForSignal, policy, isRolePlay) ? 0.45f : 0f;
    }

    // ── Cut-off detection ─────────────────────────────────────────────────

    /// <summary>
    /// Public helper to reject incomplete outputs. Delegated to the shared Rust
    /// core (<c>QualityIsLikelyCutOff</c>, byte-exact). Mirrors macOS e04d11f7.
    /// The native heuristic is retained as <see cref="IsLikelyCutOffNative"/> for
    /// WinUIParityTests / fallback.
    /// </summary>
    public static bool IsLikelyCutOff(
        string responseText,
        int minimumWordsForSignal = 6,
        AdaptiveResponsePolicy? policy = null,
        bool isRolePlay = false)
    {
        return CoreMethods.QualityIsLikelyCutOff(
            responseText,
            minimumWordsForSignal,
            policy?.IsBrief ?? false,
            isRolePlay,
            policy is not null);
    }

    /// <summary>
    /// Native (pre-Rust) cut-off heuristic. Retained for WinUIParityTests
    /// comparison and as a fallback if the core is unavailable.
    /// </summary>
    private static bool IsLikelyCutOffNative(
        string responseText,
        int minimumWordsForSignal = 6,
        AdaptiveResponsePolicy? policy = null,
        bool isRolePlay = false)
    {
        var trimmed = responseText.Trim();
        if (string.IsNullOrEmpty(trimmed)) return false;
        if (trimmed.StartsWith("ERROR:")) return true;

        var words = trimmed.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (words.Length < minimumWordsForSignal) return false;

        if (HasUnbalancedDelimiters(trimmed)) return true;

        char lastChar = trimmed[^1];
        var hardStop   = new HashSet<char> { '.', '!', '?', ')', ']', '}', '"', '\'' };
        var suspicious = new HashSet<char> { ',', ':', ';', '-', '(', '[', '{', '`', '/', '\\' };

        if (suspicious.Contains(lastChar)) return true;

        // List detection — ≥2 list items → treat as complete
        var lines = trimmed.Split('\n').Select(l => l.Trim()).ToList();
        int listLineCount = lines.Count(l =>
            l.StartsWith("- ") || l.StartsWith("* ") || Regex.IsMatch(l, @"^\d+\.\s"));

        // Trailing connector word check
        string trailingWord = words[^1].ToLowerInvariant().Trim('.', ',', '!', '?', ';', ':');
        if (TrailingConnectorWords.Contains(trailingWord)) return true;

        if (hardStop.Contains(lastChar)) return false;

        bool hasSentenceEnding = trimmed.Contains('.') || trimmed.Contains('!') || trimmed.Contains('?');
        if (listLineCount >= 2) return false;

        // Trailing fragment after last sentence ender
        int lastEnderIdx = trimmed.LastIndexOfAny(new[] { '.', '!', '?' });
        if (lastEnderIdx >= 0)
        {
            var trailing = trimmed[(lastEnderIdx + 1)..].Trim();
            int trailingCount = trailing.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length;
            if (trailingCount >= 2) return true;
        }

        if (!hasSentenceEnding && words.Length >= minimumWordsForSignal + 8)
            return true;

        // Micro/short bands or role-play: allow missing punctuation for ≤12 words
        if (policy is not null && (policy.IsBrief || isRolePlay) && words.Length <= 12)
            return false;

        return char.IsLetter(lastChar) && !hasSentenceEnding;
    }

    private static bool HasUnbalancedDelimiters(string text)
    {
        if (CountOccurrences("**", text) % 2 != 0) return true;
        if (CountOccurrences("`", text) % 2 != 0) return true;
        if (text.Count(c => c == '[') > text.Count(c => c == ']')) return true;
        if (text.Count(c => c == '(') > text.Count(c => c == ')')) return true;
        if (text.Count(c => c == '{') > text.Count(c => c == '}')) return true;
        return false;
    }

    private static int CountOccurrences(string token, string text)
        => string.IsNullOrEmpty(token) ? 0 : text.Split(token).Length - 1;

    // ── Mid-stream health check ───────────────────────────────────────────

    /// <summary>Map the shared-core stream-health enum to the app's <see cref="StreamHealth"/>.</summary>
    private static StreamHealth FromCoreStreamHealth(CoreStreamHealth health) => health switch
    {
        CoreStreamHealth.Healthy => StreamHealth.Healthy,
        CoreStreamHealth.Warning => StreamHealth.Warning,
        CoreStreamHealth.Degenerate => StreamHealth.Degenerate,
        _ => StreamHealth.Healthy,
    };

    /// <summary>
    /// Lightweight checkpoint called during streaming to detect degenerate output
    /// early. Delegated to the shared Rust core (<c>QualityStreamCheckpoint</c>,
    /// byte-exact). The language pass stays native (Latin-ratio surrogate) and its
    /// result is handed to the core. Mirrors macOS e04d11f7. The native heuristic
    /// is retained as <see cref="StreamCheckpointNative"/> for WinUIParityTests /
    /// fallback.
    /// </summary>
    public static StreamHealth StreamCheckpoint(string partialText, string question, string? expectedLanguage = null)
    {
        var sampleForLang = partialText.Length > 300 ? partialText[..300] : partialText;
        var detectedPartialLanguage = DetectDominantLanguageForMismatch(sampleForLang, expectedLanguage);

        return FromCoreStreamHealth(CoreMethods.QualityStreamCheckpoint(
            partialText,
            question,
            expectedLanguage,
            detectedPartialLanguage));
    }

    /// <summary>
    /// Native (pre-Rust) mid-stream health checkpoint. Retained for
    /// WinUIParityTests comparison and as a fallback if the core is unavailable.
    /// </summary>
    private static StreamHealth StreamCheckpointNative(string partialText, string question, string? expectedLanguage = null)
    {
        int length = partialText.Length;
        if (length < 100) return StreamHealth.Healthy;

        // Repetition detection: compare trailing character windows
        const int windowSize = 50;
        if (length >= 100)
        {
            string lastWindow = partialText[^Math.Min(windowSize, length)..];
            string prevWindow = length >= windowSize * 2
                ? partialText[(length - windowSize * 2)..(length - windowSize)]
                : string.Empty;

            if (prevWindow.Length > 0)
            {
                double similarity = JaccardCharSimilarity(prevWindow, lastWindow);
                if (similarity > AppConfig.StreamRepetitionThreshold)
                {
                    if (length >= 150)
                    {
                        string thirdWindow = length >= windowSize * 3
                            ? partialText[(length - windowSize * 3)..(length - windowSize * 2)]
                            : string.Empty;
                        if (thirdWindow.Length > 0 &&
                            JaccardCharSimilarity(thirdWindow, lastWindow) > AppConfig.StreamRepetitionThreshold)
                            return StreamHealth.Degenerate;
                    }
                    return StreamHealth.Warning;
                }
            }
        }

        // Language mismatch detection (after 100+ chars, non-Latin expected languages only)
        if (!string.IsNullOrEmpty(expectedLanguage) && expectedLanguage != "en")
        {
            bool isNonLatinExpected = expectedLanguage is "bn" or "hi" or "ar" or "zh" or "ja" or "ko" or "ru";
            if (isNonLatinExpected)
            {
                var sample = partialText[..Math.Min(300, partialText.Length)];
                int total = sample.Count(char.IsLetter);
                if (total > 0)
                {
                    int latin = sample.Count(c => char.IsLetter(c) && c <= '\u024F');
                    if ((double)latin / total > 0.85)
                        return StreamHealth.Degenerate;
                }
            }
        }

        // Off-topic detection (after 150+ chars)
        if (length >= 150)
        {
            var questionWords = question.ToLowerInvariant()
                .Split(' ', StringSplitOptions.RemoveEmptyEntries)
                .Where(w => w.Length > 3)
                .ToHashSet(StringComparer.OrdinalIgnoreCase);

            if (questionWords.Count >= 3)
            {
                var responseLower = partialText.ToLowerInvariant();
                int matchCount = questionWords.Count(w => responseLower.Contains(w));
                if (matchCount == 0)
                    return StreamHealth.Warning;
            }
        }

        return StreamHealth.Healthy;
    }

    // ── Session coherence ─────────────────────────────────────────────────

    /// <summary>
    /// Check if a new response is too similar to recent previous responses in the
    /// session. Delegated to the shared Rust core (<c>QualityCheckSessionCoherence</c>,
    /// byte-exact). Mirrors macOS e04d11f7. The native heuristic is retained as
    /// <see cref="CheckSessionCoherenceNative"/> for WinUIParityTests / fallback.
    /// </summary>
    public static float CheckSessionCoherence(string newResponse, IReadOnlyList<string> previousResponses)
    {
        return CoreMethods.QualityCheckSessionCoherence(newResponse, previousResponses.ToList());
    }

    /// <summary>
    /// Native (pre-Rust) session-coherence heuristic. Retained for
    /// WinUIParityTests comparison and as a fallback if the core is unavailable.
    /// </summary>
    private static float CheckSessionCoherenceNative(string newResponse, IReadOnlyList<string> previousResponses)
    {
        if (previousResponses.Count == 0) return 0f;

        // Filter stop words — macOS parity
        var stopWords = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for",
            "of", "with", "it", "is", "i", "my", "was", "are", "be", "have",
            "had", "do", "did", "that", "this", "we", "you", "they", "me",
            "he", "she", "from", "by", "as", "not", "so", "if", "can"
        };

        var newWords = newResponse.ToLowerInvariant()
            .Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .Where(w => w.Length >= 4 && !stopWords.Contains(w))
            .ToHashSet(StringComparer.OrdinalIgnoreCase);

        if (newWords.Count < 8) return 0f; // Too short to compare meaningfully

        foreach (var previous in previousResponses)
        {
            var prevWords = previous.ToLowerInvariant()
                .Split(' ', StringSplitOptions.RemoveEmptyEntries)
                .Where(w => w.Length >= 4 && !stopWords.Contains(w))
                .ToHashSet(StringComparer.OrdinalIgnoreCase);

            if (prevWords.Count < 8) continue;

            int intersection = newWords.Intersect(prevWords).Count();
            int union = newWords.Union(prevWords).Count();
            if (union == 0) continue;

            double similarity = (double)intersection / union;
            // Only flag near-identical responses (82%+ overlap) — macOS parity
            if (similarity > 0.82)
                return 0.05f; // Soft signal only — model will naturally diversify
        }
        return 0f;
    }

    // ── Format compliance checks (for test evaluation) ────────────────────

    public static bool CheckBulletPointCompliance(string text, bool shouldUseBullets)
    {
        bool hasBullets = text.Split('\n').Any(line =>
            Regex.IsMatch(line.Trim(), @"^[-•*]\s") ||
            Regex.IsMatch(line.Trim(), @"^\d+\.\s"));
        return shouldUseBullets ? hasBullets : true;
    }

    public static bool CheckMarkdownFormatting(string text)
    {
        bool hasMarkdown = text.Contains("**") || text.Contains('_') || text.Contains('#') ||
                           text.Contains("\n-") || text.Contains("\n*");
        return hasMarkdown || text.Length < 100;
    }

    public static (IReadOnlyList<bool> HasElements, bool AllPresent) CheckResponseSubstance(
        string text, IReadOnlyList<string> expectedElements)
    {
        var results = expectedElements
            .Select(e => text.Contains(e, StringComparison.OrdinalIgnoreCase))
            .ToList();
        return (results, results.All(r => r));
    }

    public static float CheckRoleSpecificKnowledge(string responseText, string role)
    {
        var indicators = new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase)
        {
            ["Software Engineer"]  = ["architecture", "scalability", "performance", "system", "design", "code", "implement", "algorithm"],
            ["Product Manager"]    = ["user", "customer", "roadmap", "metrics", "strategy", "feature", "business", "market"],
            ["Designer"]           = ["user", "experience", "accessibility", "design", "interface", "visual", "usability", "research"],
            ["Data Engineer"]      = ["data", "pipeline", "performance", "scale", "database", "query", "infrastructure", "processing"],
            ["Sales Engineer"]     = ["solution", "client", "value", "roi", "technical", "business", "integration", "benefit"],
            ["Business Analyst"]   = ["process", "requirement", "stakeholder", "analysis", "improvement", "workflow", "alignment", "gap"]
        };

        if (!indicators.TryGetValue(role, out var keywords)) return 0.5f;
        var textLower = responseText.ToLowerInvariant();
        int matchCount = keywords.Count(k => textLower.Contains(k));
        return MathF.Min(1f, (float)matchCount / keywords.Length);
    }

    // ── Helpers ───────────────────────────────────────────────────────────

    /// <summary>Jaccard character n-gram similarity for repetition detection.</summary>
    private static double JaccardCharSimilarity(string a, string b)
    {
        var aChars = new HashSet<char>(a.ToLowerInvariant());
        var bChars = new HashSet<char>(b.ToLowerInvariant());
        if (aChars.Count == 0 && bChars.Count == 0) return 0;
        int intersection = aChars.Intersect(bChars).Count();
        int union = aChars.Union(bChars).Count();
        return union == 0 ? 0 : (double)intersection / union;
    }

    // ── Constants ─────────────────────────────────────────────────────────

    private static readonly string[] VerbatimBlocklist =
    [
        "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details",
    ];

    private static readonly string[] FillerPhrases =
    [
        "Certainly!",
        "Certainly,",
        "Absolutely!",
        "Absolutely,",
        "Sure!",
        "Sure,",
        "Of course!",
        "Of course,",
        "That's an excellent question",
        "What a great question",
        "I'm glad you asked",
        "Thanks for asking",
        "Thank you for asking",
        "Well, that's a really good question",
        "So, great question",
    ];

    private static readonly HashSet<string> TrailingConnectorWords = new(StringComparer.OrdinalIgnoreCase)
    {
        // Articles & conjunctions
        "a", "an", "the", "and", "or", "but", "so", "because", "if", "when", "while",
        // Prepositions
        "with", "for", "from", "to", "of", "in", "on", "at", "by", "into", "onto",
        "about", "through", "using", "via", "as", "that", "which", "who", "where", "than",
        // Auxiliary verbs (cut-off mid-clause)
        "had", "was", "were", "have", "has", "is", "are", "been", "being",
        // Pronouns (cut-off mid-sentence start)
        "i", "we", "my", "our", "they", "their", "its", "he", "she", "it",
        // Adverbs commonly preceding cut content
        "also", "then", "especially", "particularly", "specifically",
        "just", "really", "very", "not", "even", "still", "already",
        // Determiners
        "this", "these", "those", "such", "each", "every", "both",
        "either", "neither", "another", "other"
    };
}
