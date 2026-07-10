import Foundation

struct ResponseFallbackContext {
    let turn: ConversationTurn
    let profile: UserProfile
    let priorResponse: String?
}

enum ResponseFallbackAnswerBuilder {
    static func answer(for context: ResponseFallbackContext) -> String {
        answerResolver(for: context)(context)
    }

    private static func conversationalReply(for context: ResponseFallbackContext) -> String {
        let topic = TopicSummary(question: context.turn.text)
        return ConversationalReply(intent: context.turn.utteranceIntent)
            .text(topic: topic, priorResponse: context.priorResponse)
    }

    private static func smallTalkReply(for context: ResponseFallbackContext) -> String {
        let topic = TopicSummary(question: context.turn.text)
        if topic.contains("weather") {
            return "The weather has been nice enough, thank you. I am ready to continue."
        }
        if topic.contains("office") || topic.contains("finding") {
            return "No trouble finding it, thank you. I am glad to be here."
        }
        if topic.contains("outside") || topic.contains("work") {
            return "Outside work, I like activities that help me reset and stay curious."
        }
        return "It has been a good day so far, thank you. I am ready to get started."
    }

    private static func followUpReply(for context: ResponseFallbackContext) -> String {
        let priorTopic = context.priorResponse.map { TopicSummary(question: $0).shortPhrase } ?? "the previous point"
        return "The useful next angle is \(priorTopic): \(followUpFocus(for: context.profile.tone))"
    }

    private static func followUpFocus(for tone: ResponseTone) -> String {
        switch tone {
        case .formal:
            return "state the concern precisely, assign clear ownership, and confirm the measurable next step."
        case .casual:
            return "keep it simple, name what changed, and agree on the next thing to try."
        case .technical:
            return "clarify the implementation trade-off, validation signal, and failure mode to watch."
        case .executive:
            return "connect the trade-off to business risk, priority, and the decision that needs alignment."
        case .balanced:
            return "clarify the trade-off, define the success signal, and decide what needs action next."
        }
    }

    private static func closingQuestionReply(for context: ResponseFallbackContext) -> String {
        let lowered = context.turn.text.lowercased()
        if lowered.contains("questions for us") {
            return "Yes. I would ask how the team defines success for this role, what the first priority would be, and where I could create the most useful impact early."
        }

        return "One thing I would share that we have not covered is how I work: I keep communication clear, surface risks early, and follow through on measurable outcomes."
    }

    private static func roleplayReply(for context: ResponseFallbackContext) -> String {
        let topic = TopicSummary(question: context.turn.text)
        return """
        I would start by acknowledging \(topic.shortPhrase) calmly and making the other person feel heard. Then I would ask one or two clarifying questions, restate the impact in plain language, and propose a concrete next step. The goal is to lower tension, show ownership, and create a follow-up path that is specific enough for the customer or stakeholder to trust.
        """
    }

    private static func substantiveAnswer(for context: ResponseFallbackContext) -> String {
        let plan = FallbackAnswerPlan(context: context)
        return plan.sections.joined(separator: " ")
    }

    private static func isRoleplayTurn(_ turn: ConversationTurn) -> Bool {
        if turn.questionCategory == .roleplay { return true }
        let lowered = turn.text.lowercased()
        return lowered.contains("pretend") ||
            lowered.contains("role-play") ||
            lowered.contains("unhappy customer") ||
            lowered.contains("customer who")
    }

    private static func isClosingQuestion(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return lowered.contains("questions for us") ||
            lowered.contains("anything else") ||
            lowered.contains("haven't covered") ||
            lowered.contains("have not covered")
    }

    private static func answerResolver(
        for context: ResponseFallbackContext
    ) -> (ResponseFallbackContext) -> String {
        if context.turn.utteranceIntent != .question {
            return conversationalReply
        }
        if context.turn.questionCategory == .smallTalk {
            return smallTalkReply
        }
        if AdaptiveResponsePolicy.isReflectiveFollowUp(context.turn.text) {
            return followUpReply
        }
        if isClosingQuestion(context.turn.text) {
            return closingQuestionReply
        }
        if isRoleplayTurn(context.turn) {
            return roleplayReply
        }
        return substantiveAnswer
    }
}

private struct ConversationalReply {
    let intent: UtteranceIntent

    func text(topic: TopicSummary, priorResponse: String?) -> String {
        switch intent {
        case .acknowledgement:
            return acknowledgementText(topic: topic, priorResponse: priorResponse)
        case .instruction:
            return "Ready. I will shift toward \(topic.shortPhrase) and keep the next answer focused."
        case .scheduling:
            return "That timing works. I will keep the next step clear and practical."
        case .checkIn:
            return "Yes, I am ready. I can keep going and stay concise."
        case .statement:
            return "That context helps. I will factor in \(topic.shortPhrase) when I answer the next question."
        case .filler, .unknown:
            return "Understood. I will stay focused on \(topic.shortPhrase) and keep the response useful."
        case .question:
            return FallbackAnswerPlan(
                context: ResponseFallbackContext(turn: fallbackTurn(topic: topic), profile: UserProfile(), priorResponse: nil)
            ).sections.joined(separator: " ")
        }
    }

    private func acknowledgementText(topic: TopicSummary, priorResponse: String?) -> String {
        let priorTopic = priorResponse.map { TopicSummary(question: $0).shortPhrase } ?? topic.shortPhrase
        return "That connects to \(priorTopic). I would keep that point clear and move to the next question."
    }

    private func fallbackTurn(topic: TopicSummary) -> ConversationTurn {
        ConversationTurn(speaker: .interviewer, text: topic.shortPhrase, confidence: 1.0, utteranceIntent: .question)
    }
}
