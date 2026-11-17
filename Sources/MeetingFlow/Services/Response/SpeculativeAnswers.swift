import Foundation
import MeetingFlowCore

/// The early answer. While the other person is still finishing a question, one bet may be
/// placed: answer on the cheaper model now, and keep the result in case the finished question
/// means the same thing. A hit saves 1–3 seconds of perceived latency; a miss costs one
/// background request.
///
/// At most one bet is placed per unfinished question, and the end of the question always ends it,
/// including while its request is still out. Otherwise the live answer and its obsolete
/// speculative sibling would be billed concurrently.
@MainActor
final class SpeculativeAnswers {
    /// What the bet needs from the manager that owns it.
    struct Environment {
        var decisionContext: @MainActor () -> LiveTurnDecisionContext
        var systemInstruction: @MainActor () -> String
        var prompt: @MainActor (ConversationTurn) -> String
        var evidenceKey: @MainActor (String) -> String = { _ in "" }
        var decidePartial: @MainActor (String, TurnIntentAnalysis, LiveTurnDecisionContext) async throws -> LiveTurnDecision = {
            try await LiveTurnDecisionClient.shared.decide(text: $0, phase: .partial, analysis: $1, context: $2)
        }
        var allowsSpeculation: @MainActor () async -> Bool = { await PerformanceProfiler.shared.shouldAllowSpeculation }
    }

    private let transport: any AnswerTransport
    private let environment: Environment

    private var eligibilityTask: Task<Void, Never>?
    private var generationTask: Task<Void, Never>?
    private var generationID: UUID?
    private var partialText: String?
    private var answer: String?
    private var policyKey: String?
    private var preparedContext: LiveTurnDecisionContext?
    private var preparedEvidenceKey: String?
    private var preparedSystemInstruction: String?
    /// A new ambiguous partial must add meaningful speech before it is classified again, so
    /// every interim recognition revision does not become a paid router request.
    private var lastDecisionWordCount = 0
    private var semanticEligibilitySpent = false

    init(transport: any AnswerTransport, environment: Environment) {
        self.transport = transport
        self.environment = environment
    }

    /// An answer is ready to reuse.
    var hasReadyAnswer: Bool { answer != nil }

    // MARK: - Placing the bet

    /// Looks at a partial transcript of the other person and, if it is a question worth
    /// answering early, places the bet.
    func consider(partial text: String, isGenerating: Bool, isOnline: Bool) {
        guard generationID == nil else { return }
        guard ReplyModePolicy.allowsSpeculation(ReplyMode.current), !isGenerating, isOnline else { return }
        let wordCount = SpokenWordCount.count(text)
        guard wordCount >= AppConfig.speculativeMinWords else { return }

        let analysis = QuestionClassifier.shared.analyze(text)
        let local = LiveTurnRoutingPolicy.localDecision(
            text: text, phase: .partial, analysis: analysis, context: environment.decisionContext())
        guard shouldDecide(local: local, wordCount: wordCount) else { return }

        // This is only an eligibility check. It must never replace the handle to an
        // in-flight billable request.
        eligibilityTask?.cancel()
        eligibilityTask = Task { [weak self] in
            guard let self else { return }
            guard await self.isSpeculationWorthIt() else { return }
            guard let decision = await self.decision(for: text, analysis: analysis, local: local),
                  !Task.isCancelled, decision.route == .answer else { return }
            self.placeBet(on: text, decision: decision)
        }
    }

    /// Partial transcripts arrive one word at a time. A local verdict settles it; otherwise
    /// four new words is enough context to justify another semantic decision.
    private func shouldDecide(local: LiveTurnDecision?, wordCount: Int) -> Bool {
        if let local { return local.route == .answer }
        guard !semanticEligibilitySpent else { return false }
        guard wordCount >= lastDecisionWordCount + 4 else { return false }
        lastDecisionWordCount = wordCount
        semanticEligibilitySpent = true
        return true
    }

    private func isSpeculationWorthIt() async -> Bool {
        let allowed = await environment.allowsSpeculation()
        if !Task.isCancelled, !allowed { AppLogger.ai.debug("Speculative generation skipped: hit rate below threshold") }
        return !Task.isCancelled && allowed
    }

    /// The verdict on a partial: the local one, else the router's. `nil` when cancelled.
    private func decision(for text: String, analysis: TurnIntentAnalysis, local: LiveTurnDecision?) async -> LiveTurnDecision? {
        if let local { return local }
        do {
            let remote = try await environment.decidePartial(text, analysis, environment.decisionContext())
            return LiveTurnRoutingPolicy.accepted(remote, phase: .partial, originalAnalysis: analysis)
        } catch is CancellationError {
            return nil
        } catch {
            // A classifier outage must never invent an answer for a fragment. The completed
            // turn still gets its normal path.
            return LiveTurnRoutingPolicy.fallback(phase: .partial, analysis: analysis)
        }
    }

