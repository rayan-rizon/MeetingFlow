using System.Text.RegularExpressions;
using MeetingFlow.WinUI.Models;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Classifies interview questions by type using pattern-matching approach.
/// Maps to macOS QuestionClassifier for cross-platform consistency.
///
/// Categories: Behavioral, Technical, Situational, Competency, RolePlay, SmallTalk,
/// CaseStudy, SystemDesign, CultureFit, Unknown
/// </summary>
public sealed class QuestionClassifier
{
    private static readonly Lazy<QuestionClassifier> _instance =
        new(() => new QuestionClassifier());

    public static QuestionClassifier Shared => _instance.Value;

    // Pattern definitions (compiled once at init to avoid recompiling)
    private static readonly string[] AcknowledgementPatterns =
    [
        @"^(thanks|thank you|sounds good|got it|makes sense|perfect|great|awesome|well done|right|okay|ok|alright|sure|fine)\b",
        @"\b(that works|works for me|understood|noted|all good|looks good)\b",
    ];

    private static readonly string[] CheckInPatterns =
    [
        @"\b(can you hear me|hear me properly|are you there|ok with this|okay with this|does that make sense|are you with me|following so far|is this speed okay|is that okay)\b",
    ];

    private static readonly string[] InstructionPatterns =
    [
        @"^(pause|hold on|wait|take a look|let me know|please share|please send|write down|put that|keep going|continue|stop there|move on)\b",
        @"\b(let me know|please|comment below|in the comments|follow up with)\b",
    ];

    private static readonly string[] SchedulingPatterns =
    [
        @"\b(next week|tomorrow|later today|this afternoon|monday|tuesday|wednesday|thursday|friday|schedule|reschedule|calendar|start from|start next|follow up next|we can start|let's start)\b",
    ];

    private static readonly string[] QuestionLeadPatterns =
    [
        @"^(what|why|how|when|where|who|which)\b",
        @"^(can|could|would|will|do|does|did|are|is|am|have|has|had|should)\b",
    ];

    // Category patterns
    private static readonly (QuestionCategory, string[])[] CategoryPatterns =
    [
        (QuestionCategory.Behavioral, new[]
        {
            @"tell me about a time",
            @"give me an example",
            @"describe a situation",
            @"have you ever",
            @"walk me through a (time|situation|scenario)",
            @"can you share an example",
            @"what did you do when",
            @"how did you handle",
            @"talk about a time",
            @"tell me about your experience with",
        }),
        (QuestionCategory.Technical, new[]
        {
            @"how does .* work",
            @"explain .*(algorithm|pattern|concept|protocol|data structure|difference)",
            @"explain (the )?(difference|how|what|big)",
            @"what is (the difference between|a|an)",
            @"implement",
            @"write (a|an|the) (function|class|method|algorithm)",
            @"what (is|are) .*(complexity|big.?o)",
            @"debug",
            @"optimize",
            @"what (happens|would happen) (when|if)",
            @"time complexity",
            @"(code|coding) (challenge|problem|question)",
            @"(unit|integration) test",
        }),
        (QuestionCategory.SystemDesign, new[]
        {
            @"design a (system|service|api|database|platform|architecture)",
            @"how would you (design|architect|build|scale)",
            @"(system|software|high.?level) design",
            @"(scalab|distribut|microservice|load balanc)",
            @"design (an|a) .*(that handles|for|to support)",
            @"draw (a|the) (architecture|diagram|flow)",
        }),
        (QuestionCategory.Situational, new[]
        {
            @"what would you do if",
            @"how would you handle",
            @"if you (were|had to)",
            @"imagine you",
            @"suppose",
            @"hypothetically",
            @"what would you do in",
            @"how would you approach",
        }),
        (QuestionCategory.CaseStudy, new[]
        {
            @"(case study|business case|scenario analysis)",
            @"let'?s (work|walk) through (a|this) (scenario|problem|case)",
            @"(consider|analyze) (this|the following) (situation|scenario|case)",
            @"(estimate|calculate|figure out) (how many|how much|the number)",
            @"(market sizing|fermi|estimation) (question|problem)",
            @"break down (this|the) problem",
        }),
        (QuestionCategory.Competency, new[]
        {
            @"what (are|is) your (greatest|biggest|main) (strength|weakness|challenge)",
            @"how do you (handle|deal with|manage) (stress|pressure|conflict|failure)",
            @"what motivates you",
            @"where do you see yourself",
            @"why (do you want|are you interested|should we hire)",
            @"what (are|is) your (goal|plan|vision)",
            @"tell me about yourself",
            @"why (this company|us|here|are you leaving)",
            @"(salary|compensation|pay) expectation",
        }),
        (QuestionCategory.CultureFit, new[]
        {
            @"how would your (coworkers|colleagues|team|manager|boss) describe you",
            @"what (kind|type) of (work environment|culture|team) (do you|would you)",
            @"what (are|is) your (work style|leadership style|management style)",
            @"how do you (collaborate|communicate|work with)",
            @"what do you value (most|in a)",
            @"(culture|values|mission) (fit|alignment|matter)",
            @"describe your (ideal|perfect) (workplace|team|role)",
            @"what's important to you in a (job|role|company|workplace)",
        }),
        (QuestionCategory.SmallTalk, new[]
        {
            @"how are you",
            @"nice to meet",
            @"how was your",
            @"good (morning|afternoon|evening)",
            @"thank(s| you)",
            @"any questions for (us|me)",
            @"that('s| is) all",
        }),
        (QuestionCategory.RolePlay, new[]
        {
            @"pretend",
            @"role.?play",
            @"act as",
            @"you are now",
        }),
    ];

