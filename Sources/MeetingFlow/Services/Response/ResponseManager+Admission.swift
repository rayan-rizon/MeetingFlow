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

    /// `noteLanguage` is set only when the note is written in a different language than
    /// the answer on screen and answers follow the question's language (Auto-detect).
    nonisolated static func steeringInstruction(for note: String, noteLanguage: String? = nil) -> String {
        let language = noteLanguage.map { "\nThe note is written in \($0). If it is a new question, answer it in \($0)." } ?? ""
        return """
        The user typed this note (their own words, not something said in the meeting): "\(note)"
        Rewrite your previous response so it follows the note, keeping it natural to say aloud. If the note is a new question rather than an instruction, answer that question instead. Use only facts from the profile, the meeting context, the previous response or the note itself.\(language)
        """
    }

    /// The language a typed question is written in, found the way live speech is, so the
    /// answer follows it exactly as it would if the question had been spoken. Text too
    /// short to tell keeps `fallback`: a typed turn used to be stamped English whatever
    /// it said, which sent a Bangla question to the model as an English one.
    nonisolated static func typedLanguage(of text: String, fallback: String) -> String {
        SpokenLanguageDetector.detect(text, fallback: fallback)
    }

    /// The display name of the language to answer a typed note in, or nil when the answer
    /// on screen is already in it, the Answer Language is fixed, or the language is unknown.
    nonisolated static func steeringNoteLanguage(note: String, answerLanguage: String, followsQuestion: Bool) -> String? {
        guard followsQuestion else { return nil }
        let language = typedLanguage(of: note, fallback: answerLanguage)
        guard language != answerLanguage else { return nil }
        return SupportedLanguage.all.first { $0.code == language }?.displayName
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
