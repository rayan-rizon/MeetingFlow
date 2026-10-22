import Foundation
import NaturalLanguage
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — deterministic classify + intent
#endif

public struct TurnIntentAnalysis: Sendable, Hashable {
    public let category: QuestionCategory
    public let intent: UtteranceIntent

    public init(category: QuestionCategory, intent: UtteranceIntent) {
        self.category = category
        self.intent = intent
    }
}

// MARK: - QuestionClassifier

/// Classifies interview questions by type using a pattern-matching approach
/// augmented by NaturalLanguage framework for linguistic analysis.
public final class QuestionClassifier: Sendable {

    private static let acknowledgementPatterns: [String] = [
        #"^(thanks|thank you|sounds good|got it|makes sense|perfect|great|awesome|well done|right|okay|ok|alright|sure|fine)\b"#,
        #"\b(that works|works for me|understood|noted|all good|looks good)\b"#,
    ]

    private static let checkInPatterns: [String] = [
        #"\b(can you hear me|hear me properly|are you there|ok with this|okay with this|does that make sense|are you with me|following so far|is this speed okay|is that okay)\b"#,
    ]

    private static let instructionPatterns: [String] = [
        #"^(pause|hold on|wait|take a look|let me know|please share|please send|write down|put that|keep going|continue|stop there|move on)\b"#,
        #"\b(let me know|please|comment below|in the comments|follow up with)\b"#,
    ]

    private static let schedulingPatterns: [String] = [
        #"\b(next week|tomorrow|later today|this afternoon|monday|tuesday|wednesday|thursday|friday|schedule|reschedule|calendar|start from|start next|follow up next|we can start|let's start)\b"#,
    ]

    private static let questionLeadPatterns: [String] = [
        #"^(what|why|how|when|where|who|which)\b"#,
        #"^(can|could|would|will|do|does|did|are|is|am|have|has|had|should)\b"#,
        #"^(please\s+)?(explain|describe|define|compare|summarize|outline|list|name|tell me|walk me through|give me)\b"#,
    ]

    // MARK: - Pattern Definitions

    private static let patterns: [(category: QuestionCategory, patterns: [String])] = [
        (.behavioral, [
            #"tell me about a time"#,
            #"give me an example"#,
            #"describe a situation"#,
            #"have you ever"#,
            #"walk me through a (time|situation|scenario)"#,
            #"can you share an example"#,
            #"what did you do when"#,
            #"how did you handle"#,
            #"talk about a time"#,
            #"tell me about your experience with"#,
        ]),
        (.technical, [
            #"how does .* work"#,
            #"explain .*(algorithm|pattern|concept|protocol|data structure|difference)"#,
            #"explain (the )?(difference|how|what|big)"#,
            #"what is (the difference between|a|an)"#,
            #"implement"#,
            #"write (a|an|the) (function|class|method|algorithm)"#,
            #"what (is|are) .*(complexity|big.?o)"#,
            #"debug"#,
            #"optimize"#,
            #"what (happens|would happen) (when|if)"#,
            #"time complexity"#,
            #"(code|coding) (challenge|problem|question)"#,
            #"(unit|integration) test"#,
        ]),
        // P2: System Design — separated from technical for targeted prompting
        (.systemDesign, [
            #"design a (system|service|api|database|platform|architecture)"#,
            #"how would you (design|architect|build|scale)"#,
            #"(system|software|high.?level) design"#,
            #"(scalab|distribut|microservice|load balanc)"#,
            #"design (an|a) .*(that handles|for|to support)"#,
            #"draw (a|the) (architecture|diagram|flow)"#,
        ]),
        (.situational, [
            #"what would you do if"#,
            #"how would you handle"#,
            #"if you (were|had to)"#,
            #"imagine you"#,
            #"suppose"#,
            #"hypothetically"#,
            #"what would you do in"#,
            #"how would you approach"#,
        ]),
        // P2: Case Study — real-world problem-solving scenarios
        (.caseStudy, [
            #"(case study|business case|scenario analysis)"#,
            #"let'?s (work|walk) through (a|this) (scenario|problem|case)"#,
            #"(consider|analyze) (this|the following) (situation|scenario|case)"#,
            #"(estimate|calculate|figure out) (how many|how much|the number)"#,
            #"(market sizing|fermi|estimation) (question|problem)"#,
            #"break down (this|the) problem"#,
        ]),
        (.competency, [
            #"what (are|is) your (greatest|biggest|main) (strength|weakness|challenge)"#,
            #"how do you (handle|deal with|manage) (stress|pressure|conflict|failure)"#,
            #"what motivates you"#,
            #"where do you see yourself"#,
            #"why (do you want|are you interested|should we hire)"#,
            #"what (are|is) your (goal|plan|vision)"#,
            #"tell me about yourself"#,
            #"why (this company|us|here|are you leaving)"#,
            #"(salary|compensation|pay) expectation"#,
        ]),
        // P2: Culture Fit — team dynamics, values, work style
        (.cultureFit, [
            #"how would your (coworkers|colleagues|team|manager|boss) describe you"#,
            #"what (kind|type) of (work environment|culture|team) (do you|would you)"#,
            #"what (are|is) your (work style|leadership style|management style)"#,
            #"how do you (collaborate|communicate|work with)"#,
            #"what do you value (most|in a)"#,
            #"(culture|values|mission) (fit|alignment|matter)"#,
            #"describe your (ideal|perfect) (workplace|team|role)"#,
            #"what's important to you in a (job|role|company|workplace)"#,
        ]),
        (.smallTalk, [
            #"how are you"#,
            #"nice to meet"#,
            #"how was your"#,
            #"good (morning|afternoon|evening)"#,
            #"thank(s| you)"#,
            #"any questions for (us|me)"#,
            #"that('s| is) all"#,
        ]),
        (.roleplay, [
            #"pretend"#,
            #"role.?play"#,
            #"act as"#,
            #"you are now"#,
        ]),
    ]