    // Pre-compiled regexes to avoid recompilation
    private readonly Dictionary<QuestionCategory, Regex[]> _compiledCategoryPatterns;
    private readonly Regex[] _compiledAcknowledgement;
    private readonly Regex[] _compiledCheckIn;
    private readonly Regex[] _compiledInstruction;
    private readonly Regex[] _compiledScheduling;
    private readonly Regex[] _compiledQuestionLead;

    private QuestionClassifier()
    {
        // Compile category patterns
        _compiledCategoryPatterns = new();
        foreach (var (category, patterns) in CategoryPatterns)
        {
            _compiledCategoryPatterns[category] = patterns
                .Select(p => new Regex(p, RegexOptions.IgnoreCase | RegexOptions.Compiled))
                .ToArray();
        }

        // Compile intent patterns
        _compiledAcknowledgement = AcknowledgementPatterns
            .Select(p => new Regex(p, RegexOptions.IgnoreCase | RegexOptions.Compiled))
            .ToArray();

        _compiledCheckIn = CheckInPatterns
            .Select(p => new Regex(p, RegexOptions.IgnoreCase | RegexOptions.Compiled))
            .ToArray();

        _compiledInstruction = InstructionPatterns
            .Select(p => new Regex(p, RegexOptions.IgnoreCase | RegexOptions.Compiled))
            .ToArray();

        _compiledScheduling = SchedulingPatterns
            .Select(p => new Regex(p, RegexOptions.IgnoreCase | RegexOptions.Compiled))
            .ToArray();

        _compiledQuestionLead = QuestionLeadPatterns
            .Select(p => new Regex(p, RegexOptions.IgnoreCase | RegexOptions.Compiled))
            .ToArray();
    }

    /// <summary>
    /// Classify the given text into a QuestionCategory.
    ///
    /// The deterministic regex pass runs in the shared Rust core (identical
    /// patterns + first-match order). The native keyword fallback stays
    /// platform-side and runs only when the core returns Unknown — behaviour
    /// identical to the all-native path. Mirrors macOS 358fc0fd.
    /// </summary>
    public QuestionCategory Classify(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
            return QuestionCategory.Unknown;

        var coreCategory = CoreMethods.ClassifyQuestion(text).ToAppCategory();
        if (coreCategory != QuestionCategory.Unknown)
            return coreCategory;

        // Core regex pass found nothing — run the native keyword fallback,
        // exactly as the all-native path did after its own regex pass.
        return FallbackClassify(text.ToLowerInvariant());
    }

    /// <summary>
    /// Native (pre-Rust) regex + keyword classification. Retained for
    /// WinUIParityTests comparison and as a fallback if the core is unavailable.
    /// </summary>
    private QuestionCategory ClassifyNative(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
            return QuestionCategory.Unknown;

        string normalized = text.ToLowerInvariant();

        // Try category patterns
        foreach (var (category, regexes) in _compiledCategoryPatterns)
        {
            foreach (var regex in regexes)
            {
                if (regex.IsMatch(normalized))
                    return category;
            }
        }

        // Fallback: basic heuristics
        return FallbackClassify(normalized);
    }

