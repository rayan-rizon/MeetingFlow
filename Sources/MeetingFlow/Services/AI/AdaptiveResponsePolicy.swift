import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — canonical policy resolution
#endif

public enum AdaptiveResponseBand: Int, Sendable, Hashable, Comparable {
    case micro
    case short
    case standard
    case expanded

    public static func < (lhs: AdaptiveResponseBand, rhs: AdaptiveResponseBand) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var displayName: String {
        switch self {
        case .micro: return "Micro reply"
        case .short: return "Short reply"
        case .standard: return "Standard reply"
        case .expanded: return "Expanded reply"
        }
    }
}

public struct AdaptiveResponsePolicy: Sendable, Hashable {
    public let utteranceIntent: UtteranceIntent
    public let band: AdaptiveResponseBand
    public let minSentences: Int
    public let maxSentences: Int
    public let minWords: Int
    public let maxWords: Int
    public let maxOutputTokens: Int
    public let prefersBullets: Bool
    public let allowsMultipleParagraphs: Bool
    public let shouldLeadWithDirectAnswer: Bool
    public let speakabilityHint: String

    public var isBrief: Bool {
        band <= .short
    }

    /// Per-band nucleus sampling probability. Tighter for micro/short, broader for expanded.
    public var topP: Double {
        switch band {
        case .micro:    return 0.85
        case .short:    return 0.88
        case .standard: return 0.90
        case .expanded: return 0.92
        }
    }

    /// Per-band top-K sampling. Fewer candidates for fast micro replies, more for complex answers.
    public var topK: Int {
        switch band {
        case .micro:    return 20
        case .short:    return 25
        case .standard: return 30
        case .expanded: return 35
        }
    }

    public var alternativeMaxOutputTokens: Int {
        min(maxOutputTokens * 2 + 64, 1536)
    }

    public var cacheVariantKey: String {
        [
            utteranceIntent.rawValue,
            band.displayName,
            "s\(minSentences)-\(maxSentences)",
            "w\(minWords)-\(maxWords)",
            "t\(maxOutputTokens)",
            prefersBullets ? "bullets" : "prose",
            allowsMultipleParagraphs ? "multi-paragraph" : "single-paragraph"
        ].joined(separator: "|")
    }

    #if canImport(MeetingFlowCore)

    // The band/budget/hint decision tree lives in the shared Rust core
    // (adaptive_response_policy.rs); this branch only converts types. The
    // struct's derived properties (topP, cacheVariantKey, …) match the
    // core's derivations by construction.

    public static func resolve(for turn: ConversationTurn, profile: UserProfile) -> AdaptiveResponsePolicy {
        let core = MeetingFlowCore.resolveAdaptivePolicy(
            turn: turn.toRust(),
            profile: profile.toRust(),
            speechLanguageCode: WhisperModelResolver.currentLanguageCode()
        )
        return AdaptiveResponsePolicy(
            utteranceIntent: core.utteranceIntent.toSwift(),
            band: core.band.toAdaptiveBand(),
            minSentences: Int(core.minSentences),
            maxSentences: Int(core.maxSentences),
            minWords: Int(core.minWords),
            maxWords: Int(core.maxWords),
            maxOutputTokens: Int(core.maxOutputTokens),
            prefersBullets: core.prefersBullets,
            allowsMultipleParagraphs: core.allowsMultipleParagraphs,
            shouldLeadWithDirectAnswer: core.shouldLeadWithDirectAnswer,
            speakabilityHint: core.speakabilityHint
        )
    }

    public static func isRolePlay(_ text: String) -> Bool {
        MeetingFlowCore.isRolePlay(text: text)
    }

    public static func isReflectiveFollowUp(_ text: String) -> Bool {
        MeetingFlowCore.isReflectiveFollowUp(text: text)
    }

    #else

