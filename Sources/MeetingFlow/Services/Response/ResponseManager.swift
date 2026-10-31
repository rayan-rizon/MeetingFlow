import Combine
import Foundation
import MeetingFlowCore   // Shared Rust core (UniFFI) — figure grounding

enum ResponseTransientRecoveryPolicy {
    static let nonStreamingRecoveryAttempts = 2

    static func shouldAttemptNonStreamingFallback(for error: AppError) -> Bool {
        if case .modelOverloaded = error { return true }
        return false
    }
}

// MARK: - ResponseManager

/// Orchestrates the full response pipeline:
/// 1. Check `ResponseCache` for an instant cached response
/// 2. Request live streaming through the `AnswerTransport` (the proxy, in the app)
/// 3. Cache validated model output for future sessions
/// 4. Generate 1–2 alternative responses on demand or for high-value questions
@MainActor
public final class ResponseManager: ObservableObject {

    // MARK: - Published State

    @Published public private(set) var currentResponse: AIResponse?
    @Published public private(set) var streamingText: String = ""
    @Published public private(set) var streamingQuestionText: String?
    @Published public private(set) var isGenerating: Bool = false
    @Published public private(set) var responseHistory: [AIResponse] = []
    @Published public private(set) var sessionCost: Double = 0.0
    @Published public private(set) var isOnline: Bool = true
    @Published public private(set) var questionsAnswered: Int = 0
    @Published public private(set) var primaryRequestsThisSession: Int = 0
    /// User-facing error message for display in the overlay error banner (non-fatal errors).
    @Published public private(set) var lastErrorMessage: String?
    /// A failed request has no safe substitute answer. Keep an explicit retry path
    /// instead of presenting locally invented text as an AI result.
    @Published public private(set) var canRetryLastResponse = false
    /// The alternative answers beside the one on screen. Its state is republished through this
    /// manager, so views keep observing a single object.
    private let carousel = AlternativesCarousel()
    public var alternatives: [AIResponse] { carousel.alternatives }
    public var isGeneratingAlternatives: Bool { carousel.isGenerating }
    public var alternativeRequestsThisSession: Int { carousel.requestsThisSession }
    public var alternativeErrorMessage: String? { carousel.errorMessage }
    /// Which stop the carousel is on (0 = primary).
    public var selectedAlternativeIndex: Int { carousel.selectedIndex }
    /// Tracks whether an intent-based interaction bubble response is being generated.
    @Published public private(set) var isGeneratingIntent: Bool = false
    @Published public private(set) var skippedReplyNotice: String?

    /// Convenience accessor for the first alternative response.
    public var alternativeResponse: AIResponse? { alternatives.first }
    public var latestPrimaryResponse: AIResponse? { responseHistory.last }
    /// Never present an older answer as the active answer after the current
    /// request fails. The old answer remains available in the compact history
    /// list, while the error banner accurately describes the active request.
    public var displayedResponse: AIResponse? {
        if let currentResponse { return currentResponse }
        guard lastErrorMessage == nil else { return nil }
        return latestPrimaryResponse
    }

    /// Dismiss the error banner.
    public func dismissError() { lastErrorMessage = nil }

    // MARK: - Singleton

