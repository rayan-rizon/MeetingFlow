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
    @Published public private(set) var isGenerating: Bool = false
    @Published public private(set) var responseHistory: [AIResponse] = []
    @Published public private(set) var alternatives: [AIResponse] = []
    @Published public private(set) var sessionCost: Double = 0.0
    @Published public private(set) var isOnline: Bool = true
    @Published public private(set) var questionsAnswered: Int = 0
    @Published public private(set) var isGeneratingAlternatives: Bool = false
    /// P2: Tracks which alternative the user is currently viewing (0 = primary).
    @Published public var selectedAlternativeIndex: Int = 0

    /// Convenience accessor for the first alternative response.
    public var alternativeResponse: AIResponse? { alternatives.first }

    // MARK: - Singleton

    public static let shared = ResponseManager()
    private init() {
        // Intentionally empty — subscriptions are deferred to first use via setupIfNeeded().
        // This avoids a heavy EventBus cascade that blocked the main thread at cold launch.
    }

    // MARK: - Private

    // All singletons are lazy so no heavy init happens before they're needed.
    private lazy var context   = ConversationContextManager.shared
    private lazy var cache     = ResponseCache.shared
    private lazy var templates = TemplateLibrary.shared
    private lazy var apiClient = GeminiAPIClient.shared
    private var cancellables   = Set<AnyCancellable>()

    /// Guards against duplicate subscription setup.
    private var isSetUp = false

    /// Deferred setup — called on first real work (session start or manual generate).
    public func setupIfNeeded() {
        guard !isSetUp else { return }
        isSetUp = true
        subscribeToTranscriptions()
        monitorNetworkStatus()
        AppLogger.app.info("ResponseManager: lazy setup complete")
    }
    private var generationTask: Task<Void, Never>?
    private var alternativesTask: Task<Void, Never>?
    private var alternativesRequestID: Int = 0
    private var inputTokensThisSession  = 0
    private var outputTokensThisSession = 0
    private var latestInterviewerTurn: ConversationTurn?

    // MARK: - Setup

    private func subscribeToTranscriptions() {
        EventBus.shared.subscribeToTranscriptions { [weak self] turn in
            guard let self else { return }
            Task { @MainActor in
                self.context.addTurn(turn)
                
                // If candidate speaks, cancel active AI generation to avoid talking over them
                if turn.speaker == .candidate && self.isGenerating {
                    AppLogger.ai.info("🛑 Candidate spoke. Cancelling active generation.")
                    self.generationTask?.cancel()
                    self.isGenerating = false
                    self.streamingText = ""
                }
                
                await self.generateResponse(for: turn)
            }
        }
        .store(in: &cancellables)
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
        setupIfNeeded()
        guard let lastTurn = context.history.last(where: { $0.speaker == .interviewer }),
              !isGenerating,
              isOnline else { return }
        latestInterviewerTurn = lastTurn
        resetAlternatives()
        
        // Temporarily remove from cache to ensure fresh hit
        Task {
            await cache.clearAll() // Or a specific remove method if available
        }
        
        let responseId = UUID()
        isGenerating = true
        streamingText = ""
        currentResponse = nil
        EventBus.shared.publish(.responseGenerationStarted(responseId: responseId))
        
        generationTask = Task {
            let prompt = context.buildPrompt(for: lastTurn.text)
            let systemInstruction = context.buildSystemInstruction()
            let profile = ProfileManager.shared.activeProfile
            let start = Date()
            
            do {
                let model = AppConfig.primaryGeminiModel
                let altText = try await apiClient.generateResponse(
                    prompt: prompt + "\n\n[Give a different, equally good alternative answer. Be creative.]",
                    systemInstruction: systemInstruction,
                    model: model,
                    temperature: 0.85,
                    maxOutputTokens: profile.length.maxOutputTokens
                )
                
                let response = AIResponse(
                    id: responseId,
                    text: altText,
                    model: model,
                    confidence: 0.85,
                    questionCategory: lastTurn.questionCategory,
                    latencyMs: Int(Date().timeIntervalSince(start) * 1000)
                )
                
                await deliver(response: response, streaming: false)
                
            } catch let error as AppError {
                await deliverErrorResponse(for: lastTurn, responseId: responseId, start: start, error: error)
            } catch {
                let appError = AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
                await deliverErrorResponse(for: lastTurn, responseId: responseId, start: start, error: appError)
            }
        }
    }

    public func generateResponse(for turn: ConversationTurn) async {
        setupIfNeeded()
        // Only respond to interviewer questions
        guard turn.speaker == .interviewer, turn.isUsable else { 
            return 
        }

        generationTask?.cancel()
        latestInterviewerTurn = turn

        isGenerating = true
        streamingText = ""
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

        do {
            // 1. Cache lookup FIRST (instant — no delay for cached responses)
            let cacheKey = turn.text
            if let cached = await cache.get(key: cacheKey) {
                await PerformanceProfiler.shared.recordCacheAccess(hit: true)
                let response = AIResponse(
                    id: responseId,
                    text: cached.answer,
                    questionText: turn.text,
                    model: GeminiModel(rawValue: cached.model) ?? .gemini25Flash,
                    confidence: cached.confidence,
                    questionCategory: QuestionCategory(rawValue: cached.questionCategory) ?? .unknown,
                    latencyMs: Int(Date().timeIntervalSince(start) * 1000)
                )
                await deliver(response: response, streaming: false)
                if Self.shouldAutoGenerateAlternatives(for: turn.questionCategory) {
                    requestAlternativeGeneration(for: turn, primary: cached.answer)
                }
                AppLogger.ai.info("Cache HIT — skipped delay & API call")
                return
            }
            await PerformanceProfiler.shared.recordCacheAccess(hit: false)

            // 2. Offline template fallback
            if !isOnline {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
                return
            }

            // 4. Live Gemini streaming
            try Task.checkCancellation()
            await streamFromGemini(for: turn, responseId: responseId, start: start)

        } catch is CancellationError {
            isGenerating = false
        } catch let error as AppError {
            AppLogger.logError(error, context: "ResponseManager.generate", logger: AppLogger.ai)
            if error.requiresOfflineFallback || !isOnline {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
            } else {
                await deliverErrorResponse(for: turn, responseId: responseId, start: start, error: error)
            }
        } catch {
            AppLogger.logError(error, context: "ResponseManager.generate", logger: AppLogger.ai)
            if !isOnline {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
            } else {
                let appError = AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
                await deliverErrorResponse(for: turn, responseId: responseId, start: start, error: appError)
            }
        }
    }

    // MARK: - Streaming from Gemini

    private func streamFromGemini(
        for turn: ConversationTurn,
        responseId: UUID,
        start: Date
    ) async {
        let systemInstruction = context.buildSystemInstruction()
        let prompt = context.buildPrompt(for: turn.text)
        let profile = ProfileManager.shared.activeProfile
        var fullText = ""

        do {
            let model = AppConfig.primaryGeminiModel
            let stream = await apiClient.streamResponse(
                prompt: prompt,
                systemInstruction: systemInstruction,
                model: model,
                maxOutputTokens: profile.length.maxOutputTokens
            )

            for try await token in stream {
                try Task.checkCancellation()
                fullText += token
                streamingText = fullText
                EventBus.shared.publish(.responseToken(token: token, responseId: responseId))
            }

            guard !fullText.isEmpty else {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
                return
            }

            let latencyMs = Int(Date().timeIntervalSince(start) * 1000)
            let estimatedInput = prompt.count / 4
            let estimatedOutput = fullText.count / 4
            inputTokensThisSession  += estimatedInput
            outputTokensThisSession += estimatedOutput

            let response = AIResponse(
                id: responseId,
                text: fullText,
                questionText: turn.text,
                model: model,
                confidence: 0.85,
                questionCategory: turn.questionCategory,
                inputTokens: estimatedInput,
                outputTokens: estimatedOutput,
                latencyMs: latencyMs
            )

            // Cache the result
            await cache.set(
                key: turn.text,
                answer: fullText,
                model: model,
                confidence: 0.85,
                category: turn.questionCategory
            )

            await deliver(response: response, streaming: false)

            // Phase 4: Record end-to-end latency
            await PerformanceProfiler.shared.record(.endToEndLatency, valueMs: Double(latencyMs))
            await PerformanceProfiler.shared.record(.apiLatency, valueMs: Double(latencyMs))

            if Self.shouldAutoGenerateAlternatives(for: turn.questionCategory) {
                requestAlternativeGeneration(for: turn, primary: fullText)
            }

            // Phase 4: Trigger intelligent prefetching for predicted follow-ups
            let historySnapshot = context.history
            let role = ProfileManager.shared.activeProfile.role
            Task.detached(priority: .utility) {
                await PrefetchManager.shared.prefetchFollowUps(
                    for: turn.text,
                    category: turn.questionCategory,
                    history: historySnapshot,
                    role: role
                )
            }

        } catch let error as AppError {
            AppLogger.logError(error, context: "ResponseManager.stream", logger: AppLogger.ai)
            if error.requiresOfflineFallback || !isOnline {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
            } else {
                await deliverErrorResponse(for: turn, responseId: responseId, start: start, error: error)
            }
        } catch {
            AppLogger.logError(error, context: "ResponseManager.stream", logger: AppLogger.ai)
            if !isOnline {
                await deliverTemplateResponse(for: turn, responseId: responseId, start: start)
            } else {
                let appError = AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
                await deliverErrorResponse(for: turn, responseId: responseId, start: start, error: appError)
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
        let msg = "⚠️ \(error.localizedDescription)"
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

        let response = AIResponse(
            id: responseId,
            text: answerText,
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

    private func deliver(response: AIResponse, streaming: Bool) async {
        currentResponse = response
        responseHistory.append(response)
        streamingText = ""
        isGenerating = false
        questionsAnswered += 1
        updateCostEstimate()
        
        // Refresh usage summary from server to reflect the latest increment
        Task {
            await SubscriptionService.shared.refresh()
        }
        
        EventBus.shared.publish(.responseComplete(response))
        AppLogger.ai.info("Response delivered: \(response.latencyMs, privacy: .public)ms confidence=\(response.confidence, privacy: .public) template=\(response.isTemplate, privacy: .public)")
    }

    // MARK: - Alternative Generation (P2: Carousel)

    public nonisolated static func shouldAutoGenerateAlternatives(for category: QuestionCategory) -> Bool {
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

        requestAlternativeGeneration(for: turn, primary: primary)
    }

    /// Generate 2 alternative answers in background for carousel display.
    private func generateAlternatives(for turn: ConversationTurn, primary: String) async {
        guard alternatives.isEmpty else { return }
        guard !primary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let systemInstruction = context.buildSystemInstruction()
        let promptBase = context.buildPrompt(for: turn.text)
        let profile = ProfileManager.shared.activeProfile

        do {
            // Batch prompt requesting 2 different alternative answers
            let batchPrompt = """
            \(promptBase)

            [IMPORTANT: Generate exactly 2 different alternative answers to the question above.
            Each should be distinct in approach/angle but equally professional and confident.
            Format: A1: [first answer]\nA2: [second answer]]
            """

            let response = try await apiClient.generateResponse(
                prompt: batchPrompt,
                systemInstruction: systemInstruction,
                model: .gemini25FlashLite,
                temperature: 0.85,
                maxOutputTokens: profile.length.maxOutputTokens * 2
            )

            // Parse the two alternatives
            var alts: [AIResponse] = []
            let parts = parseAlternatives(response)

            for altText in parts where !altText.isEmpty && altText != primary {
                let alt = AIResponse(
                    text: altText,
                    model: .gemini25FlashLite,
                    confidence: 0.72,
                    questionCategory: turn.questionCategory
                )
                alts.append(alt)
                if alts.count >= 2 { break }
            }

            if !alts.isEmpty {
                await MainActor.run {
                    self.alternatives = alts
                    self.selectedAlternativeIndex = 0
                }
            }
        } catch {
            // Alternatives are best-effort; silently ignore failures
        }
    }

    private func requestAlternativeGeneration(for turn: ConversationTurn, primary: String) {
        guard alternatives.isEmpty else { return }

        alternativesRequestID += 1
        let requestID = alternativesRequestID

        alternativesTask?.cancel()
        isGeneratingAlternatives = true

        alternativesTask = Task { [weak self] in
            guard let self else { return }

            await self.generateAlternatives(for: turn, primary: primary)
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard self.alternativesRequestID == requestID else { return }
                self.isGeneratingAlternatives = false
                self.alternativesTask = nil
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
    }

    /// Parse "A1: ...\nA2: ..." format into individual answer strings.
    private func parseAlternatives(_ response: String) -> [String] {
        var results: [String] = []
        let lines = response.components(separatedBy: "\n")
        var currentAnswer = ""
        var inAnswer = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("A1:") || trimmed.hasPrefix("A2:") {
                if inAnswer && !currentAnswer.isEmpty {
                    results.append(currentAnswer.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                let prefixLen = trimmed.hasPrefix("A1:") ? 3 : 3
                currentAnswer = String(trimmed.dropFirst(prefixLen))
                inAnswer = true
            } else if inAnswer {
                currentAnswer += "\n" + line
            }
        }
        if inAnswer && !currentAnswer.isEmpty {
            results.append(currentAnswer.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        // Fallback: if parsing fails, treat entire response as one alternative
        if results.isEmpty && !response.isEmpty {
            results.append(response)
        }

        return results
    }

    // MARK: - P2: Carousel Navigation

    /// Cycle to the next alternative answer (wraps around).
    public func cycleToNextAlternative() {
        guard !alternatives.isEmpty else { return }
        selectedAlternativeIndex = (selectedAlternativeIndex + 1) % (alternatives.count + 1)
        // Index 0 = primary, 1..N = alternatives
        if selectedAlternativeIndex == 0 {
            // Show primary
            if let primary = responseHistory.last {
                currentResponse = primary
            }
        } else {
            let altIdx = selectedAlternativeIndex - 1
            if altIdx < alternatives.count {
                currentResponse = alternatives[altIdx]
            }
        }
    }

    /// Cycle to the previous alternative answer (wraps around).
    public func cycleToPreviousAlternative() {
        guard !alternatives.isEmpty else { return }
        let totalOptions = alternatives.count + 1
        selectedAlternativeIndex = (selectedAlternativeIndex - 1 + totalOptions) % totalOptions
        if selectedAlternativeIndex == 0 {
            if let primary = responseHistory.last {
                currentResponse = primary
            }
        } else {
            let altIdx = selectedAlternativeIndex - 1
            if altIdx < alternatives.count {
                currentResponse = alternatives[altIdx]
            }
        }
    }

    // MARK: - Cost Tracking

    private func updateCostEstimate() {
        let inputCost  = Double(inputTokensThisSession)  / 1_000_000 * AppConfig.primaryGeminiModel.inputCostPerMillionTokens
        let outputCost = Double(outputTokensThisSession) / 1_000_000 * AppConfig.primaryGeminiModel.outputCostPerMillionTokens
        sessionCost = inputCost + outputCost
    }

    // MARK: - Session Management

    public func startNewSession() {
        setupIfNeeded()
        // Save current session before clearing
        var allTurns = context.history
        
        // Merge AI responses into the session as .ai turns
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
        
        // Sort by timestamp to interleave properly
        allTurns.sort { $0.timestamp < $1.timestamp }
        
        if !allTurns.isEmpty {
            Task {
                let activeProfileName = ProfileManager.shared.activeProfile.profileName
                SessionStore.shared.saveSession(turns: allTurns, profileName: activeProfileName)
            }
        }
        
        context.clear()
        latestInterviewerTurn = nil
        currentResponse = nil
        responseHistory.removeAll()
        streamingText = ""
        resetAlternatives()
        isGenerating = false
        inputTokensThisSession = 0
        outputTokensThisSession = 0
        sessionCost = 0
        questionsAnswered = 0
        generationTask?.cancel()
        AppLogger.app.info("ResponseManager: new session started")
    }

    // MARK: - Helpers

    private var isUsable: Bool { !streamingText.isEmpty || currentResponse != nil }
}