    private func placeBet(on text: String, decision: LiveTurnDecision) {
        // Cancellation may arrive after a server has accepted a request. Keep one speculation
        // per unfinished turn rather than replacing it for every recognition revision.
        guard generationID == nil else { return }
        partialText = text
        answer = nil
        policyKey = nil
        preparedContext = environment.decisionContext()
        preparedEvidenceKey = environment.evidenceKey(text)
        preparedSystemInstruction = environment.systemInstruction()
        let id = UUID()
        generationID = id

        generationTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.generationID == id { self.generationTask = nil } }
            await self.generate(for: text, category: decision.category ?? .unknown, id: id)
        }
    }

    private func generate(for text: String, category: QuestionCategory, id: UUID) async {
        let profile = ProfileManager.shared.activeProfile
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: text,
            confidence: 0.6,
            detectedLanguage: SpokenLanguageDetector.detect(text, fallback: profile.interviewLanguage),
            questionCategory: category,
            utteranceIntent: .question
        )
        // The same per-turn policy the final generation resolves.
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
        // A short speculative response cannot reliably finish a runnable implementation.
        guard !policy.requiresCode else { return }
        policyKey = policy.cacheVariantKey

        do {
            guard contextStillMatches(text) else { return }
            guard SubscriptionService.shared.canStartBillableRequest else { return }
            let response = try await transport.generate(
                prompt: environment.prompt(turn),
                systemInstruction: environment.systemInstruction(),
                model: AppConfig.fallbackAIModel, // cheaper model for a bet
                temperature: ResponseManager.temperatureForMeetingType(profile.meetingType),
                maxOutputTokens: min(policy.maxOutputTokens, 320),
                // The first thing that should stop when the account is under rate pressure.
                priority: .background
            ).text
            guard !Task.isCancelled, generationID == id else { return }
            answer = response
            AppLogger.ai.info("Speculative response ready (\(response.count) chars)")
        } catch {
            // Cancelled by the final turn, or failed: non-critical, a fresh answer follows.
        }
    }

    // MARK: - Cashing it in

    /// The answer, if the finished question is the one it was written for. Either way the bet
    /// is over: a miss is spent too, and an answer still being written is abandoned.
    func consume(for finalText: String, policy: AdaptiveResponsePolicy) -> String? {
        defer { discard() }
        guard let partialText, let answer else { return nil }

        let similarity = MeetingFlowCore.jaccardWordSimilarity(a: partialText, b: finalText)
        let isHit = contextStillMatches(finalText)
            && similarity >= AppConfig.speculativeSimilarityThreshold
            && !MeetingFlowCore.questionsDifferInMeaning(a: partialText, b: finalText)
            && ResponseManager.canReuseSpeculativeResponse(answer, generatedPolicyKey: policyKey, finalPolicy: policy)

        Task { await PerformanceProfiler.shared.recordSpeculativeResult(hit: isHit) }

        let similarityText = String(format: "%.2f", similarity)
        AppLogger.ai.info("Speculative response \(isHit ? "reused" : "discarded") (similarity=\(similarityText))")
        return isHit ? answer : nil
    }

    private func contextStillMatches(_ finalText: String) -> Bool {
        let key = environment.evidenceKey(finalText)
        guard preparedEvidenceKey == key,
              preparedSystemInstruction == environment.systemInstruction() else { return false }
        if !key.isEmpty { return true }
        var current = environment.decisionContext()
        // The newly committed version of the question is not new supporting
        // evidence. Compare the context used before it, including older evidence.
        if current.recentTurns.last?.speaker == "other", current.recentTurns.last?.text == finalText {
            current = LiveTurnDecisionContext(recentTurns: Array(current.recentTurns.dropLast()),
                meetingType: current.meetingType, userName: current.userName, lastAnswered: current.lastAnswered,
                supportingContext: current.supportingContext)
        }
        return current == preparedContext && preparedEvidenceKey == environment.evidenceKey(finalText)
    }

    /// Forget the bet and stop anything out for it.
    func discard() {
        stopEligibilityCheck()
        generationID = nil
        generationTask?.cancel()
        generationTask = nil
        partialText = nil
        answer = nil
        policyKey = nil
        preparedContext = nil
        preparedEvidenceKey = nil
    }

    /// Final speech supersedes a partial still being classified; a finished answer stays
    /// eligible for reuse.
    func stopEligibilityCheck() {
        eligibilityTask?.cancel()
        eligibilityTask = nil
        lastDecisionWordCount = 0
        semanticEligibilitySpent = false
    }
}