    public static let shared = ResponseManager()
    /// `transport` is how answers reach the model; tests pass a scripted one.
    init(transport: any AnswerTransport = LiveAnswerTransport()) {
        self.transport = transport
        carousel.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    // MARK: - Private

    private var isSetup = false

    // All singletons are lazy so no heavy init happens before they're needed.
    private lazy var context   = ConversationContextManager.shared
    private lazy var cache     = ResponseCache.shared
    private let transport: any AnswerTransport
    private var cancellables   = Set<AnyCancellable>()
    private var generationTask: Task<Void, Never>?

    /// Identifies the generation the UI currently belongs to.
    ///
    /// Cancellation in Swift is cooperative, so a superseded generation keeps
    /// running until its next suspension point and then reports a
    /// `CancellationError` — or a real failure — of its own. Every terminal path
    /// used to act on that unconditionally, so the *previous* turn's cleanup
    /// cleared `isGenerating`, `streamingText` and `streamingQuestionText` (or
    /// posted its error, or delivered its stale answer) over the turn the user
    /// is actually waiting on. Terminal paths now go through
    /// `isActiveGeneration(_:)` and stale ones are dropped silently.
    private var activeGenerationId: UUID?

    /// Quality retries already spent on `activeGenerationId`. See
    /// `qualityRetry(request:flags:)` for why this is a single shared budget.
    private var qualityRetriesUsed = 0

    /// Eligibility checks are cheap and cancellable. Keep their handle separate
    /// from the billable request so new partials cannot lose that handle.
    /// Answers a question early while it is still being finished.
    private lazy var speculation = SpeculativeAnswers(
        transport: transport,
        environment: .init(
            decisionContext: { [weak self] in self?.decisionContext(before: nil) ?? .empty },
            systemInstruction: { [weak self] in self?.context.buildSystemInstruction() ?? "" },
            prompt: { [weak self] turn in self?.context.buildPrompt(for: turn) ?? turn.text }
        )
    )
    private var clearStreamingTask: Task<Void, Never>?
    /// Latency trace only: when the last interviewer turn reached this manager.
    private var lastTurnCommittedAt: Date?
    /// A committed question whose answer is waiting for the speaker to finish.
    private var heldTurnID: UUID?
    public private(set) var inputTokensThisSession  = 0
    public private(set) var outputTokensThisSession = 0
    private var latestInterviewerTurn: ConversationTurn?
    private var lastFailedTurn: ConversationTurn?

    private struct AnswerGenerationRequest {
        let turn: ConversationTurn
        let responseId: UUID
        let start: Date
        let profile: UserProfile
        let policy: AdaptiveResponsePolicy
        let prompt: String
        let systemInstruction: String
        let model: AIModel
        let temperature: Double
        let liveTokenBudget: Int
    }

    private struct StreamTextState {
        var fullText: String
        var finishedCleanly: Bool
        var streamTimedOut: Bool
        var streamDegenerate: Bool
        /// Metrics reported by this stream's own terminal event.
        var usage: AITokenUsage?
        var ttftMs: Int?
    }

    private enum StreamRecoveryOutcome {
        case ready(StreamTextState)
        case needsTemplateFallback
    }

    private struct ResponsePostProcessingResult {
        let text: String
        let confidence: Float
    }

    private struct StreamUsageMetrics {
        let latencyMs: Int
        let inputTokens: Int
        let outputTokens: Int
    }

    // MARK: - Setup

    public func setupOnce() {
        guard !isSetup else { return }
        isSetup = true
        subscribeToTranscriptions()
        subscribeToPartialTranscriptions()
        monitorNetworkStatus()
    }

    private func subscribeToTranscriptions() {
        EventBus.shared.subscribeToTranscriptions { [weak self] turn in
            guard let self else { return }

            let updateHistory: @MainActor () -> Void = {
                if turn.speaker == .interviewer {
                    self.lastTurnCommittedAt = Date()
                    AppLogger.ai.info("⏱ turn committed (\(turn.text.count, privacy: .public) chars)")
                }
                // A fragment that continues the previous turn is answered as
                // the whole utterance, replacing the answer to its first half.
                let stored = self.context.addTurn(turn)
                // A repeat of the speaker's last line was dropped: its answer
                // is already on screen.
                guard self.context.history.contains(where: { $0.id == stored.id }) else { return }
                Task {
                    await PrefetchManager.shared.invalidateCurrentSuggestions()
                    // generateResponse guards against non-interviewer turns internally;
                    // do NOT cancel or clear the active response when the candidate speaks —
                    // the AI response should remain visible while the candidate is answering.
                    await self.generateResponse(for: stored)
                }
            }

            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    updateHistory()
                }
            } else {
                Task { @MainActor in
                    updateHistory()
                }
            }
        }
        .store(in: &cancellables)
    }

    /// Subscribe to partial transcriptions for speculative response generation.
    /// When a partial transcription looks like a question (8+ words, question pattern),
    /// start generating a response early. If the final transcription is similar enough,
    /// reuse the speculative response to shave 1-3s off perceived latency.
    private func subscribeToPartialTranscriptions() {
        EventBus.shared.subscribe(filter: {
            if case .transcriptionPartial = $0 { return true }
            return false
        }) { [weak self] event in
            guard let self else { return }
            if case .transcriptionPartial(let text, _, let speaker) = event,
               speaker == .interviewer {
                Task { @MainActor in
                    self.handlePartialTranscription(text)
                }
            }
        }
        .store(in: &cancellables)
    }

    private func handlePartialTranscription(_ text: String) {
        // The other person is talking again: a pause has not happened yet.
        if pauseAnswerTask != nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pauseAnswerTask?.cancel()
            pauseAnswerTask = nil
            skippedReplyNotice = nil
        }
        speculation.consider(partial: text, isGenerating: isGenerating, isOnline: isOnline)
    }

    private func monitorNetworkStatus() {
        EventBus.shared.subscribe(filter: {
            if case .networkStatusChanged = $0 { return true }
            return false
        }) { [weak self] event in
            if case .networkStatusChanged(let online) = event {
                Task { @MainActor in
                    self?.isOnline = online
                    if online { self?.retryConnectivityFailureIfRecent() }
                }
            }
        }
        .store(in: &cancellables)

        // The account coming back after an outage is the same moment for an
        // answer that failed only because the plan could not be loaded.
        SubscriptionService.shared.$isAccountUnreachable
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.retryConnectivityFailureIfRecent() }
            .store(in: &cancellables)
    }

    /// When the last answer failed only because the connection (or our
    /// servers) dropped, and the user is plausibly still waiting for it.
    private var connectivityFailureAt: Date?
    static let connectivityRetryWindow: TimeInterval = 30

    /// A question asked seconds before the network came back is still the one
    /// on the table. Older ones are not: the conversation has moved on, and
    /// answering them would spend credits on a reply nobody needs.
    static func shouldAutoRetry(failedAt: Date?, now: Date = Date()) -> Bool {
        guard let failedAt else { return false }
        return now.timeIntervalSince(failedAt) <= connectivityRetryWindow
    }

    private func retryConnectivityFailureIfRecent() {
        guard canRetryLastResponse, lastFailedTurn != nil, !isGenerating,
              Self.shouldAutoRetry(failedAt: connectivityFailureAt) else { return }
        connectivityFailureAt = nil
        AppLogger.ai.info("Connection restored — retrying the answer that failed offline")
        retryLastFailedResponse()
    }

    /// Why a user-initiated action cannot start, or nil when it can. Those
    /// actions used to return silently, which reads as a broken button.
    var userActionBlockReason: String? {
        if !isOnline { return "You're offline. Reconnect, then try again." }
        let subscription = SubscriptionService.shared
        if subscription.isAccountUnreachable { return SubscriptionService.accountUnreachableMessage }
        return nil
    }

    /// Why a screenshot question cannot be sent right now, or nil when it can.
    func imageQuestionBlockReason() -> String? {
        if let reason = userActionBlockReason { return reason }
        let subscription = SubscriptionService.shared
        if !subscription.canUseVision { return "Screenshot questions aren't included in your plan. Upgrade in Settings › Subscription." }
        if !subscription.canStartBillableRequest { return subscription.outOfCreditsMessage }
        if isGenerating || isGeneratingIntent { return "Wait for the current answer to finish, then send again." }
        return nil
    }

    // MARK: - Main Generation Flow

    public func regenerateLastResponse() {
        let subscription = SubscriptionService.shared
        guard let lastTurn = context.history.last(where: { $0.speaker == .interviewer }),
              !isGenerating else { return }
        if let reason = userActionBlockReason {
            lastErrorMessage = reason
            return
        }
        guard subscription.canStartBillableRequest,
              subscription.canRegenerate,
              subscription.canPerformAction("regeneration") else {
            lastErrorMessage = "Regeneration is temporarily unavailable or your monthly AI limit has been reached."
            return
        }
        subscription.recordRegeneration()
        subscription.recordAction("regeneration")
        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: lastTurn, profile: profile)
        latestInterviewerTurn = lastTurn
        carousel.reset()
        if let latestPrimaryResponse {
            currentResponse = latestPrimaryResponse
        }

        // Temporarily remove from cache to ensure fresh hit
        Task {
            await cache.remove(question: lastTurn.text, profile: profile, category: lastTurn.questionCategory, policy: policy)
        }

        let responseId = UUID()
        activeGenerationId = responseId
        qualityRetriesUsed = 0
        clearStreamingTask?.cancel()
        clearStreamingTask = nil
        isGenerating = true
        streamingText = ""
        EventBus.shared.publish(.responseGenerationStarted(responseId: responseId))

        generationTask = Task {
            await executeRegeneration(for: lastTurn, policy: policy, profile: profile, responseId: responseId)
        }
    }

    private func executeRegeneration(
        for lastTurn: ConversationTurn,
        policy: AdaptiveResponsePolicy,
        profile: UserProfile,
        responseId: UUID
    ) async {
        let prompt = context.buildPrompt(for: lastTurn)
        let systemInstruction = context.buildSystemInstruction()
        let start = Date()
        let temperature = Self.temperatureForMeetingType(profile.meetingType)

        do {
            try await performRegenerationAPIRequest(
                lastTurn: lastTurn,
                policy: policy,
                profile: profile,
                prompt: prompt,
                systemInstruction: systemInstruction,
                temperature: temperature,
                start: start,
                responseId: responseId
            )
        } catch {
            await handleGenerationError(error, for: lastTurn, responseId: responseId, start: start, context: "ResponseManager.regenerate")
        }
    }

    private func performRegenerationAPIRequest(
        lastTurn: ConversationTurn,
        policy: AdaptiveResponsePolicy,
        profile: UserProfile,
        prompt: String,
        systemInstruction: String,
        temperature: Double,
        start: Date,
        responseId: UUID
    ) async throws {
        guard SubscriptionService.shared.canStartBillableRequest else {
            throw AppError.planUpgradeRequired(
                message: SubscriptionService.shared.outOfCreditsMessage
            )
        }

        let model = selectedPrimaryModel()
        self.primaryRequestsThisSession += 1
        // Ask for a fresh take — naturally, not with meta-instructions
        let regeneratePrompt = prompt + "\n\n(Give a fresh response to this — approach it from a slightly different angle or emphasis while staying equally strong and genuine.)"
        let regenerateTemperature = min(temperature + 0.08, 1.0)
        let generated = try await transport.generate(
            prompt: regeneratePrompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: regenerateTemperature,
            maxOutputTokens: policy.maxOutputTokens
        )
        guard isActiveGeneration(responseId) else { return }
        let usage = generated.usage

        guard let refined = await validateAndRefineAnswer(
            ResponseOutputSanitizer.sanitize(generated.text),
            request: AnswerGenerationRequest(
                turn: lastTurn,
                responseId: responseId,
                start: start,
                profile: profile,
                policy: policy,
                prompt: regeneratePrompt,
                systemInstruction: systemInstruction,
                model: model,
                temperature: regenerateTemperature,
                liveTokenBudget: policy.maxOutputTokens
            )
        ) else {
            if isActiveGeneration(responseId) {
                presentGenerationFailure(for: lastTurn, message: "The AI returned an incomplete answer. Try again.")
            }
            return
        }

        let response = AIResponse(
            id: responseId,
            text: refined.text,
            questionText: lastTurn.text,
            model: model,
            confidence: refined.confidence,
            questionCategory: lastTurn.questionCategory,
            inputTokens: usage?.promptTokenCount ?? 0,
            outputTokens: usage?.candidatesTokenCount ?? 0,
            latencyMs: Int(Date().timeIntervalSince(start) * 1000)
        )

        await deliver(response: response, streaming: false, turn: lastTurn)
    }

    /// The conversation a routed turn replies to, for the decision model.
    private func decisionContext(before turnID: UUID?, history: [ConversationTurn]? = nil) -> LiveTurnDecisionContext {
        LiveTurnDecisionContext.from(
            history: history ?? context.history,
            before: turnID,
            meetingType: ProfileManager.shared.activeProfile.meetingType,
            userName: STTVocabulary.userFullName
        )
    }

    /// Decide whether a committed interviewer turn gets an answer, a brief
    /// reply, or nothing. Shared by live generation and the debug route probe,
    /// so a probe measures exactly what a meeting does. `nil` = cancelled.
    /// `history` replaces the meeting's own for a probe that scripts the turns before.
    func decideRoute(for turn: ConversationTurn, history: [ConversationTurn]? = nil) async -> (LiveTurnDecision, TurnIntentAnalysis)? {
        // The question's reference-document embedding takes about as long as
        // the decision; started here, it is usually ready when the prompt is built.
        if history == nil { context.prefetchReferenceVector(for: turn) }
        let classified = QuestionClassifier.shared.analyze(turn.text)
        let analysis = TurnIntentAnalysis(
            category: turn.questionCategory == .unknown ? classified.category : turn.questionCategory,
            intent: turn.utteranceIntent == .unknown ? classified.intent : turn.utteranceIntent
        )
        let decision: LiveTurnDecision
        let decisionContext = decisionContext(before: turn.id, history: history)
        if let local = LiveTurnRoutingPolicy.localDecision(
            text: turn.text,
            phase: .final,
            analysis: analysis,
            context: decisionContext
        ) {
            decision = local
        } else {
            do {
                let remote = try await LiveTurnDecisionClient.shared.decide(
                    text: turn.text,
                    phase: .final,
                    analysis: analysis,
                    context: decisionContext
                )
                #if DEBUG
                AppLogger.ai.info("Jev raw \(remote.route.rawValue, privacy: .public) conf=\(remote.confidence, privacy: .public)")
                #endif
                decision = LiveTurnRoutingPolicy.accepted(
                    remote,
                    phase: .final,
                    originalAnalysis: analysis
                )
            } catch is CancellationError {
                return nil
            } catch {
                decision = LiveTurnRoutingPolicy.fallback(phase: .final, analysis: analysis, text: turn.text)
                AppLogger.ai.warning("Jev live-turn decision unavailable (\(error.localizedDescription, privacy: .public)); using safe local fallback")
            }
        }

        return (decision, analysis)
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

    /// "Answer after a pause": seconds of quiet before a skipped turn is answered.
    static var answerPauseSeconds: Double {
        let value = UserDefaults.standard.double(forKey: ReplyMode.pauseSecondsKey)
        return ReplyMode.pauseChoices.contains(value) ? value : 3
    }

    private var pauseAnswerTask: Task<Void, Never>?

    private func schedulePauseAnswer(for skipped: ConversationTurn, after seconds: Double) {
        pauseAnswerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            let stt = STTService.shared
            let speaking = stt.isSpeakerSpeechActive || stt.isSpeechDetected
                || !stt.speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !stt.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let latest = self.context.history.last(where: { $0.speaker != .ai })
            guard ReplyModePolicy.pauseAnswerStillValid(
                    skippedID: skipped.id, skippedText: skipped.text,
                    latest: latest.map { ($0.id, $0.text, $0.speaker) },
                    someoneSpeaking: speaking, isGenerating: self.isGenerating || self.isGeneratingIntent),
                  let latest, self.isOnline,
                  SubscriptionService.shared.canStartBillableRequest else {
                self.skippedReplyNotice = nil
                return
            }
            self.pauseAnswerTask = nil
            self.skippedReplyNotice = nil
            AppLogger.ai.info("Answering a skipped turn after \(seconds, privacy: .public)s of quiet")
            await self.generateResponse(for: latest, explicitlyRequested: true)
        }
    }

    /// A question about an area of the screen the user selected (composer ›
    /// Select area). With no typed question, the area itself is the question.
    /// Returns whether the question was sent. The caller keeps its screenshots
    /// when it was not, so nothing the user captured is lost to a busy moment.
    @discardableResult
    public func askAboutImage(_ question: String, imageBase64: String, imageCount: Int = 1) -> Bool {
        guard isOnline, !isGenerating, !isGeneratingIntent,
              SubscriptionService.shared.canUseVision,
              SubscriptionService.shared.canStartBillableRequest else { return false }
        let typed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let wording = ResponsePrompts.imageQuestion(typed: typed, imageCount: imageCount)
        let responseId = UUID()
        let turn = ConversationTurn(speaker: .interviewer, text: wording.asked, confidence: 1,
                                    utteranceIntent: .question, transcriptSource: .microphone)
        beginImageQuestion(turn: turn, shownQuestion: wording.shown, responseId: responseId)

        let systemInstruction = context.buildSystemInstruction() + "\n\n" + ResponsePrompts.screenshotInstruction
        let prompt = ResponsePrompts.imageQuestionPrompt(asked: wording.asked, imageCount: imageCount, recent: ResponsePrompts.recentConversation(context.history, turns: 8, characters: 600))
        let meteredRequest = SubscriptionService.shared.beginMeteredAIRequest()
        generationTask = Task { [weak self] in
            defer { SubscriptionService.shared.finishMeteredAIRequest(meteredRequest) }
            await self?.answerImageQuestion(
                prompt: prompt, imageBase64: imageBase64, systemInstruction: systemInstruction,
                turn: turn, shownQuestion: wording.shown, responseId: responseId)
        }
        return true
    }

    private func beginImageQuestion(turn: ConversationTurn, shownQuestion: String, responseId: UUID) {
        pauseAnswerTask?.cancel()
        pauseAnswerTask = nil
        skippedReplyNotice = nil
        generationTask?.cancel()
        clearStreamingTask?.cancel()
        clearStreamingTask = nil

        activeGenerationId = responseId
        latestInterviewerTurn = turn
        lastFailedTurn = nil
        canRetryLastResponse = false
        lastErrorMessage = nil
        isGenerating = true
        streamingText = ""
        streamingQuestionText = shownQuestion
        currentResponse = nil
        carousel.reset()
        EventBus.shared.publish(.responseGenerationStarted(responseId: responseId))
    }

    private func answerImageQuestion(
        prompt: String, imageBase64: String, systemInstruction: String,
        turn: ConversationTurn, shownQuestion: String, responseId: UUID
    ) async {
        let start = Date()
        do {
            let text = try await transport.generateWithImage(
                prompt: prompt, imageBase64: imageBase64, systemInstruction: systemInstruction,
                temperature: 0.3, maxOutputTokens: 900)
            let response = AIResponse(id: responseId, text: text, questionText: shownQuestion,
                                      model: AppConfig.primaryAIModel, confidence: 0.85,
                                      latencyMs: Int(Date().timeIntervalSince(start) * 1000))
            _ = await deliver(response: response, streaming: false, turn: turn,
                              allowsBriefAnswer: true, focusedTask: true)
        } catch is CancellationError {
        } catch {
            guard isActiveGeneration(responseId) else { return }
            presentGenerationFailure(for: turn, message: ErrorPresentation.message(
                for: error, fallback: "Couldn't read that area. Select it again and retry."))
            // Retrying would resend the question without the image.
            lastFailedTurn = nil
            canRetryLastResponse = false
        }
    }


    /// ⌥⌘↩ and the overlay's Answer now: answer what the other person last said.
    public func answerLatestSpeech() {
        guard let turn = Self.latestTurnToAnswer(in: context.history) else {
            skippedReplyNotice = Self.nothingToAnswerNotice
            return
        }
        // Pressing it again, or holding the key, used to re-answer the same line and
        // bill a request each time. One line gets one answer; the next thing the
        // other person says gets the next. A failed answer is not an answer, so
        // Answer now (like Retry) still tries it again.
        if hasAnswered(turn) {
            skippedReplyNotice = Self.alreadyAnsweredNotice
            return
        }
        skippedReplyNotice = nil
        requestReply(for: turn)
    }

    static let nothingToAnswerNotice = "Nothing to answer yet. Answer now answers what the other person says."
    static let alreadyAnsweredNotice = "Already answered. Waiting for them."

    /// Whether `turn` already has its answer on screen: it is the line the
    /// active answer was generated for, and that generation did not fail.
    func hasAnswered(_ turn: ConversationTurn) -> Bool {
        latestInterviewerTurn?.id == turn.id
            && lastFailedTurn == nil
            && lastErrorMessage == nil
            && displayedResponse != nil
    }

    /// What Answer now answers: the other person's latest line, only.
    /// Your own speech is never answered: it came after their question
    /// ("Sure, let me think…"), or there was no question at all, and the
    /// answer to yourself failed the answer checks and vanished with
    /// "No answer was generated".
    nonisolated static func latestTurnToAnswer(in history: [ConversationTurn]) -> ConversationTurn? {
        history.last(where: { $0.speaker == .interviewer })
    }

    public var canAnswerLatestSpeech: Bool {
        guard let turn = Self.latestTurnToAnswer(in: context.history) else { return false }
        return !hasAnswered(turn) && !isGenerating && !isGeneratingIntent
            && SubscriptionService.shared.canStartBillableRequest
    }

    /// The line a reply was just asked for, until its generation has begun. The
    /// generation starts on a later turn of the run loop, so two quick clicks on
    /// a line's sparkle both passed `isGenerating`, each billed a request, and the
    /// second restarted the first: the answer panel blanked and refilled.
    private var pendingReplyTurnID: UUID?

    /// Whether `turn` already has an answer: the one on screen, or one in the
    /// answer history (the pager). Asking again would add a second answer to the
    /// same line and bill for it; the answer is already there to read.
    private func alreadyHasAnswer(_ turn: ConversationTurn) -> Bool {
        hasAnswered(turn) || responseHistory.contains { $0.questionText == turn.text }
    }

    public func requestReply(for turn: ConversationTurn) {
        if let reason = userActionBlockReason {
            lastErrorMessage = reason
            return
        }
        guard !isGenerating, !isGeneratingIntent, isOnline,
              pendingReplyTurnID == nil,
              context.history.contains(where: { $0.id == turn.id && $0.speaker != .ai }),
              SubscriptionService.shared.canStartBillableRequest else { return }
        if alreadyHasAnswer(turn) {
            ShortcutFeedback.shared.show("Already answered", systemImage: "checkmark.circle")
            return
        }
        guard SubscriptionService.shared.canPerformAction("explicitReply") else { return }
        SubscriptionService.shared.recordAction("explicitReply")
        pendingReplyTurnID = turn.id
        Task {
            await generateResponse(for: turn, explicitlyRequested: true)
            pendingReplyTurnID = nil
        }
    }

    public func generateResponse(for turn: ConversationTurn, explicitlyRequested requested: Bool = false) async {
        // Any new speech, from either side, ends the wait for a pause.
        pauseAnswerTask?.cancel()
        pauseAnswerTask = nil

        let mode = ReplyMode.current
        guard judgesTurns(in: mode, requested: requested) else { return }
        let words = SpokenWordCount.count(turn.text)
        let committedAt = lastTurnCommittedAt ?? Date()
        // "Everything they say" answers without asking the question router.
        let explicitlyRequested = requested || ReplyModePolicy.bypassesRouting(
            mode, speaker: turn.speaker, source: turn.transcriptSource, words: words)

        // Only respond to usable interviewer turns.
        guard let turn = Self.admittedAnswerTurn(turn, explicitlyRequested: explicitlyRequested) else { return }

        // Final speech supersedes any still-running partial classification, but
        // an already-generated speculative answer remains eligible for reuse.
        speculation.stopEligibilityCheck()

        guard let (decision, analysis) = await routeDecision(for: turn, explicitlyRequested: explicitlyRequested) else { return }

        AppLogger.ai.info("Turn routed \(String(describing: decision.route), privacy: .public) by=\(decision.model, privacy: .public) conf=\(decision.confidence, privacy: .public) intent=\(String(describing: analysis.intent), privacy: .public) words=\(SpokenWordCount.count(turn.text), privacy: .public)")
        guard decision.route == .answer || decision.route == .brief else {
            skipAnswer(for: turn, decision: decision, mode: mode, words: words)
            return
        }
        skippedReplyNotice = nil
        // A continuation holds too: "…plan for tomorrow?" joined the first
        // question while "I think you should quit…" was already being spoken.
        if !explicitlyRequested, turn.transcriptSource == .systemAudio,
           await holdWhileSpeakerContinues(turn, committedAt: committedAt) {
            return
        }
        startGeneration(for: LiveTurnRoutingPolicy.routedTurn(turn, decision: decision))
    }

    /// Whether this mode looks at the turn at all. When it does not, a "Not a question" notice
    /// left over from an earlier mode would describe a line it never looked at, so it goes.
    private func judgesTurns(in mode: ReplyMode, requested: Bool) -> Bool {
        if requested || ReplyModePolicy.answersAutomatically(mode) { return true }
        skippedReplyNotice = nil
        return false
    }

    /// Whether this turn is answered, and what it is. `nil` when it should not be answered now:
    /// the router declined to run, or the turn grew while the router was deciding.
    private func routeDecision(
        for turn: ConversationTurn,
        explicitlyRequested: Bool
    ) async -> (LiveTurnDecision, TurnIntentAnalysis)? {
        let continuesAnsweredTurn = !explicitlyRequested && continuesTurnBeingAnswered(turn)
        if continuesAnsweredTurn, heldTurnID == turn.id { heldTurnID = nil }
        if continuesAnsweredTurn || explicitlyRequested {
            let analysis = QuestionClassifier.shared.analyze(turn.text)
            let decision = LiveTurnDecision(route: .answer, confidence: 1, category: analysis.category,
                categoryConfidence: 1, model: continuesAnsweredTurn ? "continuation" : "user-request")
            return (decision, analysis)
        }
        return await routerDecision(for: turn)
    }

    /// A continuation of the turn being answered ("What's your name?" + "And where are you
    /// from?") is still that question. Asking the router again cost 1–6s while the answer to
    /// the first half kept streaming, and it judged the longer text against that half-answer.
    private func continuesTurnBeingAnswered(_ turn: ConversationTurn) -> Bool {
        let grewSinceAnswering = latestInterviewerTurn?.id == turn.id && latestInterviewerTurn?.text != turn.text
        return grewSinceAnswering || heldTurnID == turn.id
    }

    /// The router's verdict, unless the turn grew while it decided: the call for the longer
    /// text decides, and this verdict on half a sentence must not replace that answer or skip it.
    private func routerDecision(for turn: ConversationTurn) async -> (LiveTurnDecision, TurnIntentAnalysis)? {
        guard let result = await decideRoute(for: turn) else { return nil }
        if let stored = context.history.first(where: { $0.id == turn.id }), stored.text != turn.text {
            AppLogger.ai.info("Turn route dropped: turn continued while routing")
            return nil
        }
        return result
    }

    /// A turn that is not answered (narration, an acknowledgement, silence, an unfinished
    /// fragment). The useful answer already on screen is not cleared for it.
    private func skipAnswer(for turn: ConversationTurn, decision: LiveTurnDecision, mode: ReplyMode, words: Int) {
        speculation.discard()
        let pauseSeconds = Self.answerPauseSeconds
        let waitsForPause = ReplyModePolicy.waitsForPause(
            mode, enabled: UserDefaults.standard.bool(forKey: ReplyMode.answerAfterPauseKey),
            speaker: turn.speaker, words: words)
        skippedReplyNotice = ReplyModePolicy.skippedNotice(
            isWaitingForMore: decision.route == .wait,
            pauseSeconds: waitsForPause ? pauseSeconds : nil)
        if waitsForPause { schedulePauseAnswer(for: turn, after: pauseSeconds) }
    }

    private func startGeneration(for routedTurn: ConversationTurn) {
        generationTask?.cancel()
        clearStreamingTask?.cancel()
        clearStreamingTask = nil
        // Do NOT discard the speculation here! Let consume(for:policy:) check it.
        latestInterviewerTurn = routedTurn
        lastFailedTurn = nil
        canRetryLastResponse = false
        lastErrorMessage = nil

        isGenerating = true
        streamingText = ""
        streamingQuestionText = routedTurn.text
        currentResponse = nil // Fix: clear previous response from UI immediately
        carousel.reset()

        let responseId = UUID()
        activeGenerationId = responseId
        qualityRetriesUsed = 0
        EventBus.shared.publish(.responseGenerationStarted(responseId: responseId))

        generationTask = Task {
            await performGeneration(for: routedTurn, responseId: responseId)
        }
    }

    private func performGeneration(for turn: ConversationTurn, responseId: UUID) async {
        let start = Date()
        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: turn, profile: profile)

        do {
            if await tryDeliverFastResponse(for: turn, responseId: responseId, start: start, profile: profile, policy: policy) {
                return
            }
            try await executeLiveStreaming(turn: turn, responseId: responseId, start: start, profile: profile, policy: policy)
        } catch {
            await handleGenerationError(error, for: turn, responseId: responseId, start: start, context: "ResponseManager.generate")
        }
    }

    private func executeLiveStreaming(
        turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        profile: UserProfile,
        policy: AdaptiveResponsePolicy
    ) async throws {
        // 4. Live streaming
        try Task.checkCancellation()
        guard SubscriptionService.shared.canStartBillableRequest else {
            throw AppError.planUpgradeRequired(
                message: SubscriptionService.shared.outOfCreditsMessage
            )
        }
        await streamFromModel(for: turn, responseId: responseId, start: start, profile: profile, policy: policy)
    }

    private func tryDeliverFastResponse(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        profile: UserProfile,
        policy: AdaptiveResponsePolicy
    ) async -> Bool {
        // 1. Cache lookup FIRST (instant — no delay for cached responses)
        if await deliverCachedResponseIfAvailable(
            for: turn,
            responseId: responseId,
            start: start,
            profile: profile,
            policy: policy
        ) {
            return true
        }
        await PerformanceProfiler.shared.recordCacheAccess(hit: false)

        // 2. Speculative response check (generated from partial transcription)
        if await deliverSpeculativeResponseIfAvailable(
            for: turn,
            responseId: responseId,
            start: start,
            profile: profile,
            policy: policy
        ) {
            return true
        }

        // 3. Do not present template prose as an AI answer while offline.
        if !isOnline {
            presentGenerationFailure(
                for: turn,
                message: "You're offline. It retries automatically when you reconnect."
            )
            connectivityFailureAt = Date()
            return true
        }

        return false
    }

    /// Debug-only evaluation switch (`meetingflow://debug/eval?cache=0`): every
    /// question reaches the model, and nothing it answers is cached.
    private static var debugSkipsResponseCache: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "debugSkipResponseCache")
        #else
        false
        #endif
    }

    private func canReuseCachedAnswer(for turn: ConversationTurn) -> Bool {
        !Self.debugSkipsResponseCache && Self.isReusableAnswer(
            question: turn.text,
            language: turn.detectedLanguage,
            hasSharedScreen: !context.screenContext.isEmpty,
            hasReferenceDocuments: ReferenceDocumentStore.shared.library != nil
        )
    }

    /// A cached answer carries no conversation, screen or attached document, so
    /// it is reused only for a question that depends on none of them.
    nonisolated static func isReusableAnswer(
        question: String,
        language: String,
        hasSharedScreen: Bool,
        hasReferenceDocuments: Bool
    ) -> Bool {
        !hasSharedScreen && !hasReferenceDocuments
            && MeetingFlowCore.isSelfContainedQuestion(text: question, language: language)
    }

    private func deliverCachedResponseIfAvailable(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        profile: UserProfile,
        policy: AdaptiveResponsePolicy
    ) async -> Bool {
        guard canReuseCachedAnswer(for: turn) else { return false }
        guard let cached = await cache.get(
            question: turn.text,
            profile: profile,
            category: turn.questionCategory,
            policy: policy
        ) else {
            return false
        }

        await PerformanceProfiler.shared.recordCacheAccess(hit: true)
        let rawCachedText = cached.answer
        guard !Self.needsMoreResponseDepth(rawCachedText, policy: policy),
              !ResponseTextProcessor.isInvalidGeneratedOutput(ResponseText(rawCachedText)),
              let cachedText = finalizedResponseText(
            for: turn,
            profile: profile,
            text: ResponseOutputSanitizer.sanitize(rawCachedText)
        ) else {
            AppLogger.ai.warning("Cache entry withheld because it was not valid model output.")
            return false
        }
        let response = AIResponse(
            id: responseId,
            text: cachedText,
            questionText: turn.text,
            model: AIModel.resolving(storedRawValue: cached.model),
            confidence: cached.confidence,
            questionCategory: QuestionCategory(rawValue: cached.questionCategory) ?? .unknown,
            latencyMs: Int(Date().timeIntervalSince(start) * 1000)
        )
        await deliver(response: response, streaming: false, turn: turn)
        // A cache hit wins the race; do not leave the speculative request or
        // its state alive into the next speaker turn.
        speculation.discard()
        AppLogger.ai.info("Cache HIT — skipped delay & API call")
        return true
    }

    private func deliverSpeculativeResponseIfAvailable(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        profile: UserProfile,
        policy: AdaptiveResponsePolicy
    ) async -> Bool {
        guard let speculative = speculation.consume(for: turn.text, policy: policy) else {
            return false
        }

        guard !ResponseTextProcessor.isInvalidGeneratedOutput(ResponseText(speculative)),
              let speculativeText = finalizedResponseText(
            for: turn,
            profile: profile,
            text: ResponseOutputSanitizer.sanitize(speculative)
        ) else {
            AppLogger.ai.warning("Speculative output withheld because it was not valid model output.")
            return false
        }
        let response = AIResponse(
            id: responseId,
            text: speculativeText,
            questionText: turn.text,
            model: AppConfig.fallbackAIModel,
            confidence: 0.75,
            questionCategory: turn.questionCategory,
            latencyMs: Int(Date().timeIntervalSince(start) * 1000)
        )
        await deliver(response: response, streaming: false, turn: turn)
        AppLogger.ai.info("Speculative HIT — response delivered from partial transcription")
        return true
    }

    // MARK: - Streaming from the Model

    private func streamFromModel(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        profile: UserProfile,
        policy: AdaptiveResponsePolicy
    ) async {
        let systemInstruction = context.buildSystemInstruction()
        await context.awaitReferenceVector(for: turn)
        let prompt = context.buildPrompt(for: turn)
        let temperature = Self.temperatureForMeetingType(profile.meetingType)

        do {
            try failIfDebugStreamFailureRequested()
            try await executeStreamAPIRequest(
                turn: turn,
                responseId: responseId,
                start: start,
                profile: profile,
                policy: policy,
                prompt: prompt,
                systemInstruction: systemInstruction,
                temperature: temperature
            )
        } catch {
            await handleGenerationError(error, for: turn, responseId: responseId, start: start, context: "ResponseManager.stream")
        }
    }

    /// `meetingflow://debug/fail-stream`: the next stream fails as if the model were overloaded.
    private func failIfDebugStreamFailureRequested() throws {
        #if DEBUG
        if debugFailNextStream {
            debugFailNextStream = false
            throw AppError.modelOverloaded
        }
        #endif
    }

    private func executeStreamAPIRequest(
        turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        profile: UserProfile,
        policy: AdaptiveResponsePolicy,
        prompt: String,
        systemInstruction: String,
        temperature: Double
    ) async throws {
        let model = selectedStreamModel(for: turn)
        let liveTokenBudget = ResponseStreamingBudget.liveTokenBudget(
            for: model,
            policy: policy,
            category: turn.questionCategory
        )
        let request = AnswerGenerationRequest(
            turn: turn,
            responseId: responseId,
            start: start,
            profile: profile,
            policy: policy,
            prompt: prompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: temperature,
            liveTokenBudget: liveTokenBudget
        )

        let success = try await tryProcessLiveStream(request: request, turn: turn, responseId: responseId, start: start)
        if !success {
            presentGenerationFailure(
                for: request.turn,
                message: "The AI response ended before a reliable answer was available."
            )
        }
    }

    /// Attempts to process the live stream. Returns false if it should fall back to a template response.
    private func tryProcessLiveStream(
        request: AnswerGenerationRequest,
        turn: ConversationTurn,
        responseId: UUID,
        start: Date
    ) async throws -> Bool {
        let stream = await openModelStream(request: request)
        let consumedState = try await consumeInitialStreamState(from: stream, request: request)
        // A newer question cancels this one, and the client ends a cancelled
        // stream quietly. Without this check that read as a provider cut-off
        // and paid for a recovery request nobody would see.
        try Task.checkCancellation()

        guard let streamState = try await recoverStreamStateOrFallback(consumedState, request: request) else {
            return false
        }

        guard !streamState.fullText.isEmpty else {
            return false
        }

        let metrics = await consumeStreamUsageMetrics(streamState: streamState, request: request)
        guard let processed = await validateAndRefineAnswer(
            streamState.fullText,
            request: request,
            streamTimedOut: streamState.streamTimedOut
        ) else {
            return false
        }

        await deliverCompletedStreamResponse(
            processed,
            streamState: streamState,
            metrics: metrics,
            request: request
        )
        return true
    }

    private func handleGenerationError(
        _ error: Error,
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        context: StaticString
    ) async {
        guard isActiveGeneration(responseId) else {
            AppLogger.ai.debug("Dropping terminal state from superseded generation.")
            return
        }

        if error is CancellationError {
            await MainActor.run {
                self.isGenerating = false
                self.streamingQuestionText = nil
                self.streamingText = ""
            }
        } else if let appError = error as? AppError {
            await handlePrimaryError(appError, for: turn, responseId: responseId, start: start, context: context)
        } else {
            let appError = AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
            await handlePrimaryError(appError, for: turn, responseId: responseId, start: start, context: context)
        }
    }

    private func selectedStreamModel(for turn: ConversationTurn) -> AIModel {
        let useAdaptive = UserDefaults.standard.bool(forKey: "adaptiveModelSelection")
        return useAdaptive ? costOptimizedModel(for: turn) : selectedPrimaryModel()
    }

    private func openModelStream(
        request: AnswerGenerationRequest
    ) async -> AsyncThrowingStream<AIStreamEvent, Error> {
        primaryRequestsThisSession += 1
        return await transport.stream(
            prompt: request.prompt,
            systemInstruction: request.systemInstruction,
            model: request.model,
            temperature: request.temperature,
            maxOutputTokens: request.liveTokenBudget,
            topP: request.policy.topP,
            topK: request.policy.topK,
            useAdaptiveModel: nil
        )
    }

    private func consumeInitialStreamState(
        from stream: AsyncThrowingStream<AIStreamEvent, Error>,
        request: AnswerGenerationRequest
    ) async throws -> StreamTextState {
        let consumedStream = try await ResponseStreamConsumer(
            responseId: request.responseId,
            turn: request.turn,
            policy: request.policy,
            model: request.model,
            isGenerating: { [weak self] in self?.isGenerating == true },
            currentStreamingText: { [weak self] in self?.streamingText ?? "" },
            setStreamingText: { [weak self] text in
                guard let self else { return }
                if self.streamingText.isEmpty, !text.isEmpty, let committed = self.lastTurnCommittedAt {
                    let ms = Int(Date().timeIntervalSince(committed) * 1000)
                    AppLogger.ai.info("⏱ first words visible \(ms, privacy: .public)ms after turn commit")
                }
                self.streamingText = text
            }
        ).consume(stream)

        return StreamTextState(
            fullText: consumedStream.fullText,
            finishedCleanly: consumedStream.finishedCleanly,
            streamTimedOut: consumedStream.streamTimedOut,
            streamDegenerate: consumedStream.streamDegenerate,
            usage: consumedStream.usage,
            ttftMs: consumedStream.ttftMs
        )
    }

    private func recoverStreamStateOrFallback(
        _ streamState: StreamTextState,
        request: AnswerGenerationRequest
    ) async throws -> StreamTextState? {
        switch try await recoverStreamTextIfNeeded(streamState, request: request) {
        case .ready(let state):
            return state
        case .needsTemplateFallback:
            return nil
        }
    }

    private func consumeStreamUsageMetrics(
        streamState: StreamTextState,
        request: AnswerGenerationRequest
    ) async -> StreamUsageMetrics {
        // Read from the stream that produced this answer, not from a shared slot
        // on the client. Prefetch, alternatives and vision run concurrently with
        // a streamed answer, and whichever finished last used to win that slot —
        // so these numbers could belong to a different request entirely, and
        // both the user's billed token count and the latency profile were wrong.
        let usage = streamState.usage
        let ttftMs = streamState.ttftMs
        let latencyMs = Int(Date().timeIntervalSince(request.start) * 1000)
        let inputTokens = usage?.promptTokenCount ??
            Self.estimateTokens(in: request.prompt, languageCode: request.turn.detectedLanguage)
        let outputTokens = usage?.candidatesTokenCount ??
            Self.estimateTokens(in: streamState.fullText, languageCode: request.turn.detectedLanguage)

        inputTokensThisSession += inputTokens
        outputTokensThisSession += outputTokens

        await PerformanceProfiler.shared.recordModelLatency(
            model: request.model,
            e2eMs: Double(latencyMs),
            ttftMs: ttftMs.map(Double.init),
            timedOut: streamState.streamTimedOut || streamState.streamDegenerate
        )

        return StreamUsageMetrics(
            latencyMs: latencyMs,
            inputTokens: inputTokens,
            outputTokens: outputTokens
        )
    }

    private func deliverCompletedStreamResponse(
        _ processed: ResponsePostProcessingResult,
        streamState: StreamTextState,
        metrics: StreamUsageMetrics,
        request: AnswerGenerationRequest
    ) async {
        guard let sanitizedText = finalizedResponseText(
            for: request.turn,
            profile: request.profile,
            text: processed.text
        ) else {
            presentGenerationFailure(
                for: request.turn,
                message: "The AI returned unusable text. Try again."
            )
            return
        }
        let normalizedResponseText = ResponseStreamingPreviewPolicy.normalizedResponseText(
            ResponsePreviewText(rawValue: sanitizedText)
        )
        let response = AIResponse(
            id: request.responseId,
            text: sanitizedText,
            questionText: request.turn.text,
            model: request.model,
            confidence: processed.confidence,
            questionCategory: request.turn.questionCategory,
            inputTokens: metrics.inputTokens,
            outputTokens: metrics.outputTokens,
            latencyMs: metrics.latencyMs
        )

        if shouldCache(confidence: processed.confidence, timedOut: streamState.streamTimedOut, turn: request.turn) {
            await cache.set(
                question: request.turn.text,
                profile: request.profile,
                category: request.turn.questionCategory,
                policy: request.policy,
                answer: normalizedResponseText,
                model: request.model,
                confidence: processed.confidence,
                storedCategory: request.turn.questionCategory
            )
        }

        await deliver(response: response, streaming: false, turn: request.turn)
        await PerformanceProfiler.shared.record(.endToEndLatency, valueMs: Double(metrics.latencyMs))
        await PerformanceProfiler.shared.record(.apiLatency, valueMs: Double(metrics.latencyMs))
        await PerformanceProfiler.shared.record(.responseQuality, valueMs: Double(processed.confidence) * 100)
        await PerformanceProfiler.shared.recordStreamCompletion(clean: !streamState.streamTimedOut)
    }

    /// A complete, confident answer to a question that may be asked again.
    private func shouldCache(confidence: Float, timedOut: Bool, turn: ConversationTurn) -> Bool {
        !timedOut && confidence >= 0.60 && canReuseCachedAnswer(for: turn)
    }

    private func recoverStreamTextIfNeeded(
        _ initialState: StreamTextState,
        request: AnswerGenerationRequest
    ) async throws -> StreamRecoveryOutcome {
        guard let timedOutState = try await recoverTimedOutStreamState(initialState, request: request),
              let degenerateState = await recoverDegenerateStreamState(timedOutState, request: request),
              let completedState = try await recoverUncleanCompletedStreamState(degenerateState, request: request),
              let cutOffState = try await recoverCutOffStreamState(completedState, request: request) else {
            return .needsTemplateFallback
        }

        return .ready(cutOffState)
    }

    private func recoverTimedOutStreamState(
        _ initialState: StreamTextState,
        request: AnswerGenerationRequest
    ) async throws -> StreamTextState? {
        guard initialState.streamTimedOut else { return initialState }

        var state = initialState
        state.fullText = ResponseTextProcessor.truncateToLastCompleteSentence(ResponseText(state.fullText))

        if isStreamTextCutOffAfterTimeout(state.fullText, policy: request.policy) {
            AppLogger.ai.warning("Timed-out stream appears cut off. Attempting non-stream recovery.")
            guard let recovered = try await recoverCutOffStream(request: request) else {
                return nil
            }
            state.fullText = recovered
            state.streamTimedOut = false
        }

        state.finishedCleanly = true
        return state
    }

    private func recoverDegenerateStreamState(
        _ initialState: StreamTextState,
        request: AnswerGenerationRequest
    ) async -> StreamTextState? {
        guard initialState.streamDegenerate else { return initialState }

        switch await recoverDegenerateStream(initialState, request: request) {
        case .ready(let recoveredState):
            return recoveredState
        case .needsTemplateFallback:
            return nil
        }
    }

    private func recoverUncleanCompletedStreamState(
        _ initialState: StreamTextState,
        request: AnswerGenerationRequest
    ) async throws -> StreamTextState? {
        guard shouldRecoverUncleanCompletedStream(initialState) else { return initialState }

        AppLogger.ai.warning("Answer stream ended without terminal marker. Retrying once with non-streaming generation.")
        guard let recovered = try await recoverIncompleteStream(
            prompt: request.prompt,
            systemInstruction: request.systemInstruction,
            model: request.model,
            temperature: request.temperature,
            maxOutputTokens: ResponseStreamingBudget.recoveryTokenBudget(
                model: request.model,
                liveTokenBudget: request.liveTokenBudget,
                policy: request.policy
            )
        ), !recovered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        var state = initialState
        state.fullText = recovered
        return state
    }

    private func recoverCutOffStreamState(
        _ initialState: StreamTextState,
        request: AnswerGenerationRequest
    ) async throws -> StreamTextState? {
        guard ResponseQualityValidator.isLikelyCutOff(
            initialState.fullText,
            minimumWordsForSignal: ResponseStreamingBudget.cutOffSignalThreshold(for: request.policy)
        ) else { return initialState }

        AppLogger.ai.warning("Response appears cut off after stream processing. Retrying once before fallback.")
        guard let recovered = try await recoverCutOffStream(request: request) else {
            return nil
        }

        var state = initialState
        state.fullText = recovered
        state.streamTimedOut = false
        return state
    }

    private func isStreamTextCutOffAfterTimeout(
        _ text: String,
        policy: AdaptiveResponsePolicy
    ) -> Bool {
            !ResponseStreamingPreviewPolicy.hasTerminalEnding(ResponsePreviewText(rawValue: text)) ||
            ResponseQualityValidator.isLikelyCutOff(
                text,
            minimumWordsForSignal: ResponseStreamingBudget.cutOffSignalThreshold(for: policy)
            )
    }

    private func shouldRecoverUncleanCompletedStream(_ state: StreamTextState) -> Bool {
        !state.streamTimedOut &&
            !state.streamDegenerate &&
        !ResponseStreamingPreviewPolicy.shouldAcceptCompletedStream(
            ResponseCompletedStream(fullText: state.fullText, finishedCleanly: state.finishedCleanly)
        )
    }

    private func recoverCutOffStream(request: AnswerGenerationRequest) async throws -> String? {
        let recoveryTokens = ResponseStreamingBudget.recoveryTokenBudget(
            model: request.model,
            liveTokenBudget: request.liveTokenBudget,
            policy: request.policy
        )

        if let recovered = try await recoverIncompleteStream(
            prompt: request.prompt,
            systemInstruction: request.systemInstruction,
            model: request.model,
            temperature: request.temperature,
            maxOutputTokens: recoveryTokens
        ), !ResponseQualityValidator.isLikelyCutOff(recovered, minimumWordsForSignal: 8) {
            return recovered
        }

        if let retried = await qualityRetry(request: request), !ResponseQualityValidator.isLikelyCutOff(retried, minimumWordsForSignal: 8) {
            return retried
        }

        return nil
    }

    private func recoverDegenerateStream(
        _ initialState: StreamTextState,
        request: AnswerGenerationRequest
    ) async -> StreamRecoveryOutcome {
        var state = initialState
        state.fullText = ResponseTextProcessor.truncateToLastCompleteSentence(ResponseText(state.fullText))
        let wordCount = SpokenWordCount.count(state.fullText)

        guard wordCount < 40 else {
            state.finishedCleanly = true
            state.streamTimedOut = true
            AppLogger.ai.info("Degenerate stream: delivering partial (\(wordCount) words)")
            return .ready(state)
        }

        AppLogger.ai.info("Degenerate stream: insufficient content (\(wordCount) words), attempting quality retry")
        guard let retried = await qualityRetry(request: request) else {
            return .needsTemplateFallback
        }

        state.fullText = retried
        state.finishedCleanly = true
        return .ready(state)
    }

    private func validateAndRefineAnswer(
        _ rawText: String,
        request: AnswerGenerationRequest,
        streamTimedOut: Bool = false
    ) async -> ResponsePostProcessingResult? {
        var fullText = rawText
        #if DEBUG
        if let forced = debugForcedAnswer {
            debugForcedAnswer = nil
            fullText = forced
        }
        #endif
        let baseConfidence: Float = streamTimedOut ? 0.70 : 0.85
        var quality = ResponseQualityValidator.validate(
            fullText,
            question: request.turn.text,
            policy: request.policy,
            expectedLanguage: request.turn.expectedAnswerLanguage,
            baseConfidence: baseConfidence
        )

        quality = applySessionCoherencePenalty(to: quality, responseText: fullText)
        quality = applyGroundingPenalty(to: quality, responseText: fullText)

        fullText = autoFixedStreamResponse(fullText, quality: quality)
        let refinement = ResponseRefinement(turn: request.turn, profile: request.profile, policy: request.policy)
        guard let refinedText = await refinement.retryFailingGate(
            fullText,
            quality: quality,
            canRetry: qualityRetriesUsed < Self.maxQualityRetriesPerTurn,
            retry: { flags in await self.qualityRetry(request: request, flags: flags) }
        ), let deliverableText = refinement.deliverableText(refinedText) else {
            return nil
        }
        fullText = deliverableText

        let confidence = quality.requiresReplacement ? Float(0.65) : quality.adjustedConfidence
        return ResponsePostProcessingResult(text: fullText, confidence: confidence)
    }

    private func autoFixedStreamResponse(
        _ text: String,
        quality: ResponseQualityScore
    ) -> String {
        guard quality.fillerPenalty > 0 || quality.placeholderPenalty > 0 else { return text }

        let cleaned = ResponseQualityValidator.autoFix(text)
        return cleaned.isEmpty ? text : cleaned
    }

    /// Charge an answer for quoting figures nobody in the meeting said.
    ///
    /// A wrong number delivered confidently is the worst thing this product can
    /// do, and it is the one failure the shape-based penalties cannot see. The
    /// check is a regex pass over the transcript — no model call, no added cost
    /// — so it runs on every response. It compares by magnitude, so an answer
    /// that writes $184K for $184,000 is not punished for reformatting.
    private func applyGroundingPenalty(
        to quality: ResponseQualityScore,
        responseText: String
    ) -> ResponseQualityScore {
        let penalty = MeetingFlowCore.groundingPenalty(
            responseText: responseText,
            contextText: context.groundingContext
        )
        guard penalty > 0 else { return quality }

        let invented = MeetingFlowCore.ungroundedFigures(
            responseText: responseText,
            contextText: context.groundingContext
        )
        AppLogger.ai.warning("Response quoted ungrounded figures: \(invented.joined(separator: ", "), privacy: .public)")

        // Folded into substance: an answer built on numbers nobody said has not
        // actually said anything about this meeting.
        return ResponseQualityScore(
            baseConfidence: quality.baseConfidence,
            lengthAdherencePenalty: quality.lengthAdherencePenalty,
            fillerPenalty: quality.fillerPenalty,
            placeholderPenalty: quality.placeholderPenalty,
            questionEchoPenalty: quality.questionEchoPenalty,
            substancePenalty: quality.substancePenalty + penalty,
            languageMismatchPenalty: quality.languageMismatchPenalty,
            coherencePenalty: quality.coherencePenalty,
            truncationPenalty: quality.truncationPenalty
        )
    }

    private func applySessionCoherencePenalty(
        to quality: ResponseQualityScore,
        responseText: String
    ) -> ResponseQualityScore {
        let recentResponses = responseHistory.suffix(3).map(\.text)
        let coherencePenalty = ResponseQualityValidator.checkSessionCoherence(
            newResponse: responseText,
            previousResponses: Array(recentResponses)
        )
        guard coherencePenalty > 0 else { return quality }

        return ResponseQualityScore(
            baseConfidence: quality.baseConfidence,
            lengthAdherencePenalty: quality.lengthAdherencePenalty,
            fillerPenalty: quality.fillerPenalty,
            placeholderPenalty: quality.placeholderPenalty,
            questionEchoPenalty: quality.questionEchoPenalty,
            substancePenalty: quality.substancePenalty,
            languageMismatchPenalty: quality.languageMismatchPenalty,
            coherencePenalty: coherencePenalty,
            truncationPenalty: quality.truncationPenalty
        )
    }

    private func recoverIncompleteStream(
        prompt: String,
        systemInstruction: String,
        model: AIModel,
        temperature: Double,
        maxOutputTokens: Int
    ) async throws -> String? {
        AppLogger.ai.info("Issuing recovery request for incomplete streamed response")
        primaryRequestsThisSession += 1
        let recovered = try await transport.generate(
            prompt: prompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens
        ).text

        return recovered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : recovered
    }

    /// The most quality retries one turn may spend, across every validation rule.
    ///
    /// Cut-off recovery, a degenerate stream and every refinement gate reach
    /// `qualityRetry`, and each used to decide independently. They compose: a
    /// single question could chain five or more
    /// blocking, non-streaming round trips before anything reached the screen,
    /// which is both the latency the user sees and their metered credits. One
    /// retry is the useful one; past that the model is failing the question, not
    /// the sampling, and the template fallback is the better answer.
    private static let maxQualityRetriesPerTurn = 1

    /// Lightweight quality retry on the fallback (cheaper) model.
    /// Called when the primary response fails quality validation, before falling back to template.
    /// Returns the retried response text, or nil if the retry also fails.
    ///
    /// Every retry path funnels through here, so the per-turn budget is enforced
    /// in one place. `qualityRetriesUsed` resets when a generation starts.
    private func qualityRetry(
        request: AnswerGenerationRequest,
        flags: QualityRetryFlags = .none
    ) async -> String? {
        guard isActiveGeneration(request.responseId) else {
            AppLogger.ai.debug("Skipping quality retry for a superseded generation.")
            return nil
        }
        guard qualityRetriesUsed < Self.maxQualityRetriesPerTurn else {
            AppLogger.ai.info("Quality retry budget spent for this turn (\(Self.maxQualityRetriesPerTurn)); keeping the current answer.")
            return nil
        }
        qualityRetriesUsed += 1

        return await ResponseQualityRetryCoordinator(
            transport: transport,
            onRequestStarted: { [weak self] in self?.primaryRequestsThisSession += 1 }
        ).retry(
            ResponseQualityRetryRequest(
                prompt: request.prompt,
                systemInstruction: request.systemInstruction,
                turn: request.turn,
                primaryModel: request.model,
                policy: request.policy,
                temperature: request.temperature,
                flags: flags
            )
        )
    }

    private func handlePrimaryError(
        _ error: AppError,
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        context: StaticString
    ) async {
        AppLogger.logError(error, context: String(describing: context), logger: AppLogger.ai)
        if ResponseTransientRecoveryPolicy.shouldAttemptNonStreamingFallback(for: error),
           await recoverWithNonStreamingFallback(
               for: turn,
               responseId: responseId,
               start: start
           ) {
            return
        }

        presentGenerationFailure(for: turn, message: error.userFacingMessage)
        if Self.lostConnection(because: error) { connectivityFailureAt = Date() }
    }

    /// The failure says the device could not reach the service, rather than the service refusing.
    nonisolated static func lostConnection(because error: AppError) -> Bool {
        if error.requiresOfflineFallback { return true }
        if case .planUpgradeRequired(let message) = error { return message == SubscriptionService.accountUnreachableMessage }
        return false
    }

    /// Streaming has already tried the selected model and its streaming backup.
    /// A proxy/provider stream failure can still leave the ordinary generation
    /// endpoint healthy, so make one final bounded request there before showing
    /// an empty answer state.
    private func recoverWithNonStreamingFallback(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date
    ) async -> Bool {
        let model = AppConfig.fallbackAIModel
        guard isActiveGeneration(responseId),
              SubscriptionService.shared.canStartBillableRequest,
              SubscriptionService.shared.isModelAllowed(model)
        else { return false }

        let request = fallbackRequest(for: turn, responseId: responseId, start: start, model: model)
        let attempts = ResponseTransientRecoveryPolicy.nonStreamingRecoveryAttempts

        for attempt in 0..<attempts {
            do {
                primaryRequestsThisSession += 1
                let generated = try await transport.generate(
                    prompt: request.prompt,
                    systemInstruction: request.systemInstruction,
                    model: model,
                    temperature: request.temperature,
                    maxOutputTokens: request.liveTokenBudget
                )
                guard isActiveGeneration(responseId) else { return false }
                return await deliverRecoveredAnswer(generated, request: request)
            } catch let error as AppError where isWorthRetryingRecovery(error, attempt: attempt, of: attempts, responseId: responseId) {
                // A 502 is usually a short upstream saturation window. Avoid
                // presenting failure while that window is clearing, but keep the
                // recovery bounded so the live surface never spins indefinitely.
                AppLogger.ai.warning("Non-streaming recovery overloaded; retrying once after backoff")
                guard (try? await Task.sleep(nanoseconds: 1_500_000_000)) != nil else { return false }
            } catch {
                AppLogger.ai.error("Non-streaming recovery also failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }

        return false
    }

    private func fallbackRequest(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        model: AIModel
    ) -> AnswerGenerationRequest {
        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: turn, profile: profile)
        return AnswerGenerationRequest(
            turn: turn,
            responseId: responseId,
            start: start,
            profile: profile,
            policy: policy,
            prompt: context.buildPrompt(for: turn),
            systemInstruction: context.buildSystemInstruction(),
            model: model,
            temperature: Self.temperatureForMeetingType(profile.meetingType),
            liveTokenBudget: ResponseStreamingBudget.liveTokenBudget(
                for: model,
                policy: policy,
                category: turn.questionCategory
            )
        )
    }

    private func isWorthRetryingRecovery(_ error: AppError, attempt: Int, of attempts: Int, responseId: UUID) -> Bool {
        ResponseTransientRecoveryPolicy.shouldAttemptNonStreamingFallback(for: error)
            && attempt + 1 < attempts
            && isActiveGeneration(responseId)
    }

    /// Counts, checks and delivers the answer a fallback request produced.
    private func deliverRecoveredAnswer(_ generated: AIGenerationResult, request: AnswerGenerationRequest) async -> Bool {
        let usage = generated.usage
        inputTokensThisSession += usage?.promptTokenCount ?? 0
        outputTokensThisSession += usage?.candidatesTokenCount ?? 0
        guard let refined = await validateAndRefineAnswer(
            ResponseOutputSanitizer.sanitize(generated.text),
            request: request
        ) else { return false }
        let response = AIResponse(
            id: request.responseId,
            text: refined.text,
            questionText: request.turn.text,
            model: request.model,
            confidence: refined.confidence,
            questionCategory: request.turn.questionCategory,
            inputTokens: usage?.promptTokenCount ?? 0,
            outputTokens: usage?.candidatesTokenCount ?? 0,
            latencyMs: Int(Date().timeIntervalSince(request.start) * 1_000)
        )
        guard await deliver(response: response, streaming: false, turn: request.turn) else { return false }
        AppLogger.ai.info("Recovered failed stream through bounded non-streaming fallback")
        return true
    }

    // MARK: - Transparent Generation Failure

    /// True while `responseId` is the generation the UI is showing.
    ///
    /// Deliberately *not* cleared when a generation settles: one generation can
    /// deliver more than once (a speculative answer, then the validated one), so
    /// clearing on first delivery would drop the refinement. Every entry point
    /// that starts a generation claims the id, which is what makes the previous
    /// one stale.
    private func isActiveGeneration(_ responseId: UUID) -> Bool {
        activeGenerationId == responseId
    }

    private func presentGenerationFailure(for turn: ConversationTurn, message: String) {
        connectivityFailureAt = nil
        generationTask = nil
        streamingText = ""
        streamingQuestionText = nil
        isGenerating = false
        if isGeneratingIntent, currentResponse != nil {
            presentIntentFailure()
            return
        }
        currentResponse = nil
        lastFailedTurn = turn
        canRetryLastResponse = true
        lastErrorMessage = "No answer was generated. \(message)"
    }

    /// A failed refinement must retain the answer the user was already reading.
    func presentIntentFailure() {
        lastFailedTurn = nil
        canRetryLastResponse = false
        lastErrorMessage = "Couldn't update the answer. Your previous answer is still available. Try the control again."
    }

    /// Esc: stops the answer being written. What has streamed so far stays as the
    /// answer, so a stopped answer can still be read and copied; a stopped refine
    /// leaves the answer it was reshaping as it was. Returns false when nothing
    /// was being written.
    @discardableResult
    public func stopGenerating() -> Bool {
        guard isGenerating || isGeneratingIntent else { return false }
        // Invalidate first: a stream that is mid-delivery checks the id, not the task.
        let stoppedId = activeGenerationId
        activeGenerationId = nil
        generationTask?.cancel()
        generationTask = nil
        pauseAnswerTask?.cancel()
        pauseAnswerTask = nil
        clearStreamingTask?.cancel()
        clearStreamingTask = nil

        let partial = ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
            ResponsePreviewText(rawValue: streamingText)
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        if !isGeneratingIntent, !partial.isEmpty {
            let response = AIResponse(id: stoppedId ?? UUID(), text: partial,
                                      questionText: streamingQuestionText ?? latestInterviewerTurn?.text,
                                      model: AppConfig.primaryAIModel)
            currentResponse = response
            appendResponseToHistory(response)
        }
        isGenerating = false
        isGeneratingIntent = false
        streamingText = ""
        streamingQuestionText = nil
        AppLogger.ai.info("Answer stopped by the user (\(partial.count) characters kept)")
        return true
    }

    public func retryLastFailedResponse() {
        guard let turn = lastFailedTurn, !isGenerating else { return }
        Task { [weak self] in
            await self?.generateResponse(for: turn)
        }
    }

    // MARK: - Response Delivery

    private func finalizedResponseText(for turn: ConversationTurn, profile: UserProfile, text: String, allowsBriefAnswer: Bool = false) -> String? {
        guard !ResponseTextProcessor.isInvalidGeneratedOutput(ResponseText(text)) else {
            return nil
        }
        let context = ResponsePostProcessContext(
            generatedText: text,
            turn: turn,
            profile: profile,
            priorResponse: responseHistory.last?.text
        )
        let finalized = ResponseTextProcessor.finalizeText(context: context)
        let policy = Self.responsePolicy(for: turn, profile: profile)
        // Every caller runs after the depth retry: a complete one-line reply is
        // delivered rather than dropped as "unusable".
        guard Self.isUsableFinalResponse(finalized, turn: turn, profile: profile,
                                        policy: policy,
                                        allowsBriefAnswer: allowsBriefAnswer || MeetingFlowCore.isCompleteShortAnswer(text: finalized)) else { return nil }
        return finalized
    }

    @discardableResult
    private func deliver(response: AIResponse, streaming: Bool, turn: ConversationTurn, allowsBriefAnswer: Bool = false, focusedTask: Bool = false) async -> Bool {
        guard isActiveGeneration(response.id) else {
            AppLogger.ai.debug("Dropping response from superseded generation.")
            return false
        }
        guard let response = await validatedResponseForDelivery(response, turn: turn,
            allowsBriefAnswer: allowsBriefAnswer, focusedTask: focusedTask) else { return false }
        #if DEBUG
        AppLogger.ai.info("DEBUG answer for [\(response.questionText ?? "", privacy: .public)] => \(response.text, privacy: .public)")
        #endif

        // Keep the final preview normalized for the handoff from the live stream.
        let deliveredPreviewText = ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
            ResponsePreviewText(rawValue: response.text)
        )
        streamingText = deliveredPreviewText

        currentResponse = response
        let superseded = focusedTask ? nil : Self.supersededAnswer(
            lastDelivered: lastDelivered, turnID: turn.id, turnText: turn.text)
        if let superseded {
            responseHistory.removeAll { $0.id == superseded }
            context.removeAnswer(id: superseded)
            AppLogger.ai.info("Answer to the continued turn replaced its half-answer")
        }
        appendResponseToHistory(response)
        if !focusedTask { lastDelivered = (turn.id, turn.text, response.id) }
        isGenerating = false
        streamingQuestionText = nil

        // The completed response is already available through currentResponse.
        // Clear the streaming buffer immediately so there is no client-side
        // post-generation delay; SwiftUI batches this into a seamless handoff.
        clearStreamingTask?.cancel()
        clearStreamingTask = nil
        streamingText = ""
        carousel.showPrimary()
        if !focusedTask, superseded == nil { questionsAnswered += 1 }
        updateCostEstimate()

        // Register the AI response in conversation history so follow-up anchor
        // injection can reference the actual previous answer (not a user turn).
        let aiTurn = ConversationTurn(
            id: response.id,
            speaker: .ai,
            text: response.text,
            confidence: response.confidence,
            questionCategory: response.questionCategory,
            utteranceIntent: turn.utteranceIntent
        )
        context.addTurn(aiTurn)

        if !focusedTask { scheduleUsageRefresh() }

        EventBus.shared.publish(.responseComplete(response))
        AppLogger.ai.info("Response delivered: \(response.latencyMs, privacy: .public)ms confidence=\(response.confidence, privacy: .public) template=\(response.isTemplate, privacy: .public)")
        return true
    }

    private func validatedResponseForDelivery(_ response: AIResponse, turn: ConversationTurn, allowsBriefAnswer: Bool, focusedTask: Bool) async -> AIResponse? {
        focusedTask
            ? validatedFocusedResponse(response, turn: turn)
            : await validatedAnswerResponse(response, turn: turn, allowsBriefAnswer: allowsBriefAnswer)
    }

    /// A recap or clarification is intentionally different from an answer to the original
    /// question. Never "repair" it back into that answer.
    private func validatedFocusedResponse(_ response: AIResponse, turn: ConversationTurn) -> AIResponse? {
        guard Self.isUsableFocusedResponse(response.text) else {
            presentGenerationFailure(for: turn, message: "The assistant returned an incomplete result. Try again.")
            return nil
        }
        return response
    }

    private func validatedAnswerResponse(_ delivered: AIResponse, turn: ConversationTurn, allowsBriefAnswer: Bool) async -> AIResponse? {
        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: turn, profile: profile)
        var response = normalizedResponseForDelivery(delivered, turn: turn)
        if !Self.isUsableFinalResponse(response.text, turn: turn, profile: profile, policy: policy, allowsBriefAnswer: allowsBriefAnswer),
           let repaired = await relevanceRetry(for: response, turn: turn, profile: profile, policy: policy) {
            response = normalizedResponseForDelivery(
                response.replacingText(repaired, minimumConfidence: 0.75, model: AppConfig.primaryAIModel), turn: turn)
        }
        guard isActiveGeneration(response.id) else { return nil }
        guard finalizedResponseText(for: turn, profile: profile, text: response.text, allowsBriefAnswer: allowsBriefAnswer) != nil else {
            presentGenerationFailure(for: turn, message: "The AI returned an incomplete answer. Try again.")
            return nil
        }
        return response
    }

    private func relevanceRetry(for response: AIResponse, turn: ConversationTurn, profile: UserProfile, policy: AdaptiveResponsePolicy) async -> String? {
        await qualityRetry(
            request: AnswerGenerationRequest(
                turn: turn, responseId: response.id, start: Date(), profile: profile, policy: policy,
                prompt: context.buildPrompt(for: turn),
                systemInstruction: context.buildSystemInstruction(),
                model: response.model,
                temperature: Self.temperatureForMeetingType(profile.meetingType),
                liveTokenBudget: policy.maxOutputTokens),
            flags: .relevance)
    }

    private func normalizedResponseForDelivery(_ response: AIResponse, turn: ConversationTurn) -> AIResponse {
        ResponseDeliveryNormalizer.normalizedResponse(
            for: ResponseDeliveryNormalizationContext(
                response: response,
                profile: ProfileManager.shared.activeProfile,
                priorResponse: responseHistory.last?.text,
                turn: turn
            )
        )
    }

    // MARK: - Live Answer Controls

    /// Reshape the current answer using a focused, user-selected control.
    /// Uses the existing server-metered refinement path and replaces the displayed response.
    public func generateIntentResponse(intent: InteractionIntent) {
        runFocusedTask(
            instruction: intent.promptInstruction,
            systemOverride: intent.systemInstructionOverride,
            outputTokenLimit: intent.outputTokenLimit,
            allowsBriefAnswer: intent == .shorter,
            checksProfileFacts: [.shorter, .giveExample, .moreTechnical, .strongerResult].contains(intent)
        )
    }

    /// The question the active answer is for, when the user can still correct it.
    public var correctableQuestion: String? {
        guard !isGenerating, !isGeneratingIntent, let turn = latestInterviewerTurn,
              displayedResponse?.questionText == turn.text else { return nil }
        return turn.text
    }

    /// The transcription misheard a word in the question. Save the corrected
    /// words to the transcript and answer the question as it was really asked.
    public func correctQuestion(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let original = latestInterviewerTurn, correctableQuestion != nil,
              !clean.isEmpty, clean != original.text, isOnline,
              SubscriptionService.shared.canStartBillableRequest,
              SubscriptionService.shared.canPerformAction("explicitReply") else { return }
        SubscriptionService.shared.recordAction("explicitReply")
        context.correctTurnText(turnID: original.id, text: clean)
        let corrected = original.replacingText(clean)
        Task { await generateResponse(for: corrected, explicitlyRequested: true) }
    }

    /// Fixing this transcript line also re-answers it: it is the question
    /// behind the answer on screen.
    public func fixReanswers(_ turn: ConversationTurn) -> Bool {
        turn.speaker == .interviewer && turn.id == latestInterviewerTurn?.id && correctableQuestion != nil
    }

    /// Fix misheard words on any transcript line. The question behind the
    /// current answer is answered again as it was really asked; any other
    /// line is only corrected, at no cost.
    public func correctTranscriptLine(_ turn: ConversationTurn, to text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != turn.text, turn.speaker != .ai else { return }
        if fixReanswers(turn), isOnline, SubscriptionService.shared.canStartBillableRequest {
            correctQuestion(clean)
        } else {
            context.correctTurnText(turnID: turn.id, text: clean)
        }
    }

    /// Whether a typed note would rewrite the current answer (true) or be
    /// answered as a new question (false).
    public var noteSteersCurrentAnswer: Bool {
        displayedResponse != nil && latestInterviewerTurn != nil
    }

    public var canSendNote: Bool {
        isOnline && !isGenerating && !isGeneratingIntent && SubscriptionService.shared.canStartBillableRequest
    }

    /// A private note typed during the meeting. With an answer on screen it
    /// steers that answer ("mention the Python project"); before any answer it
    /// is a question to answer. It never enters the transcript: nobody said it.
    public func sendNote(_ note: String) {
        let clean = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        guard !clean.isEmpty, canSendNote else { return }
        if noteSteersCurrentAnswer {
            runFocusedTask(
                instruction: Self.steeringInstruction(for: clean),
                systemOverride: "LIVE CONTROL: The user typed a private note about the answer on screen. Follow it instead of answering the original question from scratch. Never break the supplied facts or constraints. Return only the answer the user will say, without an introduction or meta commentary.",
                outputTokenLimit: nil,
                allowsBriefAnswer: true,
                checksProfileFacts: true
            )
        } else {
            guard SubscriptionService.shared.canPerformAction("explicitReply") else { return }
            SubscriptionService.shared.recordAction("explicitReply")
            let typed = ConversationTurn(speaker: .interviewer, text: clean, confidence: 1,
                                         utteranceIntent: .question, transcriptSource: .microphone)
            Task { await generateResponse(for: typed, explicitlyRequested: true) }
        }
    }

    nonisolated static func steeringInstruction(for note: String) -> String {
        """
        The user typed this note (their own words, not something said in the meeting): "\(note)"
        Rewrite your previous response so it follows the note, keeping it natural to say aloud. If the note is a new question rather than an instruction, answer that question instead. Use only facts from the profile, the meeting context, the previous response or the note itself.
        """
    }

    private func runFocusedTask(
        instruction: String,
        systemOverride: String,
        outputTokenLimit: Int?,
        allowsBriefAnswer: Bool,
        checksProfileFacts: Bool
    ) {
        guard let (lastResponse, lastTurn) = focusedTaskTarget() else { return }

        isGeneratingIntent = true
        lastErrorMessage = nil
        lastFailedTurn = nil
        canRetryLastResponse = false
        streamingText = ""
        SubscriptionService.shared.recordAction("intentBubble")
        SubscriptionService.shared.recordIntentBubbleTap()
        let meteredRequest = SubscriptionService.shared.beginMeteredAIRequest()

        let responseId = UUID()
        activeGenerationId = responseId
        qualityRetriesUsed = 0
        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: lastTurn, profile: profile)
        let task = FocusedTask(
            responseId: responseId,
            turn: lastTurn,
            profile: profile,
            policy: policy,
            prompt: ResponsePrompts.focusedTask(
                instruction: instruction,
                context: .init(
                    guidance: context.buildAdaptiveResponseGuidance(for: lastTurn, policy: policy),
                    originalQuestion: lastTurn.text,
                    previousResponse: lastResponse.text,
                    recent: ResponsePrompts.recentConversation(context.history, turns: 12, characters: 800))),
            systemInstruction: context.buildSystemInstruction() + "\n\n" + systemOverride,
            temperature: Self.temperatureForMeetingType(profile.meetingType),
            outputTokenLimit: outputTokenLimit,
            allowsBriefAnswer: allowsBriefAnswer,
            checksProfileFacts: checksProfileFacts
        )
        EventBus.shared.publish(.responseGenerationStarted(responseId: responseId))

        generationTask = Task { [weak self] in
            defer { SubscriptionService.shared.finishMeteredAIRequest(meteredRequest) }
            guard let self else { return }
            await self.perform(task)
            self.isGeneratingIntent = false
        }
    }

    private struct FocusedTask {
        let responseId: UUID
        let turn: ConversationTurn
        let profile: UserProfile
        let policy: AdaptiveResponsePolicy
        let prompt: String
        let systemInstruction: String
        let temperature: Double
        let outputTokenLimit: Int?
        let allowsBriefAnswer: Bool
        let checksProfileFacts: Bool
    }

    /// The answer on screen and the question it answers, when a focused task can start.
    private func focusedTaskTarget() -> (AIResponse, ConversationTurn)? {
        guard isOnline, !isGenerating, !isGeneratingIntent,
              let lastResponse = displayedResponse,
              let lastTurn = latestInterviewerTurn,
              SubscriptionService.shared.canStartBillableRequest,
              SubscriptionService.shared.canPerformAction("intentBubble"),
              SubscriptionService.shared.canTapIntentBubble else { return nil }
        return (lastResponse, lastTurn)
    }

    private func perform(_ task: FocusedTask) async {
        let start = Date()
        do {
            let generated = try await transport.generate(
                prompt: task.prompt,
                systemInstruction: task.systemInstruction,
                model: AppConfig.fallbackAIModel,
                temperature: min(task.temperature + 0.05, 1.0),
                maxOutputTokens: min(task.policy.maxOutputTokens, task.outputTokenLimit ?? task.policy.maxOutputTokens)
            )
            let inputTokens = generated.usage?.promptTokenCount ?? 0
            let outputTokens = generated.usage?.candidatesTokenCount ?? 0
            inputTokensThisSession += inputTokens
            outputTokensThisSession += outputTokens

            if task.checksProfileFacts,
               ResponseQualityValidator.hasProfileFactConflict(
                   responseText: generated.text, question: task.turn.text, profile: task.profile,
                   meetingText: context.humanGroundingContext) {
                throw AppError.apiResponseMalformed
            }

            let response = AIResponse(
                id: task.responseId,
                text: generated.text,
                questionText: task.turn.text,
                model: AppConfig.fallbackAIModel,
                confidence: 0.80,
                questionCategory: task.turn.questionCategory,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                latencyMs: Int(Date().timeIntervalSince(start) * 1000)
            )
            await deliver(response: response, streaming: false, turn: task.turn,
                          allowsBriefAnswer: task.allowsBriefAnswer, focusedTask: true)
        } catch is CancellationError {
            // Normal cancellation — user spoke or new question arrived
        } catch {
            AppLogger.ai.warning("Intent bubble generation failed: \(error.localizedDescription)")
            if isActiveGeneration(task.responseId) { presentIntentFailure() }
        }
    }

    // MARK: - Alternative Generation (P2: Carousel)

    public nonisolated static func shouldAutoGenerateAlternatives(for category: QuestionCategory) -> Bool {
        guard AppConfig.autoGenerateAlternativesByDefault else { return false }
        switch category {
        case .behavioral, .technical, .caseStudy, .systemDesign:
            return true
        default:
            return false
        }
    }

    public var canLoadAlternativesOnDemand: Bool {
        guard isOnline,
              !isGenerating,
              !isGeneratingAlternatives,
              alternatives.isEmpty,
              latestInterviewerTurn != nil,
              let primary = responseHistory.last else {
            return false
        }

        return !primary.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func loadAlternativesForCurrentResponse() {
        guard canLoadAlternativesOnDemand,
              let turn = latestInterviewerTurn,
              let primary = responseHistory.last?.text else {
            return
        }

        carousel.request(
            writer: { [self] in try await generateAlternatives(for: turn, primary: primary) },
            onLoaded: { [self] in
                if currentResponse == nil { currentResponse = latestPrimaryResponse }
            }
        )
    }

    /// Generate 2 alternative answers in background for carousel display.
    private func generateAlternatives(for turn: ConversationTurn, primary: String) async throws -> [AIResponse] {
        guard !primary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        guard SubscriptionService.shared.canStartBillableRequest,
              SubscriptionService.shared.canPerformAction("alternatives") else {
            throw AppError.rateLimitExceeded(
                retryAfter: 60,
                message: "Alternative generation is temporarily unavailable or the monthly AI limit has been reached."
            )
        }
        SubscriptionService.shared.recordAction("alternatives")

        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: turn, profile: profile)
        let systemInstruction = context.buildSystemInstruction()
        let promptBase = context.buildPrompt(for: turn)
        let temperature = Self.temperatureForMeetingType(profile.meetingType)

        carousel.noteRequest()
        let batchPrompt = AlternativeBatch.prompt(base: promptBase)

        // Alternatives are an extra angle on an answer the user already has, not
        // the answer they are waiting for. Defaulting this to `.interactive` put
        // it in the same queue as the live answer and made it unsheddable, so it
        // competed for exactly the capacity it should yield.
        let response = try await transport.generate(
            prompt: batchPrompt,
            systemInstruction: systemInstruction,
            model: AppConfig.alternativesModel,
            temperature: min(temperature + 0.1, 1.0),
            maxOutputTokens: policy.alternativeMaxOutputTokens,
            priority: .background
        ).text

        var alts: [AIResponse] = []
        let parts = AlternativeBatch.distinct(in: response, comparedWith: primary)

        for altText in parts {
            guard let validatedText = finalizedResponseText(for: turn, profile: profile, text: altText) else { continue }
            let alt = AIResponse(
                text: validatedText,
                questionText: turn.text,
                model: AppConfig.alternativesModel,
                confidence: 0.72,
                questionCategory: turn.questionCategory
            )
            alts.append(normalizedResponseForDelivery(alt, turn: turn))
            if alts.count >= 2 { break }
        }

        return alts
    }

    // MARK: - P2: Carousel Navigation

    /// Cycle to the next alternative answer (wraps around).
    public func cycleToNextAlternative() {
        guard carousel.cycleNext() else { return }
        showSelectedAlternative()
    }

    /// Cycle to the previous alternative answer (wraps around).
    public func cycleToPreviousAlternative() {
        guard carousel.cyclePrevious() else { return }
        showSelectedAlternative()
    }

    private func showSelectedAlternative() {
        if let selected = carousel.selectedResponse(primary: responseHistory.last) {
            currentResponse = selected
        }
    }

    #if DEBUG
    /// `meetingflow://debug/fail-stream`, `/force-answer`.
    var debugFailNextStream = false
    var debugForcedAnswer: String?

    /// `meetingflow://debug/simulate-failure`: a failed answer with the given
    /// banner text, as the real failure path leaves it (no answer, Retry).
    func debugPresentFailure(_ message: String) {
        let turn = context.history.last(where: { $0.speaker == .interviewer })
            ?? ConversationTurn(speaker: .interviewer, text: "How would you design a rate limiter?", confidence: 0.95)
        presentGenerationFailure(for: turn, message: message)
    }

    /// `meetingflow://debug/simulate-failure?kind=reason`: what an explicit
    /// action reports while blocked.
    func debugUserActionBlockReason() -> String? { userActionBlockReason }

    func debugSetOnline(_ online: Bool) { isOnline = online }

    /// `meetingflow://debug/seed-answers`: four answered questions, for checking
    /// the answer pager, Fix, highlights and the note field without a live meeting.
    func seedSampleAnswers() {
        let questions = [
            ("Why do you want to leave your current role?", QuestionCategory.behavioral,
             "I’ve learned a lot, and I’m ready for a bigger scope.\nMy team is stable and I’d like to own a product area end to end. For example, I led the billing migration and want more work like that."),
            ("How would you design a rate limiter?", QuestionCategory.systemDesign,
             "I’d start with a token bucket per user, stored in Redis.\n• Refill tokens at a fixed rate and reject when the bucket is empty.\n• For instance, 100 requests a minute with bursts up to 20.\n• Shard keys by user so one hot user can’t slow everyone."),
            ("Tell me about a time you met a tight deadline.", QuestionCategory.behavioral,
             "The clearest one is a billing release we had three weeks to ship. I agreed with stakeholders what had to be in the first version. For example, we moved reporting to a later release so payments could be tested properly. We shipped on time, and the rest followed two weeks later."),
            // Fill-in cues next to a key line, the densest colour an answer gets.
            ("Tell me about the project you're proud of.", QuestionCategory.behavioral,
             "I’m proudest of «your project», where I «your contribution» to solve «your problem». What made it meaningful was «your key decision», which led to «your concrete outcome» while balancing «your main trade-off»."),
        ]
        let context = ConversationContextManager.shared
        var turns: [ConversationTurn] = []
        var responses: [AIResponse] = []
        for (question, category, answer) in questions {
            let turn = ConversationTurn(speaker: .interviewer, text: question, confidence: 0.95,
                                        questionCategory: category, utteranceIntent: .question)
            turns.append(turn)
            turns.append(ConversationTurn(speaker: .candidate, text: "Sure, let me think about that.", confidence: 0.95))
            responses.append(AIResponse(text: answer, questionText: question, model: AppConfig.primaryAIModel,
                                        confidence: 0.9, questionCategory: category))
        }
        context.restoreHistory(turns)
        replaceStateForTesting(currentResponse: responses.last, responseHistory: responses,
                               latestInterviewerTurn: turns.dropLast().last)
        // Shows the reply bar's skipped-speech message as well.
        skippedReplyNotice = ReplyModePolicy.skippedNotice(isWaitingForMore: false, pauseSeconds: 3)
    }
    #endif

    func replaceStateForTesting(
        currentResponse: AIResponse?,
        responseHistory: [AIResponse],
        alternatives: [AIResponse] = [],
        selectedAlternativeIndex: Int = 0,
        alternativeErrorMessage: String? = nil,
        isGenerating: Bool = false,
        isGeneratingAlternatives: Bool = false,
        latestInterviewerTurn: ConversationTurn? = nil,
        isOnline: Bool = true,
        lastErrorMessage: String? = nil
    ) {
        self.currentResponse = currentResponse
        self.responseHistory = responseHistory
        carousel.restore(
            alternatives: alternatives, selectedIndex: selectedAlternativeIndex,
            error: alternativeErrorMessage, isGenerating: isGeneratingAlternatives)
        self.isGenerating = isGenerating
        self.latestInterviewerTurn = latestInterviewerTurn
        self.isOnline = isOnline
        self.streamingText = ""
        self.lastFailedTurn = nil
        self.canRetryLastResponse = false
        self.lastErrorMessage = lastErrorMessage
    }

    // MARK: - Cost Tracking

    private func updateCostEstimate() {
        let billingModel = selectedPrimaryModel()
        let inputCost  = Double(inputTokensThisSession)  / 1_000_000 * billingModel.inputCostPerMillionTokens
        let outputCost = Double(outputTokensThisSession) / 1_000_000 * billingModel.outputCostPerMillionTokens
        sessionCost = inputCost + outputCost
    }

    // MARK: - Session Management

    /// Save the current session to persistent storage without clearing state.
    /// Call this right after generating the report so `currentReport` is still available.
    /// Safe to call multiple times — only the first call persists.
    private var sessionSaved = false

    public func saveCurrentSession(to store: SessionStore = .shared) {
        guard !sessionSaved else { return }

        var allTurns = context.history

        for response in responseHistory where !response.isTemplate && response.confidence > 0 {
            let aiTurn = ConversationTurn(
                speaker: .ai,
                text: response.text,
                timestamp: response.timestamp,
                confidence: response.confidence,
                detectedLanguage: "en",
                questionCategory: response.questionCategory
            )
            allTurns.append(aiTurn)
        }

        allTurns.sort { $0.timestamp < $1.timestamp }

        if !allTurns.isEmpty {
            let activeProfileName = ProfileManager.shared.activeProfile.profileName
            let report = MeetingReportService.shared.currentReport
            store.saveSession(turns: allTurns, profileName: activeProfileName, report: report)
            sessionSaved = true
        }
    }

    /// Stop completes and saves a meeting. Starting capture again must not reuse
    /// that meeting's context or its already-saved persistence guard.
    public func prepareForMeetingStart() {
        // Documents that failed to index (offline, signed out) get another try.
        ReferenceDocumentStore.shared.resumeIndexingIfNeeded()
        guard sessionSaved else { return }
        startNewSession()
    }

    public func startNewSession() {
        // Save if not already saved (e.g. called from New Session menu without stopping first)
        saveCurrentSession()

        context.clear()
        ReferenceQueryEmbedder.shared.reset()
        skippedReplyNotice = nil
        latestInterviewerTurn = nil
        lastFailedTurn = nil
        canRetryLastResponse = false
        lastErrorMessage = nil
        currentResponse = nil
        responseHistory.removeAll()
        lastDelivered = nil
        streamingText = ""
        carousel.resetSession()
        isGenerating = false
        isGeneratingIntent = false
        streamingQuestionText = nil
        inputTokensThisSession = 0
        outputTokensThisSession = 0
        primaryRequestsThisSession = 0
        sessionCost = 0
        questionsAnswered = 0
        // Invalidate callbacks before cancellation propagates so an old stream
        // cannot append its response to this freshly-cleared session.
        activeGenerationId = nil
        generationTask?.cancel()
        speculation.discard()
        clearStreamingTask?.cancel()
        clearStreamingTask = nil
        sessionSaved = false
        Task {
            await PrefetchManager.shared.clearSuggestions()
        }
        AppLogger.app.info("ResponseManager: new session started")
    }

    /// Restore responses from a snapshot (undo support).
    public func restoreResponses(_ responses: [AIResponse]) {
        responseHistory = trimResponseHistory(responses)
        currentResponse = responseHistory.last
        questionsAnswered = responseHistory.count
        carousel.showPrimary()
        AppLogger.app.info("ResponseManager: restored \(self.responseHistory.count) responses")
    }

    /// Answers share the metered-request reconciliation, which coalesces
    /// overlapping schedules and re-reads only the balance.
    private func scheduleUsageRefresh() {
        SubscriptionService.shared.reconcileAIUsage()
    }

    // MARK: - Helpers

    private var isUsable: Bool { !streamingText.isEmpty || currentResponse != nil }

    /// Bounds the SwiftUI-published display history. ConversationContext remains
    /// the canonical meeting transcript used for saved reports.
    private static let responseHistoryLimit = 200

    /// The speaker's live lane ends a turn at a question mark after a 0.6s
    /// pause, so "What's your name? And where are you from?" commits as two
    /// turns. Answering the first at once paid for an answer that the second
    /// replaced a second later. If they are already talking again, wait for the
    /// rest: the continuation joins this turn and is answered once.
    ///
    /// A question asked on its own waits only `continuationGrace` for the next
    /// sentence to start. Returns true when the turn was continued (its answer
    /// now belongs to the longer turn) or the generation was superseded.
    nonisolated static let continuationGrace: TimeInterval = 0.6
    /// Sound that stopped without words by then is not speech (a cough).
    nonisolated static let continuationWordsDeadline: TimeInterval = 1.2
    /// Sound still going: Soniox returned the next sentence's first words
    /// 1.5s after the commit, and the half question was answered meanwhile.
    nonisolated static let continuationSoundDeadline: TimeInterval = 2.5
    nonisolated static let continuationHoldLimit: TimeInterval = 4

    private func holdWhileSpeakerContinues(_ turn: ConversationTurn, committedAt: Date) async -> Bool {
        heldTurnID = turn.id
        var loggedHold = false
        while !Task.isCancelled {
            switch holdStep(for: turn, committedAt: committedAt, loggedHold: &loggedHold) {
            case .answerWhole: return true
            case .release:
                if heldTurnID == turn.id { heldTurnID = nil }
                return false
            case .keepWaiting: try? await Task.sleep(for: .milliseconds(50))
            }
        }
        return true
    }

    private enum HoldStep { case answerWhole, release, keepWaiting }

    private func holdStep(for turn: ConversationTurn, committedAt: Date, loggedHold: inout Bool) -> HoldStep {
        // Left set: the continuation's own call reads it to answer at once.
        if turnWasContinued(turn) {
            AppLogger.ai.info("Answer held: the question continued and is answered whole")
            return .answerWhole
        }
        let activity = speakerActivity(since: committedAt)
        if activity.isTalking, !loggedHold {
            loggedHold = true
            AppLogger.ai.info("Answer held: the speaker is still talking")
        }
        let decision = Self.continuationHoldDecision(
            newWords: activity.newWords, soundSinceCommit: activity.sound, soundingNow: activity.soundingNow,
            elapsed: Date().timeIntervalSince(committedAt))
        return decision == .answer ? .release : .keepWaiting
    }

    /// The conversation now holds a longer text for this turn than the one being held.
    private func turnWasContinued(_ turn: ConversationTurn) -> Bool {
        context.history.first(where: { $0.id == turn.id })?.text != turn.text
    }

    private struct SpeakerActivity {
        let newWords: Bool
        let sound: Bool
        let soundingNow: Bool
        var isTalking: Bool { newWords || sound }
    }

    private func speakerActivity(since committedAt: Date) -> SpeakerActivity {
        let stt = STTService.shared
        let sound = stt.speakerSoundedAfter(committedAt)
        return SpeakerActivity(newWords: stt.speakerHasNewWords, sound: sound, soundingNow: sound && stt.speakerSounding())
    }

    enum ContinuationHold: Equatable { case wait, answer }

    nonisolated static func continuationHoldDecision(
        newWords: Bool,
        soundSinceCommit: Bool,
        soundingNow: Bool = false,
        elapsed: TimeInterval
    ) -> ContinuationHold {
        if elapsed >= continuationHoldLimit { return .answer }
        // Words on the lane: the next sentence is coming. It joins this turn,
        // or commits as one of its own (and the words clear).
        if newWords { return .wait }
        if soundingNow, elapsed < continuationSoundDeadline { return .wait }
        if soundSinceCommit { return elapsed < continuationWordsDeadline ? .wait : .answer }
        return elapsed < continuationGrace ? .wait : .answer
    }

    /// The last answer delivered and the line it answered, as it read then.
    private var lastDelivered: (turnID: UUID, turnText: String, responseID: UUID)?

    /// The earlier answer this delivery replaces: the answer to the first half
    /// of a turn that was since continued ("What's your name?" answered, then
    /// "And where are you from?" joined it). Kept, it stood beside the full
    /// answer as a second response in the pager and the earlier-answers list.
    nonisolated static func supersededAnswer(
        lastDelivered: (turnID: UUID, turnText: String, responseID: UUID)?,
        turnID: UUID,
        turnText: String
    ) -> UUID? {
        guard let lastDelivered, lastDelivered.turnID == turnID,
              lastDelivered.turnText != turnText else { return nil }
        return lastDelivered.responseID
    }

    private func appendResponseToHistory(_ response: AIResponse) {
        responseHistory.append(response)
        if responseHistory.count > Self.responseHistoryLimit {
            responseHistory.removeFirst(responseHistory.count - Self.responseHistoryLimit)
        }
    }

    private func trimResponseHistory(_ responses: [AIResponse]) -> [AIResponse] {
        Array(responses.suffix(Self.responseHistoryLimit))
    }

}