    public static func resolve(for turn: ConversationTurn, profile: UserProfile) -> AdaptiveResponsePolicy {
        let context = AdaptiveResponsePolicyContext(turn: turn, profile: profile)
        let band = resolvedBand(for: context)
        let budgets = sentenceAndWordBudget(for: band, profile: profile)
        let prefersBullets = profile.useBulletPoints &&
            shouldUseBullets(for: context.lowercasedText, band: band, category: turn.questionCategory)

        return AdaptiveResponsePolicy(
            utteranceIntent: turn.utteranceIntent,
            band: band,
            minSentences: budgets.minSentences,
            maxSentences: budgets.maxSentences,
            minWords: budgets.minWords,
            maxWords: budgets.maxWords,
            maxOutputTokens: tokenBudget(for: band, profile: profile),
            prefersBullets: prefersBullets,
            allowsMultipleParagraphs: band == .expanded,
            shouldLeadWithDirectAnswer: shouldLeadDirectly(intent: turn.utteranceIntent, category: turn.questionCategory),
            speakabilityHint: (turn.utteranceIntent == .question || turn.utteranceIntent == .unknown) && unknownSelfBand(context) != nil
                ? "This asks for a fact about you. State only what your profile or your own earlier words in this conversation give; any other part is a «your …» cue, never an invented fact."
                : speakabilityHint(for: band, category: turn.questionCategory, intent: turn.utteranceIntent)
        )
    }

    private static func resolvedBand(for context: AdaptiveResponsePolicyContext) -> AdaptiveResponseBand {
        if context.profile.meetingType == .interview || context.profile.meetingType == .unknown {
            // A fact about the user is not a substantive answer: padding it to the
            // style's depth is how a missing fact becomes an invented one.
            if context.intent == .question || context.intent == .unknown,
               let selfBand = unknownSelfBand(context) {
                return selfBand
            }
            switch context.intent {
            case .acknowledgement, .checkIn, .scheduling, .filler: return .micro
            case .instruction where !isSubstantiveInstruction(context.category): return .micro
            case .statement: return .short
            case .question, .unknown, .instruction:
                return context.profile.length == .comprehensive ? .expanded : .standard
            }
        }
        let intentBand = bandAfterIntent(for: context)
        let meetingBand = bandAfterMeetingType(intentBand, context: context)
        return adjustedBandForExperienceLevel(meetingBand, context: context)
    }

    private static func bandAfterIntent(for context: AdaptiveResponsePolicyContext) -> AdaptiveResponseBand {
        if isRolePlay(context.trimmedText) {
            return .micro
        }

        switch context.intent {
        case .acknowledgement, .checkIn, .scheduling, .filler:
            return .micro
        case .instruction where isSubstantiveInstruction(context.category):
            return max(bandForQuestion(context.baselineBand, context: context), .standard)
        case .instruction:
            return .micro
        case .statement:
            return bandForStatement(
                wordCount: context.wordCount,
                baselineBand: context.baselineBand,
                meetingType: context.profile.meetingType
            )
        case .question, .unknown:
            return bandForQuestion(context.baselineBand, context: context)
        }
    }

    private static func bandForQuestion(
        _ baselineBand: AdaptiveResponseBand,
        context: AdaptiveResponsePolicyContext
    ) -> AdaptiveResponseBand {
        let promptBand = bandAfterPromptLength(baselineBand, context: context)
        return bandAfterQuestionCategory(promptBand, context: context)
    }

    private static func bandAfterPromptLength(
        _ band: AdaptiveResponseBand,
        context: AdaptiveResponsePolicyContext
    ) -> AdaptiveResponseBand {
        if isMicroPrompt(context.lowercasedText, wordCount: context.wordCount, category: context.category) {
            return .micro
        }
        if let selfBand = unknownSelfBand(context) {
            return selfBand
        }
        if isShortPrompt(context.lowercasedText, wordCount: context.wordCount, category: context.category) {
            return min(band, .short)
        }
        return band
    }

    private static func bandAfterQuestionCategory(
        _ band: AdaptiveResponseBand,
        context: AdaptiveResponsePolicyContext
    ) -> AdaptiveResponseBand {
        switch context.category {
        case .systemDesign:
            return max(band, context.profile.length == .concise ? .standard : .expanded)
        case .behavioral, .caseStudy:
            return max(band, context.profile.length == .concise ? .short : .standard)
        case .technical, .situational, .roleplay:
            return max(band, .short)
        case .smallTalk:
            return min(band, .short)
        case .competency, .cultureFit:
            return conciseCompetencyBand(band, context: context)
        case .unknown:
            return isReflectiveFollowUp(context.lowercasedText) ? max(band, .short) : band
        }
    }