    /// <summary>
    /// Analyze text to produce both category and intent.
    /// </summary>
    public TurnIntentAnalysis Analyze(string text)
    {
        var category = Classify(text);
        var intent = ClassifyIntent(text, category);
        return new TurnIntentAnalysis(category, intent);
    }

    /// <summary>
    /// Classify the intent of a turn (question, statement, acknowledgement, etc.).
    ///
    /// Fully deterministic (regex + punctuation) → delegated to the shared Rust
    /// core. Behaviour is identical to <see cref="ClassifyIntentNative"/>, which
    /// is kept for parity tests / fallback. Mirrors macOS 358fc0fd.
    /// </summary>
    public UtteranceIntent ClassifyIntent(string text, QuestionCategory? category = null)
    {
        return CoreMethods
            .ClassifyIntent(text, (category ?? QuestionCategory.Unknown).ToCoreCategory())
            .ToAppIntent();
    }

    /// <summary>
    /// Native (pre-Rust) intent classification. Retained for WinUIParityTests
    /// comparison and as a fallback if the core is unavailable.
    /// </summary>
    private UtteranceIntent ClassifyIntentNative(string text, QuestionCategory? category = null)
    {
        if (string.IsNullOrWhiteSpace(text))
            return UtteranceIntent.Filler;

        string normalized = Normalize(text);

        // Check specific intents in order of priority
        if (MatchesAnyPattern(_compiledCheckIn, normalized))
            return UtteranceIntent.CheckIn;

        if (MatchesAnyPattern(_compiledScheduling, normalized))
            return UtteranceIntent.Scheduling;

        if (MatchesAnyPattern(_compiledInstruction, normalized))
            return UtteranceIntent.Instruction;

        if (MatchesAnyPattern(_compiledAcknowledgement, normalized) && !LooksLikeFullQuestion(normalized))
            return UtteranceIntent.Acknowledgement;

        if (LooksLikeFullQuestion(normalized))
            return UtteranceIntent.Question;

        if (category == QuestionCategory.SmallTalk)
            return UtteranceIntent.Acknowledgement;

        return UtteranceIntent.Statement;
    }

    /// <summary>
    /// Fallback classification using simple heuristics when pattern matching fails.
    /// </summary>
    private QuestionCategory FallbackClassify(string text)
    {
        // Simple word-based heuristics since .NET doesn't have NLTagger equivalent
        var technicalKeywords = new[]
        {
            "api", "database", "algorithm", "function", "class", "method", "server",
            "network", "system", "code", "data", "performance", "complexity", "memory"
        };

        var designKeywords = new[]
        {
            "architecture", "scalability", "microservice", "infrastructure",
            "throughput", "latency", "distributed", "load"
        };

        var cultureKeywords = new[]
        {
            "culture", "values", "teamwork", "collaboration",
            "environment", "workplace", "coworkers", "colleagues"
        };

        var words = text.Split(new[] { ' ', '\t', '\n', '\r' }, StringSplitOptions.RemoveEmptyEntries);
        var wordSet = new HashSet<string>(words);

        if (technicalKeywords.Any(kw => wordSet.Any(w => w.Contains(kw))))
            return QuestionCategory.Technical;

        if (designKeywords.Any(kw => wordSet.Any(w => w.Contains(kw))))
            return QuestionCategory.SystemDesign;

        if (cultureKeywords.Any(kw => wordSet.Any(w => w.Contains(kw))))
            return QuestionCategory.CultureFit;

        return QuestionCategory.Unknown;
    }

    private bool LooksLikeFullQuestion(string text)
    {
        if (text.Contains("?"))
            return true;

        return MatchesAnyPattern(_compiledQuestionLead, text);
    }

    private bool MatchesAnyPattern(Regex[] regexes, string text)
    {
        return regexes.Any(regex => regex.IsMatch(text));
    }

    private string Normalize(string text)
    {
        if (string.IsNullOrEmpty(text))
            return string.Empty;

        // Lowercase, trim, collapse multiple spaces
        string normalized = text.ToLowerInvariant().Trim();
        normalized = Regex.Replace(normalized, @"\s+", " ");
        return normalized;
    }
}