    private let compiledPatterns: [(category: QuestionCategory, regex: [NSRegularExpression])]

    // Pre-compiled intent patterns (avoid recompiling on every classifyIntent call)
    private let compiledAcknowledgement: [NSRegularExpression]
    private let compiledCheckIn: [NSRegularExpression]
    private let compiledInstruction: [NSRegularExpression]
    private let compiledScheduling: [NSRegularExpression]
    private let compiledQuestionLead: [NSRegularExpression]

    // MARK: - Singleton (avoid recompiling 40+ regex on every call)

    public static let shared = QuestionClassifier()

    // MARK: - Init

    public init() {
        compiledPatterns = Self.patterns.map { entry in
            let regexes = entry.patterns.compactMap { pattern in
                try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            }
            return (entry.category, regexes)
        }

        // Pre-compile intent patterns once at init
        func compile(_ patterns: [String]) -> [NSRegularExpression] {
            patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
        }
        compiledAcknowledgement = compile(Self.acknowledgementPatterns)
        compiledCheckIn = compile(Self.checkInPatterns)
        compiledInstruction = compile(Self.instructionPatterns)
        compiledScheduling = compile(Self.schedulingPatterns)
        compiledQuestionLead = compile(Self.questionLeadPatterns)
    }

    // MARK: - Classification

    /// Classify the given text into a `QuestionCategory`.
    /// Uses regex matching first, with NaturalLanguage as a tiebreaker.
    ///
    /// The deterministic regex pass runs in the shared Rust core (identical
    /// patterns + order). The NaturalLanguage (NLTagger) fallback stays native —
    /// it is Apple-platform ML with no faithful Rust equivalent — and runs only
    /// when the regex pass returns `.unknown`, exactly as before.
    public func classify(_ text: String) -> QuestionCategory {
        #if canImport(MeetingFlowCore)
        let rustCategory = MeetingFlowCore.classifyQuestion(text: text).toSwift()
        if rustCategory != .unknown {
            return rustCategory
        }
        return fallbackClassify(text.lowercased())
        #else
        let normalized = text.lowercased()
        let range = NSRange(normalized.startIndex..., in: normalized)

        for (category, regexes) in compiledPatterns {
            for regex in regexes {
                if regex.firstMatch(in: normalized, range: range) != nil {
                    return category
                }
            }
        }

        // NaturalLanguage fallback: look for dominating term types
        return fallbackClassify(normalized)
        #endif
    }