    private static func conciseCompetencyBand(
        _ band: AdaptiveResponseBand,
        context: AdaptiveResponsePolicyContext
    ) -> AdaptiveResponseBand {
        if context.wordCount <= 6 && context.profile.length == .concise {
            return min(band, .short)
        }
        return band
    }

    private static func bandAfterMeetingType(
        _ band: AdaptiveResponseBand,
        context: AdaptiveResponsePolicyContext
    ) -> AdaptiveResponseBand {
        switch context.profile.meetingType {
        case .meeting, .casual:
            return min(band, .short)
        case .clientCall:
            return clientCallBand(band, context: context)
        case .presentation:
            return presentationBand(band, context: context)
        case .brainstorming:
            return band == .micro ? .short : band
        case .interview, .unknown:
            return band
        }
    }

    private static func clientCallBand(
        _ band: AdaptiveResponseBand,
        context: AdaptiveResponsePolicyContext
    ) -> AdaptiveResponseBand {
        if context.shouldClampExpandedClientCall(band: band) {
            return .standard
        }
        return band
    }

    private static func presentationBand(
        _ band: AdaptiveResponseBand,
        context: AdaptiveResponsePolicyContext
    ) -> AdaptiveResponseBand {
        let isSubstantiveTurn = context.intent == .question ||
            (context.intent == .instruction && isSubstantiveInstruction(context.category))
        let isSubstantiveInstructionTurn = context.intent == .instruction && isSubstantiveInstruction(context.category)
        if !isSubstantiveTurn || (!isSubstantiveInstructionTurn && isShortPrompt(context.lowercasedText, wordCount: context.wordCount, category: context.category)) {
            return .short
        }
        return band
    }

    private static func isSubstantiveInstruction(_ category: QuestionCategory) -> Bool {
        category != .unknown && category != .smallTalk
    }

    private static func bandForStatement(wordCount: Int, baselineBand: AdaptiveResponseBand, meetingType: MeetingType) -> AdaptiveResponseBand {
        let allowsExpandedDiscussion: Bool
        switch meetingType {
        case .meeting, .brainstorming, .clientCall:
            allowsExpandedDiscussion = true
        default:
            allowsExpandedDiscussion = false
        }

        if allowsExpandedDiscussion && wordCount > 18 {
            return min(max(baselineBand, .short), .standard)
        }

        return min(max(baselineBand, .micro), .short)
    }

    private static func baselineBand(for length: ResponseLength) -> AdaptiveResponseBand {
        switch length {
        case .concise: return .short
        case .detailed: return .standard
        case .comprehensive: return .expanded
        }
    }

    private static func sentenceAndWordBudget(
        for band: AdaptiveResponseBand,
        profile: UserProfile
    ) -> ResponseBudget {
        sentenceWordBudgets[band]?[profile.length] ?? .micro
    }

    private static func neutralFallbackForError(turn: ConversationTurn, error: AppError) -> String {
        return "I encountered an error. Could you please repeat that?"
    }

    private static func tokenBudget(for band: AdaptiveResponseBand, profile: UserProfile) -> Int {
        let multiplier = profile.interviewLanguage == "en" ? 1 : 2
        let baseBudget = tokenBudgets[profile.length]?[band] ?? 96
        return min(baseBudget * multiplier, profile.length.maxOutputTokens)
    }

    private static func adjustedBandForExperienceLevel(
        _ band: AdaptiveResponseBand,
        context: AdaptiveResponsePolicyContext
    ) -> AdaptiveResponseBand {
        guard context.intent == .question else { return band }
        
        // Role-play / creative prompts should stay brief even for seniors
        if isRolePlay(context.lowercasedText) { return band }

        if context.isSeniorLevel {
            return context.profile.length == .concise ? max(band, .standard) : max(band, .expanded)
        }

        if context.isJuniorLevel {
            return min(band, .standard)
        }

        // Mid-Level: enforce a standard floor so it doesn't drop to .short unexpectedly for complex topics
        if context.isReflectiveTopic {
            return max(band, .standard)
        }
        return band
    }
    
