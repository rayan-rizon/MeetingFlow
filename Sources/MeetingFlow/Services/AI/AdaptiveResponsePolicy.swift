import Foundation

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
        min(maxOutputTokens * 2 + 32, 960)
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

    public static func resolve(for turn: ConversationTurn, profile: UserProfile) -> AdaptiveResponsePolicy {
        let trimmedText = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercasedText = trimmedText.lowercased()
        let wordCount = wordCount(in: trimmedText)
        let baselineBand = baselineBand(for: profile.length)
        let intent = turn.utteranceIntent
        var band = baselineBand

        switch intent {
        case .acknowledgement, .checkIn, .instruction, .scheduling, .filler:
            band = .micro
        case .statement:
            band = bandForStatement(wordCount: wordCount, baselineBand: baselineBand, meetingType: profile.meetingType)
        case .question, .unknown:
            if isMicroPrompt(lowercasedText, wordCount: wordCount, category: turn.questionCategory) {
                band = .micro
            } else if isShortPrompt(lowercasedText, wordCount: wordCount, category: turn.questionCategory) {
                band = min(band, .short)
            }

            switch turn.questionCategory {
            case .behavioral, .caseStudy, .systemDesign:
                let floor: AdaptiveResponseBand = profile.length == .concise ? .standard : .expanded
                band = max(band, floor)
            case .technical, .situational, .roleplay:
                let floor: AdaptiveResponseBand = profile.length == .concise ? .short : .standard
                band = max(band, floor)
            case .smallTalk:
                band = min(band, .short)
            case .competency, .cultureFit:
                if wordCount <= 10 {
                    band = min(band, .short)
                }
            case .unknown:
                break
            }
        }

        switch profile.meetingType {
        case .businessMeeting, .salesCall, .teamSync, .oneOnOne, .projectPlanning, .customerSupport:
            if band == .expanded && intent == .question && turn.questionCategory != .systemDesign && turn.questionCategory != .caseStudy {
                band = .standard
            }
        case .casual, .networking:
            if intent != .question || (turn.questionCategory != .behavioral && turn.questionCategory != .caseStudy) {
                band = min(band, .short)
            }
        case .presentation, .training:
            if intent != .question || isShortPrompt(lowercasedText, wordCount: wordCount, category: turn.questionCategory) {
                band = .short
            }
        case .brainstorming:
            if band == .micro {
                band = .short
            }
        case .interview, .unknown:
            break
        }

        let budgets = sentenceAndWordBudget(for: band)
        let prefersBullets = profile.useBulletPoints && shouldUseBullets(for: lowercasedText, band: band, category: turn.questionCategory)

        return AdaptiveResponsePolicy(
            utteranceIntent: intent,
            band: band,
            minSentences: budgets.minSentences,
            maxSentences: budgets.maxSentences,
            minWords: budgets.minWords,
            maxWords: budgets.maxWords,
            maxOutputTokens: tokenBudget(for: band, profile: profile),
            prefersBullets: prefersBullets,
            allowsMultipleParagraphs: band == .expanded,
            shouldLeadWithDirectAnswer: shouldLeadDirectly(intent: intent, category: turn.questionCategory),
            speakabilityHint: speakabilityHint(for: band, category: turn.questionCategory, intent: intent)
        )
    }

    private static func bandForStatement(wordCount: Int, baselineBand: AdaptiveResponseBand, meetingType: MeetingType) -> AdaptiveResponseBand {
        let allowsExpandedDiscussion: Bool
        switch meetingType {
        case .businessMeeting, .teamSync, .oneOnOne, .projectPlanning, .brainstorming, .salesCall:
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

    private static func sentenceAndWordBudget(for band: AdaptiveResponseBand) -> (minSentences: Int, maxSentences: Int, minWords: Int, maxWords: Int) {
        switch band {
        case .micro:
            return (1, 1, 4, 18)
        case .short:
            return (1, 2, 10, 40)
        case .standard:
            return (2, 4, 35, 95)
        case .expanded:
            return (4, 6, 80, 180)
        }
    }

    private static func tokenBudget(for band: AdaptiveResponseBand, profile: UserProfile) -> Int {
        let multiplier = profile.interviewLanguage == "en" ? 1 : 2

        let baseBudget: Int
        switch (profile.length, band) {
        case (.concise, .micro): baseBudget = 48
        case (.concise, .short): baseBudget = 96
        case (.concise, .standard): baseBudget = 160
        case (.concise, .expanded): baseBudget = 224
        case (.detailed, .micro): baseBudget = 56
        case (.detailed, .short): baseBudget = 128
        case (.detailed, .standard): baseBudget = 240
        case (.detailed, .expanded): baseBudget = 400
        case (.comprehensive, .micro): baseBudget = 64
        case (.comprehensive, .short): baseBudget = 144
        case (.comprehensive, .standard): baseBudget = 320
        case (.comprehensive, .expanded): baseBudget = 640
        }

        return min(baseBudget * multiplier, profile.length.maxOutputTokens)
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
            break
        }

        switch band {
        case .micro:
            return "Say it in one breath and stop once the answer lands."
        case .short:
            return "Keep it natural and easy to say aloud without sounding clipped."
        case .standard:
            if category == .technical || category == .systemDesign {
                return "Be clear and grounded, but keep the explanation tight enough to deliver smoothly in a live conversation."
            }
            return "Give the answer, one supporting detail, and move on before it turns into a monologue."
        case .expanded:
            return "Develop the answer fully, but keep each sentence purposeful and easy to speak in a meeting setting."
        }
    }

    private static func isMicroPrompt(_ text: String, wordCount: Int, category: QuestionCategory) -> Bool {
        if category == .smallTalk && wordCount <= 8 {
            return true
        }

        if wordCount <= 4 {
            return true
        }

        let phrases = [
            "can you hear me",
            "hear me properly",
            "are you there",
            "hello",
            "hi",
            "hey",
            "good morning",
            "good afternoon",
            "good evening",
            "thank you",
            "thanks",
            "tea or coffee",
            "grab a tea",
            "grab a coffee"
        ]

        return phrases.contains { text.contains($0) }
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
}