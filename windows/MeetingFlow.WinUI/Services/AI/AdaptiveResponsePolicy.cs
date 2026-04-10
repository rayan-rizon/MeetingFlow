using System;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Response length band controlling token budgets and formatting.
/// Port of AdaptiveResponseBand (macOS).
/// </summary>
public enum AdaptiveResponseBand
{
    Micro = 0,
    Short = 1,
    Standard = 2,
    Expanded = 3
}

/// <summary>
/// Dynamically resolves response length, token budgets, and formatting hints
/// based on utterance intent, question category, meeting type, and user preferences.
/// Port of AdaptiveResponsePolicy.swift (macOS).
/// </summary>
public sealed class AdaptiveResponsePolicy
{
    public string UtteranceIntent { get; }
    public AdaptiveResponseBand Band { get; }
    public int MinSentences { get; }
    public int MaxSentences { get; }
    public int MinWords { get; }
    public int MaxWords { get; }
    public int MaxOutputTokens { get; }
    public bool PrefersBullets { get; }
    public bool AllowsMultipleParagraphs { get; }
    public bool ShouldLeadWithDirectAnswer { get; }
    public string SpeakabilityHint { get; }

    public bool IsBrief => Band <= AdaptiveResponseBand.Short;

    /// <summary>Per-band nucleus sampling probability.</summary>
    public double TopP => Band switch
    {
        AdaptiveResponseBand.Micro => 0.85,
        AdaptiveResponseBand.Short => 0.88,
        AdaptiveResponseBand.Standard => 0.90,
        AdaptiveResponseBand.Expanded => 0.92,
        _ => 0.90,
    };

    /// <summary>Per-band top-K sampling.</summary>
    public int TopK => Band switch
    {
        AdaptiveResponseBand.Micro => 20,
        AdaptiveResponseBand.Short => 25,
        AdaptiveResponseBand.Standard => 30,
        AdaptiveResponseBand.Expanded => 35,
        _ => 30,
    };

    public int AlternativeMaxOutputTokens => Math.Min(MaxOutputTokens * 2 + 64, 1536); // macOS parity: 1536

    public string CacheVariantKey => string.Join("|",
        UtteranceIntent,
        Band.ToString(),
        $"s{MinSentences}-{MaxSentences}",
        $"w{MinWords}-{MaxWords}",
        $"t{MaxOutputTokens}",
        PrefersBullets ? "bullets" : "prose",
        AllowsMultipleParagraphs ? "multi-paragraph" : "single-paragraph");

    private AdaptiveResponsePolicy(
        string utteranceIntent,
        AdaptiveResponseBand band,
        int minSentences, int maxSentences,
        int minWords, int maxWords,
        int maxOutputTokens,
        bool prefersBullets,
        bool allowsMultipleParagraphs,
        bool shouldLeadWithDirectAnswer,
        string speakabilityHint)
    {
        UtteranceIntent = utteranceIntent;
        Band = band;
        MinSentences = minSentences;
        MaxSentences = maxSentences;
        MinWords = minWords;
        MaxWords = maxWords;
        MaxOutputTokens = maxOutputTokens;
        PrefersBullets = prefersBullets;
        AllowsMultipleParagraphs = allowsMultipleParagraphs;
        ShouldLeadWithDirectAnswer = shouldLeadWithDirectAnswer;
        SpeakabilityHint = speakabilityHint;
    }

    // ── Public Helpers (macOS parity) ──────────────────────────────────

    public static bool IsRolePlay(string text)
    {
        var lower = text.ToLowerInvariant();
        return lower.Contains("pretend") || lower.Contains("role-play") || lower.Contains("act as");
    }

    public static bool IsReflectiveFollowUp(string text)
    {
        var triggers = new[]
        {
            "elaborate", "tell me more", "differently next time", "describe a situation",
            "give me an example", "what else", "why did you", "how did that",
            "could you explain", "walk me through", "anything else", "share"
        };
        var lower = text.ToLowerInvariant();
        return triggers.Any(lower.Contains);
    }

