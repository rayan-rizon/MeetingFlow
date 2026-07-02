import Combine
import Foundation

// MARK: - ResponseManager

/// Orchestrates the full response pipeline:
/// 1. Check `ResponseCache` for an instant cached response
/// 2. Check `TemplateLibrary` for an offline fallback
/// 3. Request live streaming from `GeminiAPIClient`
/// 4. Cache the result for future sessions
/// 5. Generate 1–2 alternative responses on demand or for high-value questions
@MainActor
public final class ResponseManager: ObservableObject {

    // MARK: - Published State

    @Published public private(set) var currentResponse: AIResponse?
    @Published public private(set) var streamingText: String = ""
    @Published public private(set) var streamingQuestionText: String?
    @Published public private(set) var isGenerating: Bool = false
    @Published public private(set) var responseHistory: [AIResponse] = []
    @Published public private(set) var alternatives: [AIResponse] = []
    @Published public private(set) var sessionCost: Double = 0.0
    @Published public private(set) var isOnline: Bool = true
    @Published public private(set) var questionsAnswered: Int = 0
    @Published public private(set) var isGeneratingAlternatives: Bool = false
    @Published public private(set) var primaryRequestsThisSession: Int = 0
    @Published public private(set) var alternativeRequestsThisSession: Int = 0
    @Published public private(set) var alternativeErrorMessage: String?
    /// User-facing error message for display in the overlay error banner (non-fatal errors).
    @Published public private(set) var lastErrorMessage: String?
    /// P2: Tracks which alternative the user is currently viewing (0 = primary).
    @Published public var selectedAlternativeIndex: Int = 0
    /// Tracks whether an intent-based interaction bubble response is being generated.
    @Published public private(set) var isGeneratingIntent: Bool = false

    /// Convenience accessor for the first alternative response.
    public var alternativeResponse: AIResponse? { alternatives.first }
    public var latestPrimaryResponse: AIResponse? { responseHistory.last }
    public var displayedResponse: AIResponse? { currentResponse ?? latestPrimaryResponse }

    /// Dismiss the error banner.
    public func dismissError() { lastErrorMessage = nil }
    
    // MARK: - Error Fallback Generation
    
    private static let shortFallbacks: [String] = [
        "I'd be happy to dig into that — give me just a moment.",
        "Got it — let me think about how best to phrase that.",
        "I'm with you — could you give me just a second?",
        "Interesting question — let me gather some thoughts on that.",
        "I'd love to elaborate on that — just a moment while I prepare a detailed response."
    ]

    private static let reflectivePhrases: [String] = [
        "I'm happy to dive deeper into any of these areas. What would be most helpful to explore next?",
        "That covers the main points. Are there specific parts you'd like me to expand on?",
        "Does that align with what you were looking for, or should we toggle to a different topic?",
        "I want to make sure I'm hitting the right level of detail. Any follow-up questions?",
        "We could look at the technical trade-offs or the team impact next. Which interests you more?",
        "That's my take. What are your thoughts on this approach?",
        "Does that clarify the situation, or is there another angle we should consider?",
        "I'm curious to hear your perspective on this — any immediate reactions?",
        "Let me know if we should keep drilling down or move to the next item.",
        "That's the high-level view. Where should we go from here?"
    ]

    private static var fallbackRotationIndex = 0
    private static var reflectiveRotationIndex = 0
    
    /// Generates a natural-sounding, intent-aware fallback phrase to display in the AI response bubble
    /// when the live API fails. This prevents raw error strings from leaking into the conversation UI.
    private static func neutralFallbackForError(turn: ConversationTurn, error: AppError) -> String {
        if AdaptiveResponsePolicy.isReflectiveFollowUp(turn.text) {
            let phrase = reflectivePhrases[reflectiveRotationIndex % reflectivePhrases.count]
            reflectiveRotationIndex += 1
            return phrase
        }
        
        let phrase = shortFallbacks[fallbackRotationIndex % shortFallbacks.count]
        fallbackRotationIndex += 1
        return phrase
    }

    // MARK: - Singleton

    public static let shared = ResponseManager()
    private init() {
    }

    // MARK: - Private
    
    private var isSetup = false

    // All singletons are lazy so no heavy init happens before they're needed.
    private lazy var context   = ConversationContextManager.shared
    private lazy var cache     = ResponseCache.shared
    private lazy var templates = TemplateLibrary.shared
    private lazy var apiClient = GeminiAPIClient.shared
    private var cancellables   = Set<AnyCancellable>()
    private var generationTask: Task<Void, Never>?
    private var alternativesTask: Task<Void, Never>?
    private var usageRefreshTask: Task<Void, Never>?
    private var speculativeTask: Task<Void, Never>?
    private var clearStreamingTask: Task<Void, Never>?
    private var speculativePartialText: String?
    private var speculativeResponse: String?
    private var alternativesRequestID: Int = 0
    public private(set) var inputTokensThisSession  = 0
    public private(set) var outputTokensThisSession = 0
    private var latestInterviewerTurn: ConversationTurn?

    private static let cjkLanguageCodes: Set<String> = ["zh", "ja", "ko"]
    private static let denseLanguageCodes: Set<String> = ["ar", "bn", "hi", "ru"]

    private struct StreamingGenerationRequest {
        let turn: ConversationTurn
        let responseId: UUID
        let start: Date
        let profile: UserProfile
        let policy: AdaptiveResponsePolicy
        let prompt: String
        let systemInstruction: String
        let model: GeminiModel
        let temperature: Double
        let liveTokenBudget: Int
    }

    private struct StreamTextState {
        var fullText: String
        var finishedCleanly: Bool
        var streamTimedOut: Bool
        var streamDegenerate: Bool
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
                self.context.addTurn(turn)
                Task {
                    await PrefetchManager.shared.invalidateCurrentSuggestions()
                    // generateResponse guards against non-interviewer turns internally;
                    // do NOT cancel or clear the active response when the candidate speaks —
                    // the AI response should remain visible while the candidate is answering.
                    await self.generateResponse(for: turn)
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
            if case .transcriptionPartial(let text, _) = event {
                Task { @MainActor in
                    self.handlePartialTranscription(text)
                }
            }
        }
        .store(in: &cancellables)
    }

    private func handlePartialTranscription(_ text: String) {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= AppConfig.speculativeMinWords else { return }
        guard !isGenerating else { return }
        guard isOnline else { return }
        
        // Cost guard: disable speculation when hit rate is too low
        speculativeTask = Task { [weak self] in
            guard let self else { return }
            let allowed = await PerformanceProfiler.shared.shouldAllowSpeculation
            guard allowed else {
                AppLogger.ai.debug("Speculative generation skipped: hit rate below threshold")
                return
            }
            await MainActor.run {
                self.performSpeculativeGeneration(text)
            }
        }
    }

    private func performSpeculativeGeneration(_ text: String) {

        // Check if partial looks like a question
        let lowered = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let questionLeads = ["who", "what", "when", "where", "why", "how", "can", "could", "would", "should", "do", "does", "did", "is", "are", "was", "were", "tell", "describe", "explain", "walk"]
        let isLikelyQuestion = text.contains("?") || questionLeads.contains(where: { lowered.hasPrefix($0 + " ") })

        guard isLikelyQuestion else { return }

        // Cancel any previous speculative task
        speculativeTask?.cancel()
        speculativePartialText = text
        speculativeResponse = nil

        speculativeTask = Task { [weak self] in
            guard let self else { return }
            let profile = ProfileManager.shared.activeProfile
            let turn = ConversationTurn(
                speaker: .interviewer,
                text: text,
                confidence: 0.6,
                questionCategory: .unknown,
                utteranceIntent: .question
            )

            // Use short band to limit speculative cost
            let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
            let systemInstruction = self.context.buildSystemInstruction()
            let prompt = self.context.buildPrompt(for: turn, policy: policy)
            let temperature = Self.temperatureForMeetingType(profile.meetingType)

            do {
                guard SubscriptionService.shared.canStartBillableRequest else { return }
                let response = try await self.apiClient.generateResponse(
                    prompt: prompt,
                    systemInstruction: systemInstruction,
                    model: AppConfig.fallbackGeminiModel, // Use cheaper model for speculation
                    temperature: temperature,
                    maxOutputTokens: min(policy.maxOutputTokens, 320) // Cap speculative output
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.speculativeResponse = response
                    AppLogger.ai.info("Speculative response ready (\(response.count) chars)")
                }
            } catch {
                // Non-critical — speculative failure is fine, we'll generate fresh
            }
        }
    }