    public static func isRolePlay(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return lowered.contains("pretend") || lowered.contains("role-play") || lowered.contains("act as")
    }

    public static func isReflectiveFollowUp(_ text: String) -> Bool {
        let triggers = [
            "elaborate", "tell me more", "differently next time", "describe a situation",
            "give me an example", "what else", "why did you", "how did that",
            "could you explain", "walk me through", "anything else", "share"
        ]
        let lower = text.lowercased()
        return triggers.contains { lower.contains($0) }
    }

    private static func shouldLeadDirectly(intent: UtteranceIntent, category: QuestionCategory) -> Bool {
        switch intent {
        case .question, .checkIn, .instruction, .scheduling:
            return true
        case .acknowledgement, .statement, .filler, .unknown:
            return category != .behavioral && category != .caseStudy
        }
    }

    private static func speakabilityHint(for band: AdaptiveResponseBand, category: QuestionCategory, intent: UtteranceIntent) -> String {
        if let intentHint = speakabilityHint(for: intent) {
            return intentHint
        }

        return speakabilityHint(for: band, category: category)
    }

    private static func speakabilityHint(for intent: UtteranceIntent) -> String? {
        switch intent {
        case .acknowledgement:
            return "A brief natural acknowledgement is enough."
        case .checkIn:
            return "Reply with a quick confirmation, correction, or tiny clarification."
        case .instruction:
            return "Confirm or respond to the instruction briefly without turning it into a full answer."
        case .scheduling:
            return "Keep it practical: confirm timing, availability, or the next step in a short line."
        case .statement:
            return "Respond to the point they made with a short, relevant conversational reply."
        case .filler:
            return "Keep it extremely short and grounded in the moment."
        case .question, .unknown:
            return nil
        }
    }

    private static func speakabilityHint(for band: AdaptiveResponseBand, category: QuestionCategory) -> String {
        switch band {
        case .micro:
            return "Keep it short, but still answer in a complete sentence if possible."
        case .short:
            return "Give a compact answer with one useful detail, not a fragment."
        case .standard:
            if category == .technical || category == .systemDesign {
                return "Be clear and grounded, but still complete: answer, explain briefly, and name one trade-off or example."
            }
            return "Give the answer plus one concrete supporting detail or example."
        case .expanded:
            return "Develop the answer fully with context, reasoning, and one concrete result or trade-off."
        }
    }

    private static func isMicroPrompt(_ text: String, wordCount: Int, category: QuestionCategory) -> Bool {
        if category == .smallTalk && wordCount <= 8 {
            return true
        }

        if wordCount <= 3 {
            return true
        }

        // Greetings match on word boundaries: substring matching would flag any
        // text containing "hi" or "hey" inside a word ("this", "architecture").
        let greetings = ["hello", "hi", "hey", "thanks", "thank you"]
        if greetings.contains(where: { containsWordPhrase(text, $0) }) {
            return true
        }

        let phrases = [
            "can you hear me",
            "hear me properly",
            "are you there",
            "good morning",
            "good afternoon",
            "good evening",
            "tea or coffee",
            "grab a tea",
            "grab a coffee"
        ]

        return phrases.contains { text.contains($0) }
    }

    private static func containsWordPhrase(_ text: String, _ phrase: String) -> Bool {
        let words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let phraseWords = phrase.split(separator: " ").map(String.init)
        guard !phraseWords.isEmpty, words.count >= phraseWords.count else {
            return false
        }
        for start in 0...(words.count - phraseWords.count) {
            if Array(words[start..<(start + phraseWords.count)]) == phraseWords {
                return true
            }
        }
        return false
    }

    /// The question asks the user for something about themselves. A closed fact (name,
    /// age, school...) is one line; so is an intro ("tell me about yourself") with no CV
    /// or notes behind it: a single fill-in-the-blanks sentence. Full interview depth
    /// for either can only be filled with invention.
    private static func unknownSelfBand(_ context: AdaptiveResponsePolicyContext) -> AdaptiveResponseBand? {
        let intro = [
            "about yourself", "introduce yourself", "your background", "your story", "who you are",
            "walk me through your resume", "walk me through your cv",
        ]
        if isSelfFactLookup(context.lowercasedText, wordCount: context.wordCount) { return .micro }
        let profile = context.profile
        let noBackground = profile.resumeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && profile.extraContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return noBackground && context.wordCount <= 14 && intro.contains { context.lowercasedText.contains($0) }
            ? .micro : nil
    }