    /// <summary>
    /// Resolve the adaptive response policy for a given turn and profile.
    /// Port of resolve(for:profile:) (macOS).
    /// </summary>
    public static AdaptiveResponsePolicy Resolve(
        string text,
        string intent,
        string category,
        UserProfileModel profile)
    {
        var trimmed = text.Trim();
        var lower = trimmed.ToLowerInvariant();
        var wordCount = WordCount(trimmed);
        var baselineBand = BaselineBand(profile.ResponseLength);
        var band = baselineBand;

        // Role-play → always micro (macOS parity)
        if (IsRolePlay(trimmed)) band = AdaptiveResponseBand.Micro;

        // Intent-based band selection
        switch (intent.ToLowerInvariant())
        {
            case "acknowledgement":
            case "checkin":
            case "check-in":
            case "instruction":
            case "scheduling":
            case "filler":
                band = AdaptiveResponseBand.Micro;
                break;

            case "statement":
                band = BandForStatement(wordCount, baselineBand, profile.MeetingType);
                break;

            case "question":
            case "unknown":
            default:
                if (IsMicroPrompt(lower, wordCount, category))
                    band = AdaptiveResponseBand.Micro;
                else if (IsShortPrompt(lower, wordCount, category))
                    band = Min(band, AdaptiveResponseBand.Short);

                // Category-based floor/cap
                var cat = category.ToLowerInvariant();
                switch (cat)
                {
                    case "behavioral":
                    case "case study":
                    case "system design":
                        var floor = profile.ResponseLength.StartsWith("Concise", StringComparison.OrdinalIgnoreCase)
                            ? AdaptiveResponseBand.Standard
                            : AdaptiveResponseBand.Expanded;
                        band = Max(band, floor);
                        break;

                    case "technical":
                    case "situational":
                    case "role-play":
                    case "roleplay":
                        var techFloor = profile.ResponseLength.StartsWith("Concise", StringComparison.OrdinalIgnoreCase)
                            ? AdaptiveResponseBand.Short
                            : AdaptiveResponseBand.Standard;
                        band = Max(band, techFloor);
                        break;

                    case "small talk":
                        band = Min(band, AdaptiveResponseBand.Short);
                        break;

                    case "competency":
                    case "culture fit":
                        if (wordCount <= 10)
                            band = Min(band, AdaptiveResponseBand.Short);
                        break;
                }
                break;
        }

        // Meeting-type modifiers
        var meetingType = profile.MeetingType ?? "Interview";
        switch (meetingType)
        {
            case "Business Meeting":
            case "Sales / Client Meeting":
            case "Team Sync / Standup":
            case "1:1 Meeting":
            case "Project Planning":
            case "Customer Support / Success":
                if (band == AdaptiveResponseBand.Expanded &&
                    intent.Equals("question", StringComparison.OrdinalIgnoreCase) &&
                    !category.Equals("System Design", StringComparison.OrdinalIgnoreCase) &&
                    !category.Equals("Case Study", StringComparison.OrdinalIgnoreCase))
                {
                    band = AdaptiveResponseBand.Standard;
                }
                break;

            case "Casual Conversation":
            case "Networking Event":
                if (!intent.Equals("question", StringComparison.OrdinalIgnoreCase) ||
                    (!category.Equals("Behavioral", StringComparison.OrdinalIgnoreCase) &&
                     !category.Equals("Case Study", StringComparison.OrdinalIgnoreCase)))
                {
                    band = Min(band, AdaptiveResponseBand.Short);
                }
                break;

            case "Presentation/Speech":
            case "Training / Workshop":
                if (!intent.Equals("question", StringComparison.OrdinalIgnoreCase) ||
                    IsShortPrompt(lower, wordCount, category))
                {
                    band = AdaptiveResponseBand.Short;
                }
                break;

            case "Brainstorming / Ideation":
                if (band == AdaptiveResponseBand.Micro)
                    band = AdaptiveResponseBand.Short;
                break;
        }

        // Experience-level band adjustment (macOS parity)
        band = AdjustedBandForExperienceLevel(band, profile, category, intent, lower);

        var budgets = SentenceAndWordBudget(band, profile);
        var prefersBullets = profile.UseBulletPoints && ShouldUseBullets(lower, band, category);

        return new AdaptiveResponsePolicy(
            utteranceIntent: intent,
            band: band,
            minSentences: budgets.MinSentences,
            maxSentences: budgets.MaxSentences,
            minWords: budgets.MinWords,
            maxWords: budgets.MaxWords,
            maxOutputTokens: TokenBudget(band, profile),
            prefersBullets: prefersBullets,
            allowsMultipleParagraphs: band == AdaptiveResponseBand.Expanded,
            shouldLeadWithDirectAnswer: ShouldLeadDirectly(intent, category),
            speakabilityHint: GetSpeakabilityHint(band, category, intent));
    }