    /// Check if a speculative response can be reused for the final transcription.
    private func consumeSpeculativeResponse(for finalText: String) -> String? {
        guard let partialText = speculativePartialText,
              let response = speculativeResponse else {
            return nil
        }

        let similarity = Self.jaccardWordSimilarity(partialText, finalText)
        let isHit = similarity >= AppConfig.speculativeSimilarityThreshold

        // Track speculative ROI
        Task {
            await PerformanceProfiler.shared.recordSpeculativeResult(hit: isHit)
        }

        speculativePartialText = nil
        speculativeResponse = nil
        speculativeTask?.cancel()
        speculativeTask = nil

        if isHit {
            AppLogger.ai.info("Reusing speculative response (similarity=\(String(format: "%.2f", similarity)))")
            return response
        }

        AppLogger.ai.info("Speculative response discarded (similarity=\(String(format: "%.2f", similarity)))")
        return nil
    }

    /// Jaccard similarity between word sets of two strings.
    private nonisolated static func jaccardWordSimilarity(_ a: String, _ b: String) -> Double {
        let wordsA = Set(a.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init))
        let wordsB = Set(b.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init))
        guard !wordsA.isEmpty || !wordsB.isEmpty else { return 0 }
        let intersection = wordsA.intersection(wordsB).count
        let union = wordsA.union(wordsB).count
        return Double(intersection) / Double(union)
    }

    private func monitorNetworkStatus() {
        EventBus.shared.subscribe(filter: {
            if case .networkStatusChanged = $0 { return true }
            return false
        }) { [weak self] event in
            if case .networkStatusChanged(let online) = event {
                Task { @MainActor in self?.isOnline = online }
            }
        }
        .store(in: &cancellables)
    }

    // MARK: - Main Generation Flow

    public func regenerateLastResponse() {
        guard let lastTurn = context.history.last(where: { $0.speaker == .interviewer }),
              !isGenerating,
              isOnline else { return }
        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: lastTurn, profile: profile)
        latestInterviewerTurn = lastTurn
        resetAlternatives()
        if let latestPrimaryResponse {
            currentResponse = latestPrimaryResponse
        }
        
        // Temporarily remove from cache to ensure fresh hit
        Task {
            await cache.remove(question: lastTurn.text, profile: profile, category: lastTurn.questionCategory, policy: policy)
        }
        
        let responseId = UUID()
        clearStreamingTask?.cancel()
        clearStreamingTask = nil
        isGenerating = true
        streamingText = ""
        EventBus.shared.publish(.responseGenerationStarted(responseId: responseId))
        
        generationTask = Task {
            let prompt = context.buildPrompt(for: lastTurn, policy: policy)
            let systemInstruction = context.buildSystemInstruction()
            let start = Date()
            let temperature = Self.temperatureForMeetingType(profile.meetingType)
            
            do {
                guard SubscriptionService.shared.canStartBillableRequest else {
                    throw AppError.rateLimitExceeded(
                        retryAfter: 60,
                        message: "Monthly AI usage exhausted for the current plan."
                    )
                }

                let model = selectedPrimaryModel()
                self.primaryRequestsThisSession += 1
                // Ask for a fresh take — naturally, not with meta-instructions
                let regeneratePrompt = prompt + "\n\n(Give a fresh response to this — approach it from a slightly different angle or emphasis while staying equally strong and genuine.)"
                let altText = try await apiClient.generateResponse(
                    prompt: regeneratePrompt,
                    systemInstruction: systemInstruction,
                    model: model,
                    temperature: min(temperature + 0.08, 1.0),
                    maxOutputTokens: policy.maxOutputTokens
                )
                let usage = await apiClient.consumeLatestTokenUsage()
                
                let response = AIResponse(
                    id: responseId,
                    text: altText,
                    questionText: lastTurn.text,
                    model: model,
                    confidence: 0.85,
                    questionCategory: lastTurn.questionCategory,
                    inputTokens: usage?.promptTokenCount ?? 0,
                    outputTokens: usage?.candidatesTokenCount ?? 0,
                    latencyMs: Int(Date().timeIntervalSince(start) * 1000)
                )
                
                await deliver(response: response, streaming: false)
                
            } catch is CancellationError {
                await MainActor.run {
                    self.isGenerating = false
                    self.streamingQuestionText = nil
                    self.streamingText = ""
                }
            } catch let error as AppError {
                await handlePrimaryError(error, for: lastTurn, responseId: responseId, start: start, context: "ResponseManager.regenerate")
            } catch {
                let appError = AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
                await handlePrimaryError(appError, for: lastTurn, responseId: responseId, start: start, context: "ResponseManager.regenerate")
            }
        }
    }

    public func generateResponse(for turn: ConversationTurn) async {
        // Only respond to usable interviewer turns. The prompt/policy decides whether
        // the reply should be a full answer or a brief conversational response.
        guard turn.speaker == .interviewer, turn.isUsable else { 
            return 
        }

        generationTask?.cancel()
        clearStreamingTask?.cancel()
        clearStreamingTask = nil
        // Do NOT cancel speculativeTask here! Let consumeSpeculativeResponse() check it.
        latestInterviewerTurn = turn

        isGenerating = true
        streamingText = ""
        streamingQuestionText = turn.text
        currentResponse = nil // Fix: clear previous response from UI immediately
        resetAlternatives()

        let responseId = UUID()
        EventBus.shared.publish(.responseGenerationStarted(responseId: responseId))

        generationTask = Task {
            await performGeneration(for: turn, responseId: responseId)
        }
    }

    private func performGeneration(for turn: ConversationTurn, responseId: UUID) async {
        let start = Date()
        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: turn, profile: profile)

        do {
            // 1. Cache lookup FIRST (instant — no delay for cached responses)
            if await deliverCachedResponseIfAvailable(
                for: turn,
                responseId: responseId,
                start: start,
                profile: profile,
                policy: policy
            ) {
                return
            }
            await PerformanceProfiler.shared.recordCacheAccess(hit: false)

            // 2. Speculative response check (generated from partial transcription)
            if await deliverSpeculativeResponseIfAvailable(
                for: turn,
                responseId: responseId,
                start: start,
                profile: profile
            ) {
                return
            }

            // 3. Offline template fallback
            if !isOnline {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
                return
            }

            // 4. Live Gemini streaming
            try Task.checkCancellation()
            guard SubscriptionService.shared.canStartBillableRequest else {
                throw AppError.rateLimitExceeded(
                    retryAfter: 60,
                    message: "Monthly AI usage exhausted for the current plan."
                )
            }
            await streamFromGemini(for: turn, responseId: responseId, start: start, profile: profile, policy: policy)

        } catch is CancellationError {
            self.isGenerating = false
            self.streamingQuestionText = nil
        } catch let error as AppError {
            await handlePrimaryError(error, for: turn, responseId: responseId, start: start, context: "ResponseManager.generate")
        } catch {
            let appError = AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
            await handlePrimaryError(appError, for: turn, responseId: responseId, start: start, context: "ResponseManager.generate")
        }
    }

    private func deliverCachedResponseIfAvailable(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        profile: UserProfile,
        policy: AdaptiveResponsePolicy
    ) async -> Bool {
        guard let cached = await cache.get(
            question: turn.text,
            profile: profile,
            category: turn.questionCategory,
            policy: policy
        ) else {
            return false
        }

        await PerformanceProfiler.shared.recordCacheAccess(hit: true)
        let cachedText = finalizedResponseText(
            for: turn,
            profile: profile,
            text: ResponseOutputSanitizer.sanitize(cached.answer)
        )
        let response = AIResponse(
            id: responseId,
            text: cachedText,
            questionText: turn.text,
            model: GeminiModel(rawValue: cached.model) ?? .gemini25Flash,
            confidence: cached.confidence,
            questionCategory: QuestionCategory(rawValue: cached.questionCategory) ?? .unknown,
            latencyMs: Int(Date().timeIntervalSince(start) * 1000)
        )
        await deliver(response: response, streaming: false)
        AppLogger.ai.info("Cache HIT — skipped delay & API call")
        return true
    }

    private func deliverSpeculativeResponseIfAvailable(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        profile: UserProfile
    ) async -> Bool {
        guard let speculative = consumeSpeculativeResponse(for: turn.text) else {
            return false
        }

        let speculativeText = finalizedResponseText(
            for: turn,
            profile: profile,
            text: ResponseOutputSanitizer.sanitize(speculative)
        )
        let response = AIResponse(
            id: responseId,
            text: speculativeText,
            questionText: turn.text,
            model: AppConfig.fallbackGeminiModel,
            confidence: 0.75,
            questionCategory: turn.questionCategory,
            latencyMs: Int(Date().timeIntervalSince(start) * 1000)
        )
        await deliver(response: response, streaming: false)
        AppLogger.ai.info("Speculative HIT — response delivered from partial transcription")
        return true
    }

    // MARK: - Streaming from Gemini

    private func streamFromGemini(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        profile: UserProfile,
        policy: AdaptiveResponsePolicy
    ) async {
        let systemInstruction = context.buildSystemInstruction()
        let prompt = context.buildPrompt(for: turn, policy: policy)
        let temperature = Self.temperatureForMeetingType(profile.meetingType)

        do {
            let model = selectedStreamModel(for: turn)
        let liveTokenBudget = ResponseStreamingBudget.liveTokenBudget(
            for: model,
            policy: policy,
            category: turn.questionCategory
        )
            let request = StreamingGenerationRequest(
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
            let stream = await openGeminiStream(request: request)
            let consumedState = try await consumeInitialStreamState(from: stream, request: request)

            guard let streamState = try await recoverStreamStateOrFallback(consumedState, request: request) else {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
                return
            }

            guard !streamState.fullText.isEmpty else {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
                return
            }

            let metrics = await consumeStreamUsageMetrics(streamState: streamState, request: request)
            guard let processed = await validateAndRefineStreamResponse(
                streamState.fullText,
                request: request,
                streamTimedOut: streamState.streamTimedOut
            ) else {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
                return
            }

            await deliverCompletedStreamResponse(
                processed,
                streamState: streamState,
                metrics: metrics,
                request: request
            )
        } catch is CancellationError {
            self.isGenerating = false
            self.streamingQuestionText = nil
            self.streamingText = ""
        } catch let error as AppError {
            await handlePrimaryError(error, for: turn, responseId: responseId, start: start, context: "ResponseManager.stream")
        } catch {
            let appError = AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
            await handlePrimaryError(appError, for: turn, responseId: responseId, start: start, context: "ResponseManager.stream")
        }
    }

    private func selectedStreamModel(for turn: ConversationTurn) -> GeminiModel {
        let simpleIntents: Set<UtteranceIntent> = [.filler, .acknowledgement, .scheduling]
        if simpleIntents.contains(turn.utteranceIntent),
           SubscriptionService.shared.isModelAllowed(.gemini25FlashLite) {
            return .gemini25FlashLite
        }

        let useAdaptive = UserDefaults.standard.bool(forKey: "adaptiveModelSelection")
        return useAdaptive ? costOptimizedModel(for: turn) : selectedPrimaryModel()
    }

    private func openGeminiStream(
        request: StreamingGenerationRequest
    ) async -> AsyncThrowingStream<GeminiStreamEvent, Error> {
        primaryRequestsThisSession += 1
        return await apiClient.streamResponseEvents(
            prompt: request.prompt,
            systemInstruction: request.systemInstruction,
            model: request.model,
            temperature: request.temperature,
            maxOutputTokens: request.liveTokenBudget,
            topP: request.policy.topP,
            topK: request.policy.topK
        )
    }

    private func consumeInitialStreamState(
        from stream: AsyncThrowingStream<GeminiStreamEvent, Error>,
        request: StreamingGenerationRequest
    ) async throws -> StreamTextState {
        let consumedStream = try await ResponseStreamConsumer(
            responseId: request.responseId,
            turn: request.turn,
            policy: request.policy,
            model: request.model,
            isGenerating: { [weak self] in self?.isGenerating == true },
            currentStreamingText: { [weak self] in self?.streamingText ?? "" },
            setStreamingText: { [weak self] text in self?.streamingText = text }
        ).consume(stream)

        return StreamTextState(
            fullText: consumedStream.fullText,
            finishedCleanly: consumedStream.finishedCleanly,
            streamTimedOut: consumedStream.streamTimedOut,
            streamDegenerate: consumedStream.streamDegenerate
        )
    }

    private func recoverStreamStateOrFallback(
        _ streamState: StreamTextState,
        request: StreamingGenerationRequest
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
        request: StreamingGenerationRequest
    ) async -> StreamUsageMetrics {
        let usage = await apiClient.consumeLatestTokenUsage()
        let ttftMs = await apiClient.consumeLatestTTFTMs()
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
        request: StreamingGenerationRequest
    ) async {
        let sanitizedText = finalizedResponseText(
            for: request.turn,
            profile: request.profile,
            text: processed.text
        )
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

        if !streamState.streamTimedOut && processed.confidence >= 0.60 {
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

        await deliver(response: response, streaming: false)
        await PerformanceProfiler.shared.record(.endToEndLatency, valueMs: Double(metrics.latencyMs))
        await PerformanceProfiler.shared.record(.apiLatency, valueMs: Double(metrics.latencyMs))
        await PerformanceProfiler.shared.record(.responseQuality, valueMs: Double(processed.confidence) * 100)
        await PerformanceProfiler.shared.recordStreamCompletion(clean: !streamState.streamTimedOut)
    }

    private func recoverStreamTextIfNeeded(
        _ initialState: StreamTextState,
        request: StreamingGenerationRequest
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
        request: StreamingGenerationRequest
    ) async throws -> StreamTextState? {
        guard initialState.streamTimedOut else { return initialState }

        var state = initialState
        state.fullText = Self.truncateToLastCompleteSentence(state.fullText)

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
        request: StreamingGenerationRequest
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
        request: StreamingGenerationRequest
    ) async throws -> StreamTextState? {
        guard shouldRecoverUncleanCompletedStream(initialState) else { return initialState }

        AppLogger.ai.warning("Gemini stream ended without terminal marker. Retrying once with non-streaming generation.")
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
        request: StreamingGenerationRequest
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

    private func recoverCutOffStream(request: StreamingGenerationRequest) async throws -> String? {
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

        if let retried = await qualityRetry(
            prompt: request.prompt,
            systemInstruction: request.systemInstruction,
            turn: request.turn,
            primaryModel: request.model,
            policy: request.policy,
            temperature: request.temperature,
            start: request.start,
            responseId: request.responseId
        ), !ResponseQualityValidator.isLikelyCutOff(retried, minimumWordsForSignal: 8) {
            return retried
        }

        return nil
    }

    private func recoverDegenerateStream(
        _ initialState: StreamTextState,
        request: StreamingGenerationRequest
    ) async -> StreamRecoveryOutcome {
        var state = initialState
        state.fullText = Self.truncateToLastCompleteSentence(state.fullText)
        let words = state.fullText.split(whereSeparator: { $0.isWhitespace })

        guard words.count < 40 else {
            state.finishedCleanly = true
            state.streamTimedOut = true
            AppLogger.ai.info("Degenerate stream: delivering partial (\(words.count) words)")
            return .ready(state)
        }

        AppLogger.ai.info("Degenerate stream: insufficient content (\(words.count) words), attempting quality retry")
        guard let retried = await qualityRetry(
            prompt: request.prompt,
            systemInstruction: request.systemInstruction,
            turn: request.turn,
            primaryModel: request.model,
            policy: request.policy,
            temperature: request.temperature,
            start: request.start,
            responseId: request.responseId
        ) else {
            return .needsTemplateFallback
        }

        state.fullText = retried
        state.finishedCleanly = true
        return .ready(state)
    }

    private func validateAndRefineStreamResponse(
        _ rawText: String,
        request: StreamingGenerationRequest,
        streamTimedOut: Bool
    ) async -> ResponsePostProcessingResult? {
        var fullText = rawText
        let baseConfidence: Float = streamTimedOut ? 0.70 : 0.85
        var quality = ResponseQualityValidator.validate(
            fullText,
            question: request.turn.text,
            policy: request.policy,
            expectedLanguage: request.turn.detectedLanguage,
            baseConfidence: baseConfidence
        )

        quality = applySessionCoherencePenalty(to: quality, responseText: fullText)

        fullText = autoFixedStreamResponse(fullText, quality: quality)
        guard let refinedText = await retryLowQualityStreamResponseIfNeeded(
            fullText,
            quality: quality,
            request: request
        ) else { return nil }

        fullText = refinedText
        fullText = await retryGenericOrShortResponsesIfNeeded(fullText, request: request)
        fullText = await retryClientCallResponseIfNeeded(fullText, request: request)
        fullText = applyDeterministicFinalGuards(fullText, request: request)
        fullText = await retryTextIntegrityIfNeeded(fullText, request: request)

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

    private func retryLowQualityStreamResponseIfNeeded(
        _ currentText: String,
        quality: ResponseQualityScore,
        request: StreamingGenerationRequest
    ) async -> String? {
        guard quality.requiresReplacement else { return currentText }

        AppLogger.ai.warning("Response quality too low (confidence=\(quality.adjustedConfidence)). Attempting quality retry on fallback model.")
        guard let retried = await qualityRetry(request: request) else { return nil }
        guard Self.shouldAcceptRefinedReplacement(
            original: currentText,
            refined: retried,
            question: request.turn.text,
            expectedLanguage: request.turn.detectedLanguage
        ) else {
            return currentText
        }

        return retried
    }

    private func qualityRetry(
        request: StreamingGenerationRequest,
        forceRelevance: Bool = false,
        forcePlainLanguage: Bool = false,
        forceTextCleanup: Bool = false,
        forceContinuation: Bool = false
    ) async -> String? {
        await qualityRetry(
            prompt: request.prompt,
            systemInstruction: request.systemInstruction,
            turn: request.turn,
            primaryModel: request.model,
            policy: request.policy,
            temperature: request.temperature,
            start: request.start,
            responseId: request.responseId,
            forceRelevance: forceRelevance,
            forcePlainLanguage: forcePlainLanguage,
            forceTextCleanup: forceTextCleanup,
            forceContinuation: forceContinuation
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

    private func retryGenericOrShortResponsesIfNeeded(
        _ initialText: String,
        request: StreamingGenerationRequest
    ) async -> String {
        var fullText = initialText

        if ResponseQualityValidator.isLikelyGenericOffTopic(
            fullText,
            question: request.turn.text,
            expectedLanguage: request.turn.detectedLanguage
        ) {
            AppLogger.ai.warning("Detected likely generic/off-topic response. Attempting relevance retry.")
            if let retried = await qualityRetry(request: request, forceRelevance: true),
               Self.shouldAcceptRefinedReplacement(
                   original: fullText,
                   refined: retried,
                   question: request.turn.text,
                   expectedLanguage: request.turn.detectedLanguage
               ) {
                fullText = retried
            }
        }

        if Self.isAmbiguousFollowUpQuestion(request.turn.text),
           fullText.split(whereSeparator: { $0.isWhitespace }).count < 18 {
            AppLogger.ai.warning("Ambiguous follow-up produced a too-short reply. Attempting continuation retry.")
            if let retried = await qualityRetry(request: request, forceRelevance: true, forceContinuation: true) {
                fullText = retried
            }
        }

        if request.profile.meetingType == .interview,
           request.turn.utteranceIntent == .question,
           request.turn.questionCategory != .smallTalk,
           fullText.split(whereSeparator: { $0.isWhitespace }).count < 55 {
            AppLogger.ai.warning("Interview response too short for footprint. Attempting depth retry.")
            if let retried = await qualityRetry(request: request, forceRelevance: true) {
                fullText = retried
            }
        }

        return fullText
    }

    private func retryClientCallResponseIfNeeded(
        _ initialText: String,
        request: StreamingGenerationRequest
    ) async -> String {
        guard request.profile.meetingType == .clientCall else { return initialText }

        var fullText = initialText
        let violatesClientCallRules = ResponseQualityValidator.hasUnpromptedClientCallJargon(
            responseText: fullText,
            question: request.turn.text
        ) || ResponseQualityValidator.hasSelfFocusedClientCallOpening(fullText)

        if violatesClientCallRules {
            AppLogger.ai.warning("Client-call response violated plain-language/opening rules. Attempting client-call retry.")
            if let retried = await qualityRetry(request: request, forcePlainLanguage: true),
               !ResponseQualityValidator.hasUnpromptedClientCallJargon(responseText: retried, question: request.turn.text),
               !ResponseQualityValidator.hasSelfFocusedClientCallOpening(retried) {
                fullText = retried
            }
        }

        if ResponseQualityValidator.hasSelfFocusedClientCallOpening(fullText) {
            fullText = Self.reframeClientCallOpening(fullText)
        }

        return fullText
    }

    private func applyDeterministicFinalGuards(
        _ initialText: String,
        request: StreamingGenerationRequest
    ) -> String {
        var fullText = initialText

        if request.profile.meetingType == .clientCall {
            fullText = Self.ensureClientCallClientFirst(fullText)
        }
        if request.profile.meetingType == .interview,
           request.turn.utteranceIntent == .question,
           request.turn.questionCategory != .smallTalk {
            fullText = Self.ensureInterviewMinimumDepth(fullText, question: request.turn.text, minWords: 55)
        }
        if Self.isAmbiguousFollowUpQuestion(request.turn.text) {
            fullText = Self.ensureAmbiguousFollowUpGrounded(fullText, priorResponse: responseHistory.last?.text)
        }

        return fullText
    }

    private func retryTextIntegrityIfNeeded(
        _ initialText: String,
        request: StreamingGenerationRequest
    ) async -> String {
        guard ResponseQualityValidator.hasTextIntegrityIssues(initialText) else { return initialText }

        AppLogger.ai.warning("Response contains merged-word/text-integrity artifacts. Attempting cleanup retry.")
        guard let retried = await qualityRetry(request: request, forceTextCleanup: true) else { return initialText }

        let sanitizedRetry = ResponseOutputSanitizer.sanitize(retried)
        return ResponseQualityValidator.hasTextIntegrityIssues(sanitizedRetry) ? initialText : sanitizedRetry
    }

    /// Truncate text to the last complete sentence for clean partial delivery.
    private nonisolated static func truncateToLastCompleteSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        // Find last sentence-ending punctuation
        let sentenceEnders: [Character] = [".", "!", "?"]
        if let lastIndex = trimmed.lastIndex(where: { sentenceEnders.contains($0) }) {
            return String(trimmed[...lastIndex])
        }

        // No sentence ender found — return as-is
        return trimmed
    }

    private func recoverIncompleteStream(
        prompt: String,
        systemInstruction: String,
        model: GeminiModel,
        temperature: Double,
        maxOutputTokens: Int
    ) async throws -> String? {
        AppLogger.ai.info("Issuing Gemini recovery request for incomplete streamed response")
        primaryRequestsThisSession += 1
        let recovered = try await apiClient.generateResponse(
            prompt: prompt,
            systemInstruction: systemInstruction,
            model: model,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens
        )

        return recovered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : recovered
    }

    /// Lightweight quality retry on the fallback (cheaper) model.
    /// Called when the primary response fails quality validation, before falling back to template.
    /// Returns the retried response text, or nil if the retry also fails.
    private func qualityRetry(
        prompt: String,
        systemInstruction: String,
        turn: ConversationTurn,
        primaryModel: GeminiModel,
        policy: AdaptiveResponsePolicy,
        temperature: Double,
        start: Date,
        responseId: UUID,
        forceRelevance: Bool = false,
        forcePlainLanguage: Bool = false,
        forceTextCleanup: Bool = false,
        forceContinuation: Bool = false
    ) async -> String? {
        await ResponseQualityRetryCoordinator(
            apiClient: apiClient,
            onRequestStarted: { [weak self] in self?.primaryRequestsThisSession += 1 }
        ).retry(
            ResponseQualityRetryRequest(
                prompt: prompt,
                systemInstruction: systemInstruction,
                turn: turn,
                primaryModel: primaryModel,
                policy: policy,
                temperature: temperature,
                forceRelevance: forceRelevance,
                forcePlainLanguage: forcePlainLanguage,
                forceTextCleanup: forceTextCleanup,
                forceContinuation: forceContinuation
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

        // Show user-facing error banner
        lastErrorMessage = error.userFacingMessage
        
        // Show explicit system error in the AI response bubble instead of generic fallback
        await deliverErrorResponse(for: turn, responseId: responseId, start: start, error: error)

        // Auto-dismiss error banner after 8 seconds
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.lastErrorMessage == error.userFacingMessage {
                self?.lastErrorMessage = nil
            }
        }
    }

    // MARK: - Error Fallback

    private func deliverErrorResponse(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date,
        error: AppError
    ) async {
        let profile = ProfileManager.shared.activeProfile
        let fallback = Self.fallbackTextForInvalidOutput(turn: turn)
        let msg = finalizedResponseText(for: turn, profile: profile, text: fallback)
        let response = AIResponse(
            id: responseId,
            text: msg,
            questionText: turn.text,
            model: .gemini25Flash,
            confidence: 0.0,
            questionCategory: turn.questionCategory,
            isTemplate: false,
            latencyMs: Int(Date().timeIntervalSince(start) * 1000)
        )
        await deliver(response: response, streaming: false)
    }

    // MARK: - Template Fallback

    private func deliverTemplateResponse(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date
    ) async {
        let template = templates.findBestMatch(for: turn.text)
        let answerText = template?.answer ?? "I'd be happy to discuss that. Could you give me just a moment to gather my thoughts?"
        let profile = ProfileManager.shared.activeProfile
        let finalizedText = finalizedResponseText(for: turn, profile: profile, text: answerText)

        let response = AIResponse(
            id: responseId,
            text: finalizedText,
            questionText: turn.text,
            model: .gemini25Flash,
            confidence: template != nil ? Float(template!.confidence) : 0.3,
            questionCategory: turn.questionCategory,
            isTemplate: true,
            latencyMs: Int(Date().timeIntervalSince(start) * 1000)
        )
        await deliver(response: response, streaming: false)
    }

    // MARK: - Response Delivery

    private func finalizedResponseText(for turn: ConversationTurn, profile: UserProfile, text: String) -> String {
        Self.finalizedResponseTextForDelivery(
            for: turn,
            profile: profile,
            text: text,
            priorResponse: responseHistory.last?.text
        )
    }

    nonisolated static func finalizedResponseTextForDelivery(
        for turn: ConversationTurn,
        profile: UserProfile,
        text: String,
        priorResponse: String?
    ) -> String {
        let rawInvalid = isInvalidGeneratedOutput(text)
        var output = ResponseOutputSanitizer.sanitize(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if rawInvalid || isInvalidGeneratedOutput(output) {
            output = fallbackTextForInvalidOutput(turn: turn)
        }
        if profile.meetingType == .clientCall {
            output = Self.ensureClientCallClientFirst(output)
            output = Self.ensureClientCallPlainLanguage(output, question: turn.text)
        }
        if profile.meetingType == .interview,
           turn.utteranceIntent == .question,
           turn.questionCategory != .smallTalk {
            output = Self.ensureInterviewMinimumDepth(output, question: turn.text, minWords: 55)
        }
        if Self.isAmbiguousFollowUpQuestion(turn.text) {
            output = Self.ensureAmbiguousFollowUpGrounded(output, priorResponse: priorResponse)
        }
        return output
    }

    nonisolated static func fallbackTextForInvalidOutput(turn: ConversationTurn) -> String {
        if AdaptiveResponsePolicy.isReflectiveFollowUp(turn.text) {
            return "I'm happy to dive deeper into any of these areas. What would be most helpful to explore next?"
        }

        let lowered = turn.text.lowercased()
        if turn.questionCategory == .roleplay ||
            lowered.contains("pretend") ||
            lowered.contains("role-play") ||
            lowered.contains("unhappy customer") ||
            lowered.contains("customer who's unhappy") {
            return """
            I would start by acknowledging the concern clearly and calmly, then ask one or two questions to understand what went wrong from the customer's point of view. I would avoid defending the product too early. Once I understood the impact, I would restate the issue, offer the next concrete step, and set a clear follow-up expectation so the customer feels heard and sees progress.
            """
        }

        if turn.questionCategory == .technical {
            return "I would first clarify the constraints and the expected outcome, then isolate the biggest risk before proposing a solution. From there I would explain the trade-offs, validate the approach with a small test or measurement, and communicate the next step clearly so the team can move forward without guessing."
        }

        return "I'd be happy to dig into that — give me just a moment."
    }

    nonisolated static func isInvalidGeneratedOutput(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let patterns = [
            #"^\s*error:"#,
            #"^\s*\[[A-Z0-9_ -]*(ERROR|FAILED|FAILURE|TIMEOUT|RATE_LIMIT)[A-Z0-9_ -]*\]\s*:"#,
            #"^\s*:?\s*No response from .*API"#,
            #"^\s*:?\s*Request failed:"#,
            #"^\s*:?\s*API Error:"#,
            #"^\s*:?\s*Gemini API Error:"#
        ]

        return patterns.contains { pattern in
            trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    private func deliver(response: AIResponse, streaming: Bool) async {
        // Force the UI to have the definitive final text so that cache hits,
        // speculative hits, and recovered responses (which didn't stream)
        // are correctly driven through the word-reveal animation.
        let deliveredPreviewText = ResponseStreamingPreviewPolicy.normalizedStreamingPreviewText(
            ResponsePreviewText(rawValue: response.text)
        )
        streamingText = deliveredPreviewText

        currentResponse = response
        responseHistory.append(response)
        isGenerating = false
        streamingQuestionText = nil
        
        // Calculate dynamic delay based on word count (8ms per word + buffer)
        let wordCount = deliveredPreviewText.split(whereSeparator: { $0.isWhitespace }).count
        let revealMs = wordCount * 6
        let totalDelay = min(max(revealMs + 400, 1000), 10000)

        // Clear streamingText AFTER the word-reveal animation completes.
        // We track this task to ensure we don't accidentally wipe a new incoming stream.
        let deliveredText = deliveredPreviewText
        clearStreamingTask?.cancel()
        clearStreamingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(totalDelay))
                guard !Task.isCancelled else { return }
                // Only clear if this task still corresponds to the latest delivered text
                // and no newer generation has started.
                guard !self.isGenerating,
                      self.streamingQuestionText == nil,
                      self.streamingText == deliveredText else {
                    return
                }
                self.streamingText = ""
            } catch {}
        }
        selectedAlternativeIndex = 0
        questionsAnswered += 1
        updateCostEstimate()

        // Register the AI response in conversation history so follow-up anchor
        // injection can reference the actual previous answer (not a user turn).
        let aiTurn = ConversationTurn(
            id: response.id,
            speaker: .ai,
            text: response.text,
            confidence: response.confidence,
            questionCategory: response.questionCategory
        )
        context.addTurn(aiTurn)

        scheduleUsageRefresh()

        EventBus.shared.publish(.responseComplete(response))
        AppLogger.ai.info("Response delivered: \(response.latencyMs, privacy: .public)ms confidence=\(response.confidence, privacy: .public) template=\(response.isTemplate, privacy: .public)")
    }

    // MARK: - Intent Bubble Response

    /// Generate a follow-up response based on a user-selected interaction intent.
    /// Uses FlashLite model for cheapest cost (1 credit). Replaces the current displayed response.
    public func generateIntentResponse(intent: InteractionIntent) {
        guard isOnline,
              !isGenerating,
              !isGeneratingIntent,
              let lastResponse = displayedResponse,
              let lastTurn = latestInterviewerTurn,
              SubscriptionService.shared.canStartBillableRequest,
              SubscriptionService.shared.canPerformAction("intentBubble"),
              SubscriptionService.shared.canTapIntentBubble else {
            return
        }

        isGeneratingIntent = true
        streamingText = ""
        SubscriptionService.shared.recordAction("intentBubble")
        SubscriptionService.shared.recordIntentBubbleTap()
        SubscriptionService.shared.addPendingCredits(Double(AppConfig.creditCostIntentBubble))
        SubscriptionService.shared.recordSessionUsage(credits: Double(AppConfig.creditCostIntentBubble))

        let responseId = UUID()
        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: lastTurn, profile: profile)
        let systemInstruction = context.buildSystemInstruction()
        let temperature = Self.temperatureForMeetingType(profile.meetingType)

        let intentPrompt = """
        CURRENT RESPONSE MODE:
        \(context.buildAdaptiveResponseGuidance(for: lastTurn, policy: policy))

        Original question: \(lastTurn.text)

        Your previous response:
        \(lastResponse.text)

        \(intent.promptInstruction)
        """

        EventBus.shared.publish(.responseGenerationStarted(responseId: responseId))

        generationTask = Task { [weak self] in
            guard let self else { return }
            let start = Date()
            do {
                let text = try await self.apiClient.generateResponse(
                    prompt: intentPrompt,
                    systemInstruction: systemInstruction,
                    model: AppConfig.fallbackGeminiModel,
                    temperature: min(temperature + 0.05, 1.0),
                    maxOutputTokens: policy.maxOutputTokens
                )
                let usage = await self.apiClient.consumeLatestTokenUsage()
                let inputTokens = usage?.promptTokenCount ?? 0
                let outputTokens = usage?.candidatesTokenCount ?? 0
                self.inputTokensThisSession += inputTokens
                self.outputTokensThisSession += outputTokens

                let response = AIResponse(
                    id: responseId,
                    text: text,
                    questionText: lastTurn.text,
                    model: AppConfig.fallbackGeminiModel,
                    confidence: 0.80,
                    questionCategory: lastTurn.questionCategory,
                    inputTokens: inputTokens,
                    outputTokens: outputTokens,
                    latencyMs: Int(Date().timeIntervalSince(start) * 1000)
                )
                await self.deliver(response: response, streaming: false)
            } catch is CancellationError {
                // Normal cancellation — user spoke or new question arrived
            } catch {
                AppLogger.ai.warning("Intent bubble generation failed: \(error.localizedDescription)")
            }
            await MainActor.run { self.isGeneratingIntent = false }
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

        alternativeErrorMessage = nil
        requestAlternativeGeneration(for: turn, primary: primary)
    }

    /// Generate 2 alternative answers in background for carousel display.
    private func generateAlternatives(for turn: ConversationTurn, primary: String) async throws -> [AIResponse] {
        guard alternatives.isEmpty else { return [] }
        guard !primary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }

        let profile = ProfileManager.shared.activeProfile
        let policy = Self.responsePolicy(for: turn, profile: profile)
        let systemInstruction = context.buildSystemInstruction()
        let promptBase = context.buildPrompt(for: turn, policy: policy)
        let temperature = Self.temperatureForMeetingType(profile.meetingType)

        alternativeRequestsThisSession += 1
        // Ask for two distinct alternative responses, separated by ---
        // Using prose instruction rather than rigid format tags to avoid
        // structural leakage into the generated text.
        let batchPrompt = """
        \(promptBase)

        Write two different responses to the above — each taking a slightly different angle, emphasis, or approach, but both equally genuine and strong. Separate them with exactly three dashes on their own line: ---
        Do not number them, label them, or add any preamble. Just the two responses separated by ---.
        """

        let response = try await apiClient.generateResponse(
            prompt: batchPrompt,
            systemInstruction: systemInstruction,
            model: .gemini25FlashLite,
            temperature: min(temperature + 0.1, 1.0),
            maxOutputTokens: 768
        )

        var alts: [AIResponse] = []
        let parts = ResponseAlternativeParser(response: response).validated()

        for altText in parts where !altText.isEmpty && altText != primary {
            let alt = AIResponse(
                text: altText,
                questionText: turn.text,
                model: .gemini25FlashLite,
                confidence: 0.72,
                questionCategory: turn.questionCategory
            )
            alts.append(alt)
            if alts.count >= 2 { break }
        }

        return alts
    }

    private func requestAlternativeGeneration(for turn: ConversationTurn, primary: String) {
        guard alternatives.isEmpty else { return }

        alternativesRequestID += 1
        let requestID = alternativesRequestID

        alternativesTask?.cancel()
        isGeneratingAlternatives = true

        alternativesTask = Task { [weak self] in
            guard let self else { return }

            defer {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard self.alternativesRequestID == requestID else { return }
                    self.isGeneratingAlternatives = false
                    self.alternativesTask = nil
                }
            }

            do {
                let generated = try await self.generateAlternatives(for: turn, primary: primary)
                guard !Task.isCancelled else { return }

                await MainActor.run {
                    guard self.alternativesRequestID == requestID else { return }
                    if generated.isEmpty {
                        self.alternativeErrorMessage = "No distinct alternatives available."
                        return
                    }

                    self.alternatives = generated
                    self.selectedAlternativeIndex = 0
                    self.alternativeErrorMessage = nil
                    if self.currentResponse == nil {
                        self.currentResponse = self.latestPrimaryResponse
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard self.alternativesRequestID == requestID else { return }
                    self.alternativeErrorMessage = "Couldn't load variants right now."
                }
            }
        }
    }

    private func resetAlternatives() {
        alternativesRequestID += 1
        alternativesTask?.cancel()
        alternativesTask = nil
        alternatives = []
        selectedAlternativeIndex = 0
        isGeneratingAlternatives = false
        alternativeErrorMessage = nil
    }

    // MARK: - P2: Carousel Navigation

    /// Cycle to the next alternative answer (wraps around).
    public func cycleToNextAlternative() {
        guard !alternatives.isEmpty else { return }
        selectedAlternativeIndex = (selectedAlternativeIndex + 1) % (alternatives.count + 1)
        if let selectedResponse = responseForSelectedAlternative() {
            currentResponse = selectedResponse
        }
    }

    /// Cycle to the previous alternative answer (wraps around).
    public func cycleToPreviousAlternative() {
        guard !alternatives.isEmpty else { return }
        let totalOptions = alternatives.count + 1
        selectedAlternativeIndex = (selectedAlternativeIndex - 1 + totalOptions) % totalOptions
        if let selectedResponse = responseForSelectedAlternative() {
            currentResponse = selectedResponse
        }
    }

    private func responseForSelectedAlternative() -> AIResponse? {
        guard selectedAlternativeIndex > 0 else { return responseHistory.last }

        let alternativeIndex = selectedAlternativeIndex - 1
        guard alternatives.indices.contains(alternativeIndex) else { return nil }
        return alternatives[alternativeIndex]
    }

    nonisolated static func streamIdleTimeout(for model: GeminiModel) -> TimeInterval {
        switch model {
        case .gemini25FlashLite, .gemini25Flash, .gemini2Flash, .gemini3Flash:
            return min(AppConfig.streamIdleTimeoutSeconds, 2.2)
        case .gemini25Pro, .gemini3Pro:
            return min(max(AppConfig.streamIdleTimeoutSeconds, 3.2), 4.2)
        }
    }

    nonisolated static func streamAbortTimeout(for model: GeminiModel) -> TimeInterval {
        switch model {
        case .gemini25FlashLite, .gemini25Flash, .gemini2Flash, .gemini3Flash:
            return min(AppConfig.streamAbortTimeoutSeconds, 10.0)
        case .gemini25Pro, .gemini3Pro:
            return min(max(AppConfig.streamAbortTimeoutSeconds, 12.0), 14.0)
        }
    }

    nonisolated static func streamTimeoutMinCharacters(for model: GeminiModel) -> Int {
        switch model {
        case .gemini25FlashLite:
            return 16
        case .gemini25Flash, .gemini2Flash, .gemini3Flash:
            return 24
        case .gemini25Pro, .gemini3Pro:
            return 32
        }
    }

    nonisolated static func shouldArmStreamTimeout(
        textLength: Int,
        hasRenderedPreview: Bool,
        model: GeminiModel
    ) -> Bool {
        if textLength >= streamTimeoutMinCharacters(for: model) {
            return true
        }

        guard hasRenderedPreview else { return false }

        let visiblePreviewMinimum: Int
        switch model {
        case .gemini25FlashLite:
            visiblePreviewMinimum = 4
        case .gemini25Flash, .gemini2Flash, .gemini3Flash:
            visiblePreviewMinimum = 6
        case .gemini25Pro, .gemini3Pro:
            visiblePreviewMinimum = 10
        }

        return textLength >= visiblePreviewMinimum
    }

    nonisolated static func shouldAcceptRefinedReplacement(
        original: String,
        refined: String,
        question: String,
        expectedLanguage: String?
    ) -> Bool {
        let originalTrimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let refinedTrimmed = refined.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !originalTrimmed.isEmpty, !refinedTrimmed.isEmpty else { return false }

        // Always accept when original is clearly degraded.
        if ResponseQualityValidator.isLikelyCutOff(originalTrimmed) ||
            ResponseQualityValidator.isLikelyGenericOffTopic(originalTrimmed, question: question, expectedLanguage: expectedLanguage) {
            return true
        }

        // For otherwise coherent streamed answers, reject drastic rewrites that
        // would visibly "change the answer" after the user already read it.
        let similarity = jaccardWordSimilarity(originalTrimmed, refinedTrimmed)
        return similarity >= 0.55
    }

    nonisolated static func shouldUseTemplateFallback(for error: AppError, isOnline: Bool) -> Bool {
        error.requiresOfflineFallback || !isOnline
    }

    nonisolated static func isAmbiguousFollowUpQuestion(_ text: String) -> Bool {
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered.contains("other thing") ||
            lowered.contains("what about the other") ||
            lowered == "and?" ||
            lowered == "so?" ||
            lowered == "what about that?"
    }

    nonisolated static func ensureInterviewMinimumDepth(_ text: String, question: String, minWords: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        guard words < minWords else { return trimmed }

        let questionHint = question.lowercased().contains("distributed")
            ? "In practice, I focus on keeping distributed components observable, failure-tolerant, and easy for the team to operate."
            : "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details."
        return "\(trimmed) \(questionHint)"
    }

    nonisolated static func ensureAmbiguousFollowUpGrounded(_ text: String, priorResponse: String?) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        if words >= 14 && trimmed.lowercased().contains("other") {
            return trimmed
        }

        let priorSnippet: String
        if let prior = priorResponse, !prior.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let sentence = prior.split(whereSeparator: { ".!?".contains($0) }).first.map(String.init) ?? prior
            priorSnippet = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            priorSnippet = "the previous point"
        }

        return "The other thing I'd add is a practical follow-through on \(priorSnippet.lowercased()): define the next step, owner, and success signal so it translates into action."
    }

    nonisolated static func ensureClientCallClientFirst(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let firstSentence = trimmed
            .split(whereSeparator: { ".!?".contains($0) })
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalizedFirst = firstSentence
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")

        let startsSelfFocused = normalizedFirst.hasPrefix("i ") ||
            normalizedFirst.hasPrefix("i'") ||
            normalizedFirst.hasPrefix("my ") ||
            normalizedFirst.hasPrefix("in my experience")

        guard startsSelfFocused else { return trimmed }
        return reframeClientCallOpening(trimmed)
    }

    nonisolated static func ensureClientCallPlainLanguage(_ text: String, question: String) -> String {
        var output = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return output }

        let prompt = question.lowercased()

        func replace(_ pattern: String, with replacement: String, allowedBy allowedTerms: [String]) {
            guard !allowedTerms.contains(where: { prompt.contains($0.lowercased()) }) else { return }
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            let range = NSRange(output.startIndex..., in: output)
            output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: replacement)
        }

        replace(#"\blow[- ]latency\b"#, with: "fast", allowedBy: ["latency"])
        replace(#"\bhigh[- ]throughput\b"#, with: "high-capacity", allowedBy: ["throughput"])
        replace(#"\bmicroservices architecture\b"#, with: "a set of smaller services", allowedBy: ["microservices"])
        replace(#"\bdistributed tracing\b"#, with: "request tracking", allowedBy: ["distributed tracing"])
        replace(#"\bevent[- ]driven\b"#, with: "event-based", allowedBy: ["event-driven"])
        replace(#"\bmicroservices\b"#, with: "smaller services", allowedBy: ["microservices"])
        replace(#"\bkafka\b"#, with: "the message system", allowedBy: ["kafka"])
        replace(#"\bkubernetes\b"#, with: "the hosting setup", allowedBy: ["kubernetes"])
        replace(#"\bredis\b"#, with: "the fast cache", allowedBy: ["redis"])
        replace(#"\bcassandra\b"#, with: "the data store", allowedBy: ["cassandra"])
        replace(#"\bgraphql\b"#, with: "the query layer", allowedBy: ["graphql"])
        replace(#"\blatency\b"#, with: "response time", allowedBy: ["latency"])
        replace(#"\bthroughput\b"#, with: "traffic capacity", allowedBy: ["throughput"])
        replace(#"\bsharding\b"#, with: "data splitting", allowedBy: ["sharding"])
        replace(#"\bcqrs\b"#, with: "separate read and write paths", allowedBy: ["cqrs"])
        replace(#"\bsaga\b"#, with: "multi-step recovery plan", allowedBy: ["saga"])
        replace(#"\bgrpc\b"#, with: "service-to-service calls", allowedBy: ["grpc"])
        replace(#"\bterraform\b"#, with: "the infrastructure setup", allowedBy: ["terraform"])
        replace(#"\bhelm\b"#, with: "deployment packaging", allowedBy: ["helm"])
        replace(#"\bistio\b"#, with: "service traffic controls", allowedBy: ["istio"])

        return output
    }

    nonisolated static func reframeClientCallOpening(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let opener = "Absolutely — the key thing for your situation is keeping the outcome practical and reliable."
        if let firstStop = trimmed.firstIndex(where: { ".!?".contains($0) }) {
            let remainderStart = trimmed.index(after: firstStop)
            let remainder = trimmed[remainderStart...].trimmingCharacters(in: .whitespacesAndNewlines)
            if remainder.isEmpty {
                return opener
            }
            return "\(opener) \(remainder)"
        }
        return opener
    }

    func replaceStateForTesting(
        currentResponse: AIResponse?,
        responseHistory: [AIResponse],
        alternatives: [AIResponse] = [],
        selectedAlternativeIndex: Int = 0,
        alternativeErrorMessage: String? = nil,
        isGenerating: Bool = false,
        isGeneratingAlternatives: Bool = false,
        latestInterviewerTurn: ConversationTurn? = nil,
        isOnline: Bool = true
    ) {
        self.currentResponse = currentResponse
        self.responseHistory = responseHistory
        self.alternatives = alternatives
        self.selectedAlternativeIndex = selectedAlternativeIndex
        self.alternativeErrorMessage = alternativeErrorMessage
        self.isGenerating = isGenerating
        self.isGeneratingAlternatives = isGeneratingAlternatives
        self.latestInterviewerTurn = latestInterviewerTurn
        self.isOnline = isOnline
        self.streamingText = ""
    }

    // MARK: - Cost Tracking

    private func updateCostEstimate() {
        let billingModel = selectedPrimaryModel()
        let inputCost  = Double(inputTokensThisSession)  / 1_000_000 * billingModel.inputCostPerMillionTokens
        let outputCost = Double(outputTokensThisSession) / 1_000_000 * billingModel.outputCostPerMillionTokens
        sessionCost = inputCost + outputCost
    }

    private func selectedPrimaryModel() -> GeminiModel {
        let selected = UserDefaults.standard.string(forKey: "selectedModel")
        return SubscriptionService.shared.effectiveModel(from: selected)
    }

    /// Selects a cost-optimized model for simple question categories.
    /// Uses the cheaper flash-lite model for small talk, fillers, and acknowledgements
    /// while preserving the user's selected model for substantive questions.
    private func costOptimizedModel(for turn: ConversationTurn) -> GeminiModel {
        let simpleCategories: Set<QuestionCategory> = [.smallTalk, .unknown]
        let simpleIntents: Set<UtteranceIntent> = [.filler, .acknowledgement, .scheduling]

        if simpleCategories.contains(turn.questionCategory) || simpleIntents.contains(turn.utteranceIntent) {
            if SubscriptionService.shared.isModelAllowed(.gemini25FlashLite) {
                return .gemini25FlashLite
            }
        }
        return selectedPrimaryModel()
    }

    private static func estimateTokens(in text: String, languageCode: String?) -> Int {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }

        let normalized = (languageCode ?? "en").lowercased()
        let divisor: Double
        if cjkLanguageCodes.contains(normalized) {
            divisor = 1.5
        } else if denseLanguageCodes.contains(normalized) {
            divisor = 2.2
        } else {
            divisor = 4.0
        }

        return max(1, Int(ceil(Double(text.count) / divisor)))
    }

    // MARK: - Session Management

    /// Save the current session to persistent storage without clearing state.
    /// Call this right after generating the report so `currentReport` is still available.
    /// Safe to call multiple times — only the first call persists.
    private var sessionSaved = false

    public func saveCurrentSession() {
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
            SessionStore.shared.saveSession(turns: allTurns, profileName: activeProfileName, report: report)
            sessionSaved = true
        }
    }

    public func startNewSession() {
        // Save if not already saved (e.g. called from New Session menu without stopping first)
        saveCurrentSession()

        context.clear()
        latestInterviewerTurn = nil
        currentResponse = nil
        responseHistory.removeAll()
        streamingText = ""
        resetAlternatives()
        isGenerating = false
        isGeneratingIntent = false
        streamingQuestionText = nil
        inputTokensThisSession = 0
        outputTokensThisSession = 0
        primaryRequestsThisSession = 0
        alternativeRequestsThisSession = 0
        sessionCost = 0
        questionsAnswered = 0
        generationTask?.cancel()
        clearStreamingTask?.cancel()
        clearStreamingTask = nil
        usageRefreshTask?.cancel()
        usageRefreshTask = nil
        sessionSaved = false
        Task {
            await PrefetchManager.shared.clearSuggestions()
        }
        AppLogger.app.info("ResponseManager: new session started")
    }

    /// Restore responses from a snapshot (undo support).
    public func restoreResponses(_ responses: [AIResponse]) {
        responseHistory = responses
        currentResponse = responses.last
        questionsAnswered = responses.count
        selectedAlternativeIndex = 0
        AppLogger.app.info("ResponseManager: restored \(responses.count) responses")
    }

    private func scheduleUsageRefresh() {
        usageRefreshTask?.cancel()
        usageRefreshTask = Task { [weak self] in
            // First refresh: catch fast DB writes (edge function usually completes in ~1s)
            try? await Task.sleep(for: .seconds(2.5))
            guard let self, !Task.isCancelled else { return }
            await SubscriptionService.shared.refresh()

            // Second refresh: catch slow writes or cold-start edge function latency
            try? await Task.sleep(for: .seconds(4.0))
            guard !Task.isCancelled else { return }
            await SubscriptionService.shared.refresh()

            await MainActor.run { [weak self] in
                self?.usageRefreshTask = nil
            }
        }
    }

    // MARK: - Helpers

    private var isUsable: Bool { !streamingText.isEmpty || currentResponse != nil }

    // MARK: - Meeting-Type Temperature

    nonisolated static func temperatureForMeetingType(_ meetingType: MeetingType) -> Double {
        switch meetingType {
        case .interview:
            return 0.40  // Precise but not robotic — slight variation for naturalness
        case .meeting:
            return 0.40  // Professional and clear, some room for natural phrasing
        case .clientCall:
            return 0.35  // Empathetic but precise — controlled warmth
        case .presentation:
            return 0.30  // Clear and structured — lower variance
        case .casual:
            return 0.55  // Relaxed, think-out-loud energy
        case .brainstorming:
            return 0.65  // Generative — high variety is the point
        case .unknown:
            return 0.45  // Safe middle ground
        }
    }

    private static func responsePolicy(for turn: ConversationTurn, profile: UserProfile) -> AdaptiveResponsePolicy {
        AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
    }
}