    public func analyze(_ text: String) -> TurnIntentAnalysis {
        let normalized = normalize(text)
        let category = classify(text)
        let intent = classifyIntent(normalized, category: category)
        return TurnIntentAnalysis(category: category, intent: intent)
    }

    /// Classify the conversational intent of a turn.
    ///
    /// Fully deterministic (regex + punctuation) → delegated to the shared Rust
    /// core. Behaviour is identical to the native implementation kept under
    /// `#else` for non-binding builds.
    public func classifyIntent(_ text: String, category: QuestionCategory? = nil) -> UtteranceIntent {
        #if canImport(MeetingFlowCore)
        let normalized = normalize(text)
        let rustIntent = MeetingFlowCore.classifyIntent(
            text: text,
            category: (category ?? .unknown).toRust()
        ).toSwift()
        // Keep the native seam defensive while a checked-in binary binding may
        // lag one source revision. Answer-seeking requests such as
        // "Please explain …" must never enter the instruction micro-reply path.
        if rustIntent == .instruction, looksLikeFullQuestion(normalized) {
            return .question
        }
        return rustIntent
        #else
        let normalized = normalize(text)

        if normalized.isEmpty {
            return .filler
        }

        if matchesAnyCompiled(compiledCheckIn, in: normalized) {
            return .checkIn
        }

        if matchesAnyCompiled(compiledScheduling, in: normalized) {
            return .scheduling
        }

        if matchesAnyCompiled(compiledInstruction, in: normalized),
           !looksLikeFullQuestion(normalized) {
            return .instruction
        }

        if matchesAnyCompiled(compiledAcknowledgement, in: normalized), !looksLikeFullQuestion(normalized) {
            return .acknowledgement
        }

        if looksLikeFullQuestion(normalized) {
            return .question
        }

        if category == .smallTalk {
            return .acknowledgement
        }

        return .statement
        #endif
    }

    // MARK: - Fallback

    private func fallbackClassify(_ text: String) -> QuestionCategory {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text

        var verbs: [String] = []
        var nouns: [String] = []

        tagger.enumerateTags(in: text.startIndex..<text.endIndex,
                             unit: .word,
                             scheme: .lexicalClass,
                             options: [.omitWhitespace]) { tag, range in
            guard let tag else { return true }
            let word = String(text[range]).lowercased()
            switch tag {
            case .verb:  verbs.append(word)
            case .noun:  nouns.append(word)
            default: break
            }
            return true
        }

        // Technical signals
        let technicalNouns = Set(["api", "database", "algorithm", "function", "class",
                                   "method", "server", "network", "system", "code",
                                   "data", "performance", "complexity", "memory"])
        if nouns.contains(where: { technicalNouns.contains($0) }) {
            return .technical
        }

        // P2: System design signals
        let designNouns = Set(["architecture", "scalability", "microservice", "infrastructure",
                                "throughput", "latency", "distributed", "load"])
        if nouns.contains(where: { designNouns.contains($0) }) {
            return .systemDesign
        }

        // P2: Culture fit signals
        let cultureNouns = Set(["culture", "values", "teamwork", "collaboration",
                                 "environment", "workplace", "coworkers", "colleagues"])
        if nouns.contains(where: { cultureNouns.contains($0) }) {
            return .cultureFit
        }

        return .unknown
    }

    private func looksLikeFullQuestion(_ text: String) -> Bool {
        // Full-width "？" (Chinese, Japanese) and Arabic "؟" too: with only "?",
        // "你能谈谈一个让你感到自豪的项目吗？" was routed as a statement whenever the
        // cloud router timed out, and the question got no answer.
        if text.contains(where: { "?？؟".contains($0) }) {
            return true
        }

        return matchesAnyCompiled(compiledQuestionLead, in: text)
    }

    private func matchesAnyCompiled(_ regexes: [NSRegularExpression], in text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return regexes.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    private func normalize(_ text: String) -> String {
        text
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }
}