    // ── Private Helpers ─────────────────────────────────────

    private static AdaptiveResponseBand BandForStatement(
        int wordCount, AdaptiveResponseBand baselineBand, string? meetingType)
    {
        var allowsExpanded = meetingType switch
        {
            "Business Meeting" or "Team Sync / Standup" or "1:1 Meeting" or
            "Project Planning" or "Brainstorming / Ideation" or "Sales / Client Meeting" => true,
            _ => false
        };

        if (allowsExpanded && wordCount > 18)
            return Min(Max(baselineBand, AdaptiveResponseBand.Short), AdaptiveResponseBand.Standard);

        return Min(Max(baselineBand, AdaptiveResponseBand.Micro), AdaptiveResponseBand.Short);
    }

    private static AdaptiveResponseBand BaselineBand(string? responseLength)
    {
        if (string.IsNullOrEmpty(responseLength))
            return AdaptiveResponseBand.Standard;

        if (responseLength.StartsWith("Concise", StringComparison.OrdinalIgnoreCase))
            return AdaptiveResponseBand.Short;
        if (responseLength.StartsWith("Comprehensive", StringComparison.OrdinalIgnoreCase))
            return AdaptiveResponseBand.Expanded;

        return AdaptiveResponseBand.Standard; // Detailed
    }

    /// <summary>Profile-aware sentence and word budgets. Port of sentenceAndWordBudget(for:profile:) (macOS).</summary>
    private static (int MinSentences, int MaxSentences, int MinWords, int MaxWords) SentenceAndWordBudget(
        AdaptiveResponseBand band, UserProfileModel profile)
    {
        var length = profile.ResponseLength ?? "Detailed";
        return band switch
        {
            AdaptiveResponseBand.Micro => (1, 2, 4, 24),
            AdaptiveResponseBand.Short => length switch
            {
                var l when l.StartsWith("Concise", StringComparison.OrdinalIgnoreCase)       => (1, 3, 12, 48),
                var l when l.StartsWith("Comprehensive", StringComparison.OrdinalIgnoreCase) => (1, 4, 30, 64),
                _ => (1, 3, 18, 56) // Detailed
            },
            AdaptiveResponseBand.Standard => length switch
            {
                var l when l.StartsWith("Concise", StringComparison.OrdinalIgnoreCase)       => (1, 4, 40, 95),
                var l when l.StartsWith("Comprehensive", StringComparison.OrdinalIgnoreCase) => (2, 6, 80, 155),
                _ => (1, 5, 50, 115) // Detailed
            },
            AdaptiveResponseBand.Expanded => length switch
            {
                var l when l.StartsWith("Concise", StringComparison.OrdinalIgnoreCase)       => (3, 6, 60, 160),
                var l when l.StartsWith("Comprehensive", StringComparison.OrdinalIgnoreCase) => (6, 10, 300, 520),
                _ => (4, 8, 140, 280) // Detailed
            },
            _ => (1, 5, 50, 115)
        };
    }

