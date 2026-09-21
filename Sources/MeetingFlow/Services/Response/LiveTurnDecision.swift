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
            if phase == .final || trimmed.hasSuffix("?") {
                return local(.answer, category: analysis.category)
            }
            // A question-shaped partial can be cut off in the middle of speech.
            return nil

        case .statement:
            if phase == .partial {
                return local(.ignore, category: analysis.category)
            }
            // Longer statements can contain indirect requests ("I was hoping
            // you could explain..."). Let Jev distinguish those from narration.
            let wordCount = trimmed.split(whereSeparator: { $0.isWhitespace }).count
            return wordCount < 8 ? local(.ignore, category: analysis.category) : nil

        case .unknown:
            return nil
        }
    }

    static func accepted(
        _ decision: LiveTurnDecision,
        phase: LiveTurnDecisionPhase,
        originalAnalysis: TurnIntentAnalysis
    ) -> LiveTurnDecision {
        guard decision.confidence >= minimumConfidence else {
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
