import Foundation
import MeetingFlowCore

enum LiveTurnDecisionPhase: String, Codable, Sendable {
    case partial
    case final
}

enum LiveTurnRoute: String, Codable, Sendable {
    case wait
    case ignore
    case brief
    case answer

    var producesReply: Bool { self == .answer || self == .brief }
}

struct LiveTurnDecision: Sendable, Equatable {
    static let jevModel = "typesafe/jev-1.14"

    let route: LiveTurnRoute
    let confidence: Double
    let category: QuestionCategory?
    let categoryConfidence: Double?
    let model: String
}

/// What the decided turn is a reply to. Without it the model reads "that's
/// still too high level" or "not sure about that" as one isolated sentence.
struct LiveTurnDecisionContext: Sendable, Equatable {
    struct Turn: Sendable, Equatable, Encodable {
        /// "other" (the person the copilot listens to), "user", or "assistant"
        /// (the suggestion shown on screen, which the user may have read out).
        let speaker: String
        let text: String
    }

    static let maxTurns = 4
    /// The server rejects longer turns; the tail is what the reply refers to.
    static let maxTurnCharacters = 600
    static let maxSuggestionCharacters = 400
    static let empty = LiveTurnDecisionContext(recentTurns: [], meetingType: "general")

    let recentTurns: [Turn]
    let meetingType: String
    /// The user's name, so a question put to a colleague by name is not
    /// answered for them. Empty when unknown.
    var userName: String = ""
    /// The other speaker's request the last on-screen answer replied to, so a
    /// restatement of it is not answered twice. Empty when nothing was.
    var lastAnswered: String = ""
    var supportingContext: String = ""
    var hasPendingRequest = false

    /// The turns before `turn` (or the latest ones when it is not in history
    /// yet, as for a partial), oldest first.
    static func from(
        history: [ConversationTurn],
        before turnID: UUID?,
        meetingType: MeetingType,
        userName: String = ""
    ) -> LiveTurnDecisionContext {
        var earlier = history
        if let turnID, let index = history.lastIndex(where: { $0.id == turnID }) {
            earlier = Array(history[..<index])
        }
        let turns = earlier.suffix(maxTurns).compactMap { turn -> Turn? in
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            switch turn.speaker {
            case .interviewer, .unknown: return Turn(speaker: "other", text: String(text.suffix(maxTurnCharacters)))
            case .candidate: return Turn(speaker: "user", text: String(text.suffix(maxTurnCharacters)))
            case .ai: return Turn(speaker: "assistant", text: String(text.prefix(maxSuggestionCharacters)))
            }
        }
        return LiveTurnDecisionContext(
            recentTurns: turns,
            meetingType: wireName(meetingType),
            userName: String(userName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
            lastAnswered: lastAnswered(in: earlier)
        )
    }

    /// The other speaker's turn the latest answer replied to: the last
    /// interviewer turn before the latest on-screen suggestion.
    static func lastAnswered(in history: [ConversationTurn]) -> String {
        guard let answerIndex = history.lastIndex(where: { $0.speaker == .ai }) else { return "" }
        let asked = history[..<answerIndex].last { $0.speaker == .interviewer || $0.speaker == .unknown }
        let text = asked?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String(text.suffix(maxTurnCharacters))
    }

    static func wireName(_ type: MeetingType) -> String {
        switch type {
        case .interview: return "interview"
        case .meeting: return "meeting"
        case .clientCall: return "client_call"
        case .presentation: return "presentation"
        case .casual: return "casual"
        case .brainstorming: return "brainstorming"
        case .unknown: return "general"
        }
    }
}

/// Deterministic guardrails around the remote decision model.
///
/// Jev is intentionally not on every turn: obvious questions and conversational
/// micro-turns are cheaper and faster to decide locally. It is reserved for the
/// cases that actually need semantic judgment, especially incomplete speech and
/// declarative-looking indirect requests.
enum LiveTurnRoutingPolicy {
    static let minimumConfidence = 0.72
    /// Jev's top choice among four routes; below this it is close to a guess.
    static let minimumFinalReplyConfidence = 0.3
    static let minimumFinalBriefConfidence = 0.6

    /// Returns `nil` only when the semantic decision model should be consulted.
    static func localDecision(
        text: String,
        phase: LiveTurnDecisionPhase,
        analysis: TurnIntentAnalysis,
        context: LiveTurnDecisionContext = .empty
    ) -> LiveTurnDecision? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return local(.ignore, category: analysis.category) }
        if phase == .final && context.hasPendingRequest { return nil }