    /// <summary>Adjust band based on user experience level (macOS parity).</summary>
    private static AdaptiveResponseBand AdjustedBandForExperienceLevel(
        AdaptiveResponseBand band, UserProfileModel profile, string category, string intent, string questionLower)
    {
        if (intent.ToLowerInvariant() != "question") return band;
        if (IsRolePlay(questionLower)) return band;

        var level = profile.ExperienceLevel.ToLowerInvariant();
        var depthCategories = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "behavioral", "technical", "situational", "competency", "case study", "system design"
        };
        bool isReflective = depthCategories.Contains(category) || IsReflectiveFollowUp(questionLower);

        if (level.Contains("senior") || level.Contains("lead") || level.Contains("principal")
            || level.Contains("staff") || level.Contains("director"))
        {
            return (profile.ResponseLength ?? "").StartsWith("Concise", StringComparison.OrdinalIgnoreCase)
                ? Max(band, AdaptiveResponseBand.Standard)
                : Max(band, AdaptiveResponseBand.Expanded);
        }

        if (level.Contains("junior") || level.Contains("entry") || level.Contains("associate"))
            return Min(band, AdaptiveResponseBand.Standard);

        // Mid-level: enforce standard floor for reflective topics
        return isReflective ? Max(band, AdaptiveResponseBand.Standard) : band;
    }

    private static int TokenBudget(AdaptiveResponseBand band, UserProfileModel profile)
    {
        var isNonEnglish = !string.Equals(profile.InterviewLanguage, "en", StringComparison.OrdinalIgnoreCase);
        var multiplier = isNonEnglish ? 2 : 1;

        var lengthKey = BaselineBand(profile.ResponseLength);

        var baseBudget = (lengthKey, band) switch
        {
            (AdaptiveResponseBand.Short, AdaptiveResponseBand.Micro) => 48,      // concise
            (AdaptiveResponseBand.Short, AdaptiveResponseBand.Short) => 96,
            (AdaptiveResponseBand.Short, AdaptiveResponseBand.Standard) => 160,
            (AdaptiveResponseBand.Short, AdaptiveResponseBand.Expanded) => 224,
            (AdaptiveResponseBand.Standard, AdaptiveResponseBand.Micro) => 56,    // detailed
            (AdaptiveResponseBand.Standard, AdaptiveResponseBand.Short) => 128,
            (AdaptiveResponseBand.Standard, AdaptiveResponseBand.Standard) => 240,
            (AdaptiveResponseBand.Standard, AdaptiveResponseBand.Expanded) => 400,
            (AdaptiveResponseBand.Expanded, AdaptiveResponseBand.Micro) => 64,    // comprehensive
            (AdaptiveResponseBand.Expanded, AdaptiveResponseBand.Short) => 144,
            (AdaptiveResponseBand.Expanded, AdaptiveResponseBand.Standard) => 320,
            (AdaptiveResponseBand.Expanded, AdaptiveResponseBand.Expanded) => 640,
            _ => 240
        };

        var maxForLength = lengthKey switch
        {
            AdaptiveResponseBand.Short => isNonEnglish ? 512 : 256,         // concise
            AdaptiveResponseBand.Standard => isNonEnglish ? 1024 : 512,     // detailed
            AdaptiveResponseBand.Expanded => isNonEnglish ? 2048 : 1024,    // comprehensive
            _ => isNonEnglish ? 1024 : 512
        };

        return Math.Min(baseBudget * multiplier, maxForLength);
    }

    private static bool ShouldLeadDirectly(string intent, string category)
    {
        var i = intent.ToLowerInvariant();
        if (i is "question" or "checkin" or "check-in" or "instruction" or "scheduling")
            return true;

        // acknowledgement + statement: lead directly unless behavioral/case-study (macOS parity)
        var cat = category.ToLowerInvariant();
        return cat is not "behavioral" and not "case study";
    }

    private static string GetSpeakabilityHint(AdaptiveResponseBand band, string category, string intent)
    {
        switch (intent.ToLowerInvariant())
        {
            case "acknowledgement":
                return "A brief natural acknowledgement is enough.";
            case "checkin":
            case "check-in":
                return "Reply with a quick confirmation, correction, or tiny clarification.";
            case "instruction":
                return "Confirm or respond to the instruction briefly without turning it into a full answer.";
            case "scheduling":
                return "Keep it practical: confirm timing, availability, or the next step in a short line.";
            case "statement":
                return "Respond to the point they made with a short, relevant conversational reply.";
            case "filler":
                return "Keep it extremely short and grounded in the moment.";
        }

        var cat = category.ToLowerInvariant();
        return band switch
        {
            AdaptiveResponseBand.Micro =>
                "Say it in one breath and stop once the answer lands.",
            AdaptiveResponseBand.Short =>
                "Keep it natural and easy to say aloud without sounding clipped.",
            AdaptiveResponseBand.Standard when cat is "technical" or "system design" =>
                "Be clear and grounded, but keep the explanation tight enough to deliver smoothly in a live conversation.",
            AdaptiveResponseBand.Standard =>
                "Give the answer, one supporting detail, and move on before it turns into a monologue.",
            AdaptiveResponseBand.Expanded =>
                "Develop the answer fully, but keep each sentence purposeful and easy to speak in a meeting setting.",
            _ =>
                "Give the answer, one supporting detail, and move on before it turns into a monologue."
        };
    }

    private static bool IsMicroPrompt(string text, int wordCount, string category)
    {
        if (category.Equals("Small Talk", StringComparison.OrdinalIgnoreCase) && wordCount <= 8)
            return true;

        if (wordCount <= 4)
            return true;

        string[] phrases =
        [
            "can you hear me", "hear me properly", "are you there",
            "hello", "hi", "hey",
            "good morning", "good afternoon", "good evening",
            "thank you", "thanks",
            "tea or coffee", "grab a tea", "grab a coffee"
        ];

        return phrases.Any(p => text.Contains(p, StringComparison.Ordinal));
    }

    private static bool IsShortPrompt(string text, int wordCount, string category)
    {
        if (category.Equals("Small Talk", StringComparison.OrdinalIgnoreCase))
            return true;

        if (wordCount <= 10)
            return true;

        string[] phrases =
        [
            "what are you doing right now",
            "how are you", "what's up",
            "tell me about yourself", "walk me through",
            "why this role", "why this company"
        ];

        if (phrases.Any(p => text.Contains(p, StringComparison.Ordinal)))
            return true;

        return text.StartsWith("what ", StringComparison.Ordinal) && wordCount <= 14;
    }

    private static bool ShouldUseBullets(string text, AdaptiveResponseBand band, string category)
    {
        if (band < AdaptiveResponseBand.Standard)
            return false;

        var cat = category.ToLowerInvariant();
        if (cat is "system design" or "case study")
            return true;

        string[] signals = ["top", "list", "steps", "ways", "reasons", "approach", "framework", "plan"];
        return signals.Any(s => text.Contains(s, StringComparison.Ordinal));
    }

    private static int WordCount(string text) =>
        text.Split((char[])[' ', '\t', '\n', '\r'], StringSplitOptions.RemoveEmptyEntries).Length;

    private static AdaptiveResponseBand Min(AdaptiveResponseBand a, AdaptiveResponseBand b) =>
        a < b ? a : b;

    private static AdaptiveResponseBand Max(AdaptiveResponseBand a, AdaptiveResponseBand b) =>
        a > b ? a : b;
}
