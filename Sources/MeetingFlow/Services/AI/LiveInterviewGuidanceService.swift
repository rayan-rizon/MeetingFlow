import Combine
import Foundation
import MeetingFlowCore

/// A deterministic snapshot derived from the transcript already held by the app.
/// No provider request or additional credit is required.
public struct LiveInterviewGuidanceSnapshot: Equatable {
    public let checklistItems: [QuestionChecklistItem]
    public let recovery: FollowUpRecoverySuggestion?

    public static let empty = LiveInterviewGuidanceSnapshot(
        checklistItems: [],
        recovery: nil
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

        let earlierTurns = history[..<currentQuestionIndex]
        guard let previousQuestionIndex = earlierTurns.lastIndex(where: { $0.speaker == .interviewer }) else {
            return LiveInterviewGuidanceSnapshot(checklistItems: checklist, recovery: nil)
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
            recovery: suggestion.mode == .freshQuestion ? nil : suggestion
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
