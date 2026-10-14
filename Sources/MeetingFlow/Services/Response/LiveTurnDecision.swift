import Foundation

enum LiveTurnDecisionPhase: String, Codable, Sendable {
    case partial
    case final
}

enum LiveTurnRoute: String, Codable, Sendable {
    case wait
    case ignore
    case brief
    case answer
}

struct LiveTurnDecision: Sendable, Equatable {
    static let jevModel = "typesafe/jev-1.13"

    let route: LiveTurnRoute
    let confidence: Double
    let category: QuestionCategory?
    let categoryConfidence: Double?
    let model: String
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
        analysis: TurnIntentAnalysis
    ) -> LiveTurnDecision? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return local(.ignore, category: analysis.category) }

        switch analysis.intent {
        case .acknowledgement, .filler:
            return local(.ignore, category: analysis.category)

        case .checkIn, .instruction, .scheduling:
            return phase == .final
                ? local(.brief, category: analysis.category)
                : nil

        case .question:
            if phase == .final || Self.endsWithQuestionMark(trimmed) {
                return local(.answer, category: analysis.category)
            }
            // A question-shaped partial can be cut off in the middle of speech.
            return nil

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

    static func fallback(
        phase: LiveTurnDecisionPhase,
        analysis: TurnIntentAnalysis
    ) -> LiveTurnDecision {
        if phase == .partial {
            return local(.wait, category: analysis.category)
        }
        switch analysis.intent {
        case .question:
            return local(.answer, category: analysis.category)
        case .checkIn, .instruction, .scheduling:
            return local(.brief, category: analysis.category)
        case .acknowledgement, .filler, .statement, .unknown:
            return local(.ignore, category: analysis.category)
        }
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