    /// A closed question asking for one fact about the person answering (name, age,
    /// place, employer, school, title, pay, contact). The fact nouns are a bounded
    /// set — the fields of a CV and an intro — so this does not enumerate questions.
    /// Anything that asks for reasoning or a story ("why", "when ...", "with X") is
    /// left to the normal depth rules.
    private static func isSelfFactLookup(_ text: String, wordCount: Int) -> Bool {
        let open = [
            "why", " when ", " if ", " while ", " during ", " about ", "think", "would",
            "explain", "describe", "walk me", "approach",
        ]
        let facts = [
            "your name", "call you", "how old", "your age", "birthday", "where do you live",
            "where are you from", "where are you based", "where you live", "which city",
            "what city", "which country", "what country", "hometown", "nationality",
            "what do you do", "for a living", "day job", "your job", "job title", "your title",
            "your role", "your position", "occupation", "profession", "who do you work",
            "work for", "work at", "your employer", "your company", "which company",
            "what company", "which university", "what university", "which school", "what school",
            "where did you study", "where did you graduate", "your degree", "what did you study",
            "your major", "salary", "compensation", "notice period", "your email",
            "email address", "phone number", "your number", "linkedin", "portfolio",
            "how many years", "languages do you speak", "who am i speaking", "who am i talking",
            "who are you", "do for work", "line of work", "what you do", "where do you stay",
            "where do you reside", "neighbourhood", "neighborhood", "area do you live", "live in",
            "where were you born", "last name", "first name", "full name", "where did you train",
            "last job", "previous job", "previous company", "last company", "last role", "previous role",
            "current employer", "married", "your kids", "children", "health condition", "your health", "visa", "award", "hobbies", "outside of work", "for fun", "certification", "relocat", "work remotely", "where are you currently", "where do you currently", "languages do you", "fluent in",
        ]
        guard wordCount <= 14 else { return false }
        let padded = " \(text) "
        // "experience with X" asks about a skill, not a CV field.
        let aboutASkill = padded.contains(" with ") && (text.contains("experience") || text.contains("years"))
        // "your position on X" asks for a stance, not a job title.
        let aboutAStance = ["position on ", "position regarding ", "position toward"].contains { text.contains($0) }
        // The caller asking who is on the line addresses nobody by "you".
        let addressed = text.contains("who am i speaking")
            || text.contains("who am i talking")
            || ["you", "your", "yours", "yourself"].contains { containsWordPhrase(text, $0) }
        return addressed
            && !aboutASkill
            && !aboutAStance
            && !open.contains { padded.contains($0) }
            && facts.contains { text.contains($0) }
    }

    private static func isShortPrompt(_ text: String, wordCount: Int, category: QuestionCategory) -> Bool {
        if category == .smallTalk {
            return true
        }

        if wordCount <= 10 {
            return true
        }

        let phrases = [
            "what are you doing right now",
            "how are you",
            "what's up",
            "tell me about yourself",
            "walk me through",
            "why this role",
            "why this company"
        ]

        if phrases.contains(where: { text.contains($0) }) {
            return true
        }

        return text.hasPrefix("what ") && wordCount <= 14
    }

    private static func shouldUseBullets(for text: String, band: AdaptiveResponseBand, category: QuestionCategory) -> Bool {
        guard band >= .standard else { return false }

        if [QuestionCategory.systemDesign, .caseStudy].contains(category) {
            return true
        }

        let listSignals = ["top", "list", "steps", "ways", "reasons", "approach", "framework", "plan"]
        return listSignals.contains(where: { text.contains($0) })
    }

    private static func wordCount(in text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    #endif
}

#if !canImport(MeetingFlowCore)

private struct AdaptiveResponsePolicyContext {
    let turn: ConversationTurn
    let profile: UserProfile
    let trimmedText: String
    let lowercasedText: String
    let wordCount: Int
    let baselineBand: AdaptiveResponseBand

