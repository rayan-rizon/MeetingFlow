import Foundation
import MeetingFlowCore

/// One answer's identity, evidence and quality retry through its final verdict.
/// Transport and presentation are adapters; neither owns these ordering rules.
/// Delivery keeps the identity alive for a validated replacement. Supersession,
/// stop and session reset retire it before cancellation can finish asynchronously.
@MainActor
final class AnswerLifecycle {
    struct Evidence {
        let contextKey: String
        let isCurrent: () -> Bool
    }

    struct CacheCandidate {
        let confidence: Float
        let timedOut: Bool
        let reusable: Bool
    }

    struct RefinedAnswer {
        let text: String
        let confidence: Float
    }

    private var active: UUID?
    private var evidence: Evidence?
    private var retrySpent = false

    func begin(_ id: UUID, evidence: Evidence? = nil) {
        active = id
        self.evidence = evidence
        retrySpent = false
    }

    func invalidate() {
        active = nil
        evidence = nil
    }

    var currentID: UUID? { active }
    var evidenceIsCurrent: Bool { evidence?.isCurrent() ?? true }
    func owns(_ id: UUID) -> Bool { active == id }
    func isCurrent(_ id: UUID) -> Bool { owns(id) && evidenceIsCurrent }

    @discardableResult
    func refresh(_ id: UUID, evidence: Evidence) -> Bool {
        guard isCurrent(id) else { return false }
        self.evidence = evidence
        return true
    }

    func contextKey(for id: UUID) -> String? {
        guard isCurrent(id) else { return nil }
        return evidence?.contextKey ?? ""
    }

    func canCache(_ id: UUID, candidate: CacheCandidate) -> Bool {
        guard candidate.reusable, !candidate.timedOut else { return false }
        return isCurrent(id) && candidate.confidence >= 0.60
    }

    private func canRetry(_ id: UUID) -> Bool { isCurrent(id) && !retrySpent }

    func retry(_ id: UUID, request: @MainActor () async -> String?) async -> String? {
        guard canRetry(id) else { return nil }
        retrySpent = true
        let text = await request()
        return isCurrent(id) ? text : nil
    }

    func recover(
        _ id: UUID, state: StreamTextState, policy: AdaptiveResponsePolicy,
        regenerate: @escaping @MainActor () async throws -> String?,
        requestRetry: @escaping @MainActor () async -> String?
    ) async throws -> StreamTextState? {
        guard isCurrent(id) else { return nil }
        let recovery = StreamRecovery(policy: policy, regenerate: {
            try Task.checkCancellation()
            guard self.isCurrent(id) else { throw CancellationError() }
            let text = try await regenerate()
            guard self.isCurrent(id) else { throw CancellationError() }
            return text
        }, qualityRetry: { await self.retry(id, request: requestRetry) })
        guard case .ready(let recovered) = try await recovery.recover(state), isCurrent(id) else { return nil }
        return recovered
    }

    /// macOS's existing shared-core plan → budgeted retry → final verdict.
    func refine(
        _ id: UUID,
        answer: RefinementAnswer,
        turn: RefinementTurn,
        assess: @MainActor (String) -> RefinementAnswer,
        requestRetry: @MainActor (QualityRetryFlags) async -> String?
    ) async -> RefinedAnswer? {
        guard isCurrent(id) else { return nil }
        var text = cleaned(answer)
        var cleanedAnswer = answer
        cleanedAnswer.text = text
        switch MeetingFlowCore.planRefinement(answer: cleanedAnswer, turn: turn, canRetry: canRetry(id)) {
        case .withhold:
            return nil
        case .proceed:
            break
        case .retry(let gate, let flags):
            let retried = await retry(id) { await requestRetry(flags) }
            guard isCurrent(id) else { return nil }
            let outcome = MeetingFlowCore.resolveRefinementRetry(
                gate: gate, original: text,
                retried: retried.map { RefinementRetry(text: $0, hasProfileFactConflict: assess($0).hasProfileFactConflict) },
                turn: turn)
            switch outcome {
            case .withhold: return nil
            case .keepOriginal: break
            case .useRetried(let replacement): text = replacement
            }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isCurrent(id), case .deliver = MeetingFlowCore.refinementVerdict(answer: assess(text), turn: turn) else { return nil }
        let confidence: Float = MeetingFlowCore.qualityRequiresReplacement(score: answer.quality)
            ? 0.65 : MeetingFlowCore.qualityAdjustedConfidence(score: answer.quality)
        return RefinedAnswer(text: text, confidence: confidence)
    }

    private func cleaned(_ answer: RefinementAnswer) -> String {
        guard answer.quality.fillerPenalty > 0 || answer.quality.placeholderPenalty > 0 else { return answer.text }
        let text = MeetingFlowCore.qualityAutoFix(responseText: answer.text)
        return text.isEmpty ? answer.text : text
    }
}
