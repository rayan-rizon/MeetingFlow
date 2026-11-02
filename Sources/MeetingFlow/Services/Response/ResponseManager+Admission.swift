import Foundation
import MeetingFlowCore

// Pure admission and reuse policies, shared by live entry points and tests.
extension ResponseManager {
    nonisolated static func isSupersededTurn(_ turn: ConversationTurn, in history: [ConversationTurn]) -> Bool {
        guard history.contains(where: { $0.id == turn.id }) else { return false }
        guard let latest = history.last(where: { $0.speaker == .interviewer }) else { return false }
        return latest.timestamp > turn.timestamp
    }

    nonisolated static func admittedAnswerTurn(_ turn: ConversationTurn, explicitlyRequested: Bool) -> ConversationTurn? {
        guard turn.speaker != .ai, turn.isUsable else { return nil }
        guard explicitlyRequested || (turn.speaker == .interviewer && turn.transcriptSource != .microphoneOnly) else { return nil }
        guard explicitlyRequested else { return turn }
        // This is a request copy. Never relabel the captured evidence in history.
        var request = ConversationTurn(id: turn.id, speaker: .interviewer, text: turn.text,
            timestamp: turn.timestamp, confidence: turn.confidence, detectedLanguage: turn.detectedLanguage,
            questionCategory: turn.questionCategory, utteranceIntent: .question,
            transcriptSource: turn.transcriptSource, speakerIdentityID: turn.speakerIdentityID, speakerName: turn.speakerName)
        request.voiceNumber = turn.voiceNumber
        request.speakerNameAppliesToVoice = turn.speakerNameAppliesToVoice
        return request
    }

    nonisolated static func latestTurnToAnswer(in history: [ConversationTurn]) -> ConversationTurn? {
        history.last(where: { $0.speaker == .interviewer })
    }

    nonisolated static func isReusableAnswer(
        question: String,
        language: String,
        hasSharedScreen: Bool,
        hasReferenceDocuments: Bool
    ) -> Bool {
        !hasSharedScreen && !hasReferenceDocuments
            && MeetingFlowCore.isSelfContainedQuestion(text: question, language: language)
    }

    nonisolated static func lostConnection(because error: AppError) -> Bool {
        if error.requiresOfflineFallback { return true }
        if case .planUpgradeRequired(let message) = error { return message == SubscriptionService.accountUnreachableMessage }
        return false
    }

    nonisolated static func steeringInstruction(for note: String) -> String {
        """
        The user typed this note (their own words, not something said in the meeting): "\(note)"
        Rewrite your previous response so it follows the note, keeping it natural to say aloud. If the note is a new question rather than an instruction, answer that question instead. Use only facts from the profile, the meeting context, the previous response or the note itself.
        """
    }

    public nonisolated static func shouldAutoGenerateAlternatives(for category: QuestionCategory) -> Bool {
        guard AppConfig.autoGenerateAlternativesByDefault else { return false }
        switch category {
        case .behavioral, .technical, .caseStudy, .systemDesign:
            return true
        default:
            return false
        }
    }

    nonisolated static func supersededAnswer(
        lastDelivered: (turnID: UUID, turnText: String, responseID: UUID)?,
        turnID: UUID,
        turnText: String
    ) -> UUID? {
        guard let lastDelivered, lastDelivered.turnID == turnID,
              lastDelivered.turnText != turnText else { return nil }
        return lastDelivered.responseID
    }
}
