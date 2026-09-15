import Combine
import Foundation
import MeetingFlowCore

/// A deterministic snapshot derived from the transcript already held by the app.
/// No provider request or additional credit is required.
// UniFFI currently generates the contained Rust value records without
// `Sendable` conformances. This snapshot owns copies of those records and is
// immutable after initialization, so it is safe to transfer as a value.
public struct LiveInterviewGuidanceSnapshot: Equatable, @unchecked Sendable {
    public let checklistItems: [QuestionChecklistItem]
    public let recovery: FollowUpRecoverySuggestion?
    public let answerCoverage: AnswerCoverageState?
    public let clarification: ClarificationGuidance?
    public let delivery: AnswerDeliveryGuidance?

    public static let empty = LiveInterviewGuidanceSnapshot(
        checklistItems: [],
        recovery: nil,
        answerCoverage: nil,
        clarification: nil,
        delivery: nil
    )
}

/// Pure transcript-to-guidance adapter around the shared Rust core.
public enum LiveInterviewGuidanceEngine {
    public static func snapshot(
        for history: [ConversationTurn],
        candidateDraft: String = ""
    ) -> LiveInterviewGuidanceSnapshot {
        guard let currentQuestionIndex = history.lastIndex(where: { $0.speaker == .interviewer }) else {
            return .empty
        }

        let currentQuestion = history[currentQuestionIndex]
        let baseChecklist = MeetingFlowCore.buildQuestionChecklist(question: currentQuestion.text)
        let committedCandidateSpeech = history
            .suffix(from: history.index(after: currentQuestionIndex))
            .filter { $0.speaker == .candidate }
            .map(\.text)
            .joined(separator: " ")
        let candidateSpeech = [committedCandidateSpeech, candidateDraft]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " ")
        let checklist = candidateSpeech.isEmpty
            ? baseChecklist
            : MeetingFlowCore.updateQuestionChecklist(
                items: baseChecklist,
                candidateSpeech: candidateSpeech
            )
        let questionCategory = currentQuestion.questionCategory == .unknown
            ? QuestionClassifier.shared.classify(currentQuestion.text)
            : currentQuestion.questionCategory
        let answerCoverage = AnswerCoverageState(
            question: currentQuestion.text,
            category: questionCategory,
            candidateSpeech: candidateSpeech
        )
        let clarification = ClarificationGuidance(
            question: currentQuestion.text,
            category: questionCategory,
            candidateSpeech: candidateSpeech
        )
        let delivery = AnswerDeliveryGuidance(
            category: questionCategory,
            candidateSpeech: candidateSpeech,
            coverage: answerCoverage
        )

        let earlierTurns = history[..<currentQuestionIndex]
        guard let previousQuestionIndex = earlierTurns.lastIndex(where: { $0.speaker == .interviewer }) else {
            return LiveInterviewGuidanceSnapshot(
                checklistItems: checklist,
                recovery: nil,
                answerCoverage: answerCoverage,
                clarification: clarification,
                delivery: delivery
            )
        }

        let answerStart = history.index(after: previousQuestionIndex)
        let priorCandidateAnswer = history[answerStart..<currentQuestionIndex]
            .filter { $0.speaker == .candidate }
            .map(\.text)
            .joined(separator: " ")
        let suggestion = MeetingFlowCore.classifyFollowUpRecovery(
            previousQuestion: history[previousQuestionIndex].text,
            candidateAnswer: priorCandidateAnswer,
            currentQuestion: currentQuestion.text
        )

        return LiveInterviewGuidanceSnapshot(
            checklistItems: checklist,
            recovery: suggestion.mode == .freshQuestion ? nil : suggestion,
            answerCoverage: answerCoverage,
            clarification: clarification,
            delivery: delivery
        )
    }
}

/// Publishes the live snapshot for SwiftUI while keeping the derivation testable.
@MainActor
public final class LiveInterviewGuidanceService: ObservableObject {
    public static let shared = LiveInterviewGuidanceService()

    @Published public private(set) var snapshot: LiveInterviewGuidanceSnapshot

    public var checklistItems: [QuestionChecklistItem] { snapshot.checklistItems }
    public var recovery: FollowUpRecoverySuggestion? { snapshot.recovery }
    public var answerCoverage: AnswerCoverageState? { snapshot.answerCoverage }
    public var clarification: ClarificationGuidance? { snapshot.clarification }
    public var delivery: AnswerDeliveryGuidance? { snapshot.delivery }

    private var historySubscription: AnyCancellable?

    private init() {
        let contextManager = ConversationContextManager.shared
        let sttService = STTService.shared
        snapshot = LiveInterviewGuidanceEngine.snapshot(
            for: contextManager.history,
            candidateDraft: sttService.partialTranscript
        )
        historySubscription = Publishers.CombineLatest(
            contextManager.$history,
            sttService.$partialTranscript
        )
            .map { history, draft in
                LiveInterviewGuidanceEngine.snapshot(for: history, candidateDraft: draft)
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snapshot in
                self?.snapshot = snapshot
            }
    }
}
