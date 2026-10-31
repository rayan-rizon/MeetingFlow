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
        if (Regex.IsMatch(responseText, @"\b(my|the|our|your|their|and|of)[A-Z][a-z]")) return true;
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

    /// <summary>Detect every supported language, including switches between Latin scripts.</summary>
    private static string? DetectDominantLanguageForMismatch(string responseText, string? expectedLanguage)
    {
        if (string.IsNullOrEmpty(expectedLanguage) || expectedLanguage == "auto") return null;
        return SpokenText.DetectLanguage(responseText, expectedLanguage);
    }

    /// <summary>
    /// Validate a completed AI response and return an adjusted quality score.
    ///
    /// The pure heuristics are delegated to the shared Rust core
    /// (<c>ValidateResponseQuality</c>, byte-exact). Language detection stays
    /// shared offline detection and its result is handed to the
    /// core. Mirrors macOS e04d11f7.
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


    // ── Cut-off detection ─────────────────────────────────────────────────

    /// <summary>
    /// Public helper to reject incomplete outputs. Delegated to the shared Rust
    /// core (<c>QualityIsLikelyCutOff</c>, byte-exact). Mirrors macOS e04d11f7.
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
    /// byte-exact). The language pass uses the shared detector and its
    /// result is handed to the core. Mirrors macOS e04d11f7.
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

    // ── Session coherence ─────────────────────────────────────────────────

    /// <summary>
    /// Check if a new response is too similar to recent previous responses in the
    /// session. Delegated to the shared Rust core (<c>QualityCheckSessionCoherence</c>,
    /// byte-exact). Mirrors macOS e04d11f7.
    /// </summary>
    public static float CheckSessionCoherence(string newResponse, IReadOnlyList<string> previousResponses)
    {
        return CoreMethods.QualityCheckSessionCoherence(newResponse, previousResponses.ToList());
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

}