    var intent: UtteranceIntent { turn.utteranceIntent }
    var category: QuestionCategory { turn.questionCategory }

    var isDeepClientCallCategory: Bool {
        category == .systemDesign || category == .caseStudy
    }

    func shouldClampExpandedClientCall(band: AdaptiveResponseBand) -> Bool {
        band == .expanded && intent == .question && !isDeepClientCallCategory
    }

    var isSeniorLevel: Bool {
        containsExperienceLevel(["senior", "lead", "principal", "staff", "director"])
    }

    var isJuniorLevel: Bool {
        containsExperienceLevel(["junior", "entry", "associate"])
    }

    var isReflectiveTopic: Bool {
        depthSensitiveCategories.contains(category) ||
            AdaptiveResponsePolicy.isReflectiveFollowUp(category.displayName.lowercased()) ||
            AdaptiveResponsePolicy.isReflectiveFollowUp(lowercasedText)
    }

    init(turn: ConversationTurn, profile: UserProfile) {
        self.turn = turn
        self.profile = profile
        self.trimmedText = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.lowercasedText = trimmedText.lowercased()
        self.wordCount = Self.wordCount(in: trimmedText)
        self.baselineBand = Self.baselineBand(for: profile.length)
    }

    private func containsExperienceLevel(_ keywords: [String]) -> Bool {
        let level = profile.experienceLevel.lowercased()
        return keywords.contains { level.contains($0) }
    }

    private static func baselineBand(for length: ResponseLength) -> AdaptiveResponseBand {
        switch length {
        case .concise: return .short
        case .detailed: return .standard
        case .comprehensive: return .expanded
        }
    }

    private static func wordCount(in text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }
}

private let depthSensitiveCategories: Set<QuestionCategory> = [
    .behavioral,
    .technical,
    .situational,
    .competency,
    .caseStudy,
    .systemDesign
]

private struct ResponseBudget: Sendable, Hashable {
    let minSentences: Int
    let maxSentences: Int
    let minWords: Int
    let maxWords: Int

    static let micro = ResponseBudget(minSentences: 1, maxSentences: 1, minWords: 4, maxWords: 24)
}

private let sentenceWordBudgets: [AdaptiveResponseBand: [ResponseLength: ResponseBudget]] = [
    .micro: [
        .concise: .micro,
        .detailed: .micro,
        .comprehensive: .micro
    ],
    .short: [
        .concise: ResponseBudget(minSentences: 1, maxSentences: 3, minWords: 12, maxWords: 48),
        .detailed: ResponseBudget(minSentences: 1, maxSentences: 3, minWords: 18, maxWords: 56),
        .comprehensive: ResponseBudget(minSentences: 1, maxSentences: 4, minWords: 30, maxWords: 64)
    ],
    .standard: [
        .concise: ResponseBudget(minSentences: 2, maxSentences: 4, minWords: 40, maxWords: 95),
        .detailed: ResponseBudget(minSentences: 3, maxSentences: 5, minWords: 50, maxWords: 115),
        .comprehensive: ResponseBudget(minSentences: 2, maxSentences: 6, minWords: 80, maxWords: 155)
    ],
    .expanded: [
        .concise: ResponseBudget(minSentences: 3, maxSentences: 6, minWords: 60, maxWords: 160),
        .detailed: ResponseBudget(minSentences: 4, maxSentences: 8, minWords: 140, maxWords: 280),
        .comprehensive: ResponseBudget(minSentences: 6, maxSentences: 10, minWords: 300, maxWords: 520)
    ]
]

private let tokenBudgets: [ResponseLength: [AdaptiveResponseBand: Int]] = [
    .concise: [
        .micro: 48,
        .short: 96,
        .standard: 160,
        .expanded: 220
    ],
    .detailed: [
        .micro: 64,
        .short: 128,
        .standard: 320,
        .expanded: 520
    ],
    .comprehensive: [
        .micro: 72,
        .short: 192,
        .standard: 420,
        .expanded: 960
    ]
]

#endif