        switch analysis.intent {
        case .acknowledgement, .filler:
            return local(.ignore, category: analysis.category)

        case .checkIn, .instruction, .scheduling:
            return phase == .final
                ? local(.brief, category: analysis.category)
                : nil

        case .question:
            // A question put to someone else by name, or a restatement of the
            // one just answered, is Jev's call: it is told the user's name and
            // the last answered request.
            return questionDecision(trimmed, phase: phase, category: analysis.category, context: context)

        case .statement:
            if phase == .partial {
                return local(.ignore, category: analysis.category)
            }
            // Whether a statement expects a reply is a question of meaning,
            // not length: "Convince me.", "Not convinced.", "Over to you." and
            // "Your design ignores latency." are all short. Only a lone word is
            // settled locally; everything else is Jev's call. (Acknowledgements
            // and filler never reach this branch.)
            // Counted per script: a whole Japanese or Chinese sentence has no
            // spaces and used to count as one word, so every question in those
            // languages was ignored here.
            let wordCount = SpokenWordCount.count(trimmed)
            return wordCount < 2 ? local(.ignore, category: analysis.category) : nil

        case .unknown:
            return nil
        }
    }

    private static func questionDecision(_ text: String, phase: LiveTurnDecisionPhase,
                                         category: QuestionCategory, context: LiveTurnDecisionContext) -> LiveTurnDecision? {
        if needsAddressingReview(text, context: context) { return nil }
        guard phase == .final || endsWithQuestionMark(text) else { return nil }
        return local(.answer, category: category)
    }

    static func needsAddressingReview(_ text: String, context: LiveTurnDecisionContext) -> Bool {
        return turnNeedsAddressingReview(
            text: text,
            userFullName: context.userName,
            lastAnswered: context.lastAnswered
        )
    }

    /// `?`, the fullwidth `？` used in Chinese and Japanese, and the Arabic `؟`.
    static func endsWithQuestionMark(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return last == "?" || last == "？" || last == "؟"
    }

    static func accepted(
        _ decision: LiveTurnDecision,
        phase: LiveTurnDecisionPhase,
        originalAnalysis: TurnIntentAnalysis
    ) -> LiveTurnDecision {
        // A finished turn trusts Jev's top choice when it says to reply: a
        // missed reply leaves the candidate with nothing at the moment they
        // are expected to speak, while an unneeded one is merely ignored.
        // Measured on unseen interview speech, pushback such as "I think a
        // queue here is overkill" came back as answer at 0.35-0.71 and was
        // discarded. Speculative (partial) decisions keep the strict bar.
        // A brief reply to what may be narration is low value, so only a
        // substantive answer gets the lower bar.
        let repliesOnFinal = phase == .final
            && ((decision.route == .answer && decision.confidence >= minimumFinalReplyConfidence)
                || (decision.route == .brief && decision.confidence >= minimumFinalBriefConfidence))
        guard decision.confidence >= minimumConfidence || repliesOnFinal else {
            return fallback(phase: phase, analysis: originalAnalysis)
        }
        if phase == .partial, decision.route == .brief {
            // Never start a speculative answer for a conversational fragment.
            return local(.wait, category: decision.category ?? originalAnalysis.category)
        }
        return decision
    }

    /// - Parameter text: the turn, when the caller has it. The local classifier
    ///   only knows English request phrasing, so with the router unreachable a
    ///   question without "?" in another language — "Расскажите, пожалуйста, о
    ///   проекте…", "教えてください" — was ignored. Such a turn is answered when it
    ///   opens with a clear request or question word (`requestLeadPattern`).
    static func fallback(
        phase: LiveTurnDecisionPhase,
        analysis: TurnIntentAnalysis,
        text: String = ""
    ) -> LiveTurnDecision {
        if phase == .partial {
            return local(.wait, category: analysis.category)
        }
        switch analysis.intent {
        case .question:
            return local(.answer, category: analysis.category)
        case .checkIn, .instruction, .scheduling:
            return local(.brief, category: analysis.category)
        case .statement, .unknown:
            return local(opensWithRequestLead(text) ? .answer : .ignore, category: analysis.category)
        case .acknowledgement, .filler:
            return local(.ignore, category: analysis.category)
        }
    }

    /// Request and question openers in the picker's non-English languages. Only
    /// unambiguous words, at the start: Arabic "من" (who / from) or Russian
    /// "как" (how / as) also open ordinary statements and are left out.
    static let requestLeadPattern = try? NSRegularExpression(
        pattern: "^(?:"
            + "cuént[ae](?:me|nos)|cuénteme|háblame|hábleme|háblanos|descr[íi]b[ae]|expli[cq]u?[ae]|dime|dígame|puedes|podrías|podría|¿"       // es
            + "|parlez-moi|parle-moi|racontez|raconte|décrivez|décris|expliquez|explique|dites-moi|dis-moi|pouvez-vous|peux-tu|pourriez-vous|est-ce que" // fr
            + "|erzähl(?:en sie)?|beschreib(?:en sie)?|erklär(?:en sie)?|können sie|kannst du|könnten sie|warum|wieso|weshalb"                // de
            + "|conte-me|me conte|fale sobre|me fale|descreva|você pode|pode me|poderia"                                                     // pt
            + "|raccontami|mi racconti|parlami|mi parli|descrivi|descriva|spiegami|mi spieghi|puoi|potresti|potrebbe|perché"                  // it
            + "|vertel|beschrijf|leg uit|kun je|kunt u|zou je|waarom"                                                                         // nl
            + "|anlat|açıkla|neden|nasıl"                                                                                                       // tr
            + "|opowiedz|opisz|wyjaśnij|czy|dlaczego"                                                                                           // pl
            + "|berätta|förklara|kan du|skulle du|varför"                                                                                       // sv
            + "|fortæl|forklar|hvorfor|fortell|hvorfor|vil du"                                                                                  // da, no
            + "|beskriv"                                                                                                                         // sv, da, no
            + "|kerro|kuvaile|selitä|voitko|voisitko|miksi|miten"                                                                               // fi
            + "|расскажите|расскажи|опишите|опиши|объясните|объясни|можете|можешь|могли бы|почему|зачем"                                       // ru
            + "|هل|ماذا|لماذا|كيف|متى|حدثني|حدثنا|أخبرني|أخبرنا|اشرح|صف"                                                                       // ar
            + "|क्या|कैसे|क्यों|बताइए|बताइये|बताओ|बताएं|समझाइए"                                                                                // hi
            + "|কেন|কিভাবে|কীভাবে|বলুন|বলো|বলবেন|ব্যাখ্যা করুন"                                                                                // bn
            + "|请|为什么|怎么|如何|能不能|你能|您能"                                                                                              // zh
            + "|なぜ|どうして|どのように"                                                                                                         // ja
            + "|왜|어떻게|무엇"                                                                                                                    // ko
            + ")",
        options: [.caseInsensitive]
    )

    /// Japanese and Korean put the request at the end: "…教えてください", "…말씀해 주세요".
    static let requestTailPattern = try? NSRegularExpression(
        pattern: "(?:教えて|説明して|話して|聞かせて)(?:ください|くれますか|もらえますか)[。．]?$|(?:ですか|ますか|でしょうか)[。．]?$|(?:말씀해|설명해|알려) ?주(?:세요|시겠어요|시겠습니까)[.。]?$|(?:까요|나요|습니까)[.。]?$",
        options: []
    )

    static func opensWithRequestLead(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        return requestLeadPattern?.firstMatch(in: trimmed, range: range) != nil
            || requestTailPattern?.firstMatch(in: trimmed, range: range) != nil
    }

    static func routedTurn(_ turn: ConversationTurn, decision: LiveTurnDecision) -> ConversationTurn {
        let intent: UtteranceIntent
        switch decision.route {
        case .answer: intent = .question
        case .brief:
            intent = turn.utteranceIntent == .unknown ? .checkIn : turn.utteranceIntent
        case .wait, .ignore:
            intent = turn.utteranceIntent
        }
        return ConversationTurn(
            id: turn.id,
            speaker: turn.speaker,
            text: turn.text,
            timestamp: turn.timestamp,
            confidence: turn.confidence,
            detectedLanguage: turn.detectedLanguage,
            questionCategory: decision.category ?? turn.questionCategory,
            utteranceIntent: intent,
            transcriptSource: turn.transcriptSource
        )
    }

    private static func local(
        _ route: LiveTurnRoute,
        category: QuestionCategory
    ) -> LiveTurnDecision {
        LiveTurnDecision(
            route: route,
            confidence: 1,
            category: category,
            categoryConfidence: 1,
            model: "local"
        )
    }
}
