import Foundation
import MeetingFlowCore   // Shared Rust core — prefetch prompts + response parsing

private struct FollowUpSuggestionCacheEntry {
    let suggestions: [String]
    let createdAt: Date

    var isExpired: Bool {
        Date().timeIntervalSince(createdAt) > AppConfig.followUpSuggestionCacheTTLSeconds
    }
}

private struct SilenceSuggestionCacheKey: Hashable {
    let conversation: String
    let profile: String
    let maxResults: Int
}

private struct SilenceSuggestionCacheEntry {
    let suggestions: [SilenceSuggestion]
    let createdAt: Date

    var isExpired: Bool {
        Date().timeIntervalSince(createdAt) > AppConfig.followUpSuggestionCacheTTLSeconds
    }
}

private enum SilenceSuggestionError: Error {
    case timeout
}

// MARK: - PrefetchManager

/// Orchestrates background pre-fetching of predicted follow-up answers.
/// After each response delivery, asks the model to generate
/// the next questions and pre-populates the `ResponseCache`.
///
/// Respects memory pressure and cancels in-flight prefetches on new questions.
public actor PrefetchManager {

    // MARK: - Singleton

    public static let shared = PrefetchManager(transport: LiveAnswerTransport())

    // MARK: - State

    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var isPaused: Bool = false
    private var latestSuggestions: [String] = []
    private var latestSilenceSuggestions: [SilenceSuggestion] = []
    private var latestFingerprint: SilenceSuggestionCacheKey?
    private var suggestionCache: [String: FollowUpSuggestionCacheEntry] = [:]
    private var silenceSuggestionCache: [SilenceSuggestionCacheKey: SilenceSuggestionCacheEntry] = [:]

    // Hit rate tracking
    private var totalPrefetched: Int = 0
    private var prefetchHits: Int = 0

    // MARK: - Dependencies

    private let cache = ResponseCache.shared
    private let transport: any AnswerTransport

    // MARK: - Init

    init(transport: any AnswerTransport) {
        self.transport = transport
    }

    // MARK: - Public API

    /// Prefetch likely follow-up answers after a question has been answered.
    /// P1: Uses batch API call to combine predictions into single request.
    public func prefetchFollowUps(
        for question: String,
        category: QuestionCategory,
        history: [ConversationTurn] = [],
        profile: UserProfile = .init()
    ) async {
        latestSuggestions = []

        guard !isPaused else {
            AppLogger.cache.debug("PrefetchManager: paused (memory pressure), skipping")
            return
        }

        guard HardwareInfo.current.canPrefetch else {
            AppLogger.cache.debug("PrefetchManager: device cannot prefetch, skipping")
            return
        }

        // Cancel any in-flight prefetches from previous question
        cancelAll()

        // P1: One cheap call generates grounded follow-up questions and their prefetched answers.
        let taskID = UUID()
        let task = Task.detached(priority: .utility) {
            await self.executeBatchPrefetch(
                taskID: taskID,
                sourceQuestion: question,
                category: category,
                history: history,
                profile: profile
            )
        }
        activeTasks[taskID] = task
    }

    /// Latest generated follow-up questions for the active conversation.
    public func getLatestSuggestions() -> [String] {
        latestSuggestions
    }

    /// Clear any cached suggestions when a new session starts.
    public func clearSuggestions() {
        latestSuggestions.removeAll()
        latestSilenceSuggestions.removeAll()
        latestFingerprint = nil
        suggestionCache.removeAll()
        silenceSuggestionCache.removeAll()
        cancelAll()
    }

    public func invalidateCurrentSuggestions() {
        latestSuggestions.removeAll()
        latestSilenceSuggestions.removeAll()
        latestFingerprint = nil
        cancelAll()
    }

    public func suggestionsForSilence(
        snapshot: FollowUpContextSnapshot,
        profile: UserProfile,
        maxResults: Int = AppConfig.prefetchMaxConcurrent
    ) async -> [SilenceSuggestion] {
        pruneSuggestionCache()

        guard snapshot.hasCandidateParticipation else {
            latestSilenceSuggestions = []
            latestFingerprint = nil
            return []
        }

        let fingerprint = SilenceSuggestionCacheKey(conversation: snapshot.fingerprint, profile: profile.cacheFingerprintSource, maxResults: maxResults)
        latestFingerprint = fingerprint

        if let cached = silenceSuggestionCache[fingerprint], !cached.isExpired {
            latestSilenceSuggestions = cached.suggestions
            return Array(cached.suggestions.prefix(maxResults))
        }

        latestSilenceSuggestions = []
        guard !isPaused, HardwareInfo.current.canPrefetch, maxResults > 0 else { return [] }

        do {
            let prompt = MeetingFlowCore.buildSilenceGenerationPrompt(
                snapshot: snapshot.toRust(), profile: profile.toRust(), maxResults: UInt32(maxResults))
            let result = try await generateSuggestions(prompt: prompt, profile: profile) {
                MeetingFlowCore.parseGeneratedSilenceSuggestions(response: $0).map { $0.toSwift() }
            }
            guard latestFingerprint == fingerprint else { return [] }
            let suggestions = Array(result.items.prefix(maxResults))
            latestSilenceSuggestions = suggestions
            silenceSuggestionCache[fingerprint] = SilenceSuggestionCacheEntry(suggestions: suggestions, createdAt: Date())
            return suggestions
        } catch {
            return []
        }
    }

    /// Record a prefetch hit (the prefetched answer was actually used).
    public func recordHit(for key: String) {
        prefetchHits += 1
        EventBus.shared.publish(.prefetchCompleted(questionKey: key, hit: true))
        Task {
            await PerformanceProfiler.shared.recordPrefetchResult(hit: true)
        }
    }

    /// Cancel all in-flight prefetch tasks.
    public func cancelAll() {
        for (_, task) in activeTasks {
            task.cancel()
        }
        activeTasks.removeAll()
    }

    /// Pause prefetching (called during memory pressure).
    public func pause() {
        isPaused = true
        cancelAll()
        AppLogger.cache.info("PrefetchManager: paused")
    }

    /// Resume prefetching.
    public func resume() {
        isPaused = false
        AppLogger.cache.info("PrefetchManager: resumed")
    }

    /// Drop the follow-up and silence suggestion caches.
    ///
    /// Deliberately *not* part of ``pause()``. These entries are small and each
    /// one re-costs an API call to rebuild, so they are worth keeping while the
    /// system is merely under warning-level pressure; only a critical event —
    /// where the alternative is being killed — justifies paying to refill them.
    public func clearSuggestionCaches() {
        suggestionCache.removeAll()
        silenceSuggestionCache.removeAll()
        latestSuggestions.removeAll()
        latestSilenceSuggestions.removeAll()
        latestFingerprint = nil
        AppLogger.cache.info("PrefetchManager: suggestion caches cleared")
    }

    /// Current prefetch hit rate as a percentage.
    public var hitRatePercent: Double {
        guard totalPrefetched > 0 else { return 0 }
        return Double(prefetchHits) / Double(totalPrefetched) * 100.0
    }

    // MARK: - Private

    /// P1: Batch prefetch — combines multiple predictions into a single API call.
    private func executeBatchPrefetch(
        taskID: UUID,
        sourceQuestion: String,
        category: QuestionCategory,
        history: [ConversationTurn],
        profile: UserProfile
    ) async {
        let start = Date()
        let snapshot = FollowUpContextAnalyzer.snapshot(from: history)

        do {
            let prompt = MeetingFlowCore.buildFollowUpGenerationPrompt(
                snapshot: snapshot.toRust(),
                profile: profile.toRust(),
                maxResults: UInt32(AppConfig.prefetchMaxConcurrent)
            )

            let result = try await generateSuggestions(prompt: prompt, profile: profile) {
                MeetingFlowCore.parseGeneratedFollowUps(response: $0).map { (question: $0.question, answer: $0.answer) }
            }
            try Task.checkCancellation()
            let effectiveItems = Array(result.items.prefix(AppConfig.prefetchMaxConcurrent))
            latestSuggestions = effectiveItems.map(\.question)

            var storedCount = 0
            for prediction in effectiveItems {
                guard !prediction.answer.isEmpty else { continue }

                let predictedTurn = ConversationTurn(
                    speaker: .interviewer,
                    text: prediction.question,
                    confidence: 1.0,
                    detectedLanguage: profile.interviewLanguage,
                    questionCategory: QuestionClassifier.shared.classify(prediction.question),
                    utteranceIntent: .question
                )
                let policy = AdaptiveResponsePolicy.resolve(for: predictedTurn, profile: profile)

                await cache.set(
                    question: prediction.question,
                    profile: profile,
                    category: predictedTurn.questionCategory,
                    policy: policy,
                    answer: prediction.answer,
                    model: result.model,
                    confidence: 0.7,
                    storedCategory: predictedTurn.questionCategory
                )
                totalPrefetched += 1
                storedCount += 1
            }

            if storedCount > 0 {
                await PerformanceProfiler.shared.recordPrefetchResult(hit: false, count: storedCount)
            }

            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            await PerformanceProfiler.shared.record(.prefetchLatency, valueMs: Double(elapsed))
            AppLogger.cache.info("PrefetchManager: refreshed \(effectiveItems.count, privacy: .public) follow-ups in \(elapsed, privacy: .public)ms")

        } catch is CancellationError {
            // Normal: cancelled because a new question arrived
        } catch {
            AppLogger.logError(error, context: "PrefetchManager.batchPrefetch", logger: AppLogger.cache)
        }

        // A finished cancelled task must never erase a newer in-flight task.
        activeTasks.removeValue(forKey: taskID)
    }

    /// Retry the same context with another provider; never substitute local text.
    private func generateSuggestions<Item: Sendable>(
        prompt: String,
        profile: UserProfile,
        parse: @Sendable (String) -> [Item]
    ) async throws -> (items: [Item], model: AIModel) {
        for model in [AppConfig.followUpGenerationModel, AppConfig.fallbackAIModel] {
            try Task.checkCancellation()
            do {
                let response = try await generateSuggestionResponse(prompt: prompt, profile: profile, model: model)
                try Task.checkCancellation()
                let items = parse(response)
                if !items.isEmpty { return (items, model) }
            } catch {
                try Task.checkCancellation()
                AppLogger.logError(error, context: "PrefetchManager.generateSuggestions", logger: AppLogger.cache)
            }
        }
        return ([], AppConfig.fallbackAIModel)
    }

    private func generateSuggestionResponse(prompt: String, profile: UserProfile, model: AIModel) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { [transport] in
                try await transport.generate(
                    prompt: prompt,
                    systemInstruction: MeetingFlowCore.followUpGenerationSystemInstruction(profile: profile.toRust()),
                    model: model,
                    temperature: 0.2,
                    maxOutputTokens: AppConfig.followUpGenerationMaxOutputTokens,
                    priority: .background
                ).text
            }
            group.addTask {
                let timeout = UInt64(AppConfig.followUpSuggestionAITimeoutSeconds * 1_000_000_000)
                try await Task.sleep(nanoseconds: timeout)
                throw SilenceSuggestionError.timeout
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { return "" }
            return first
        }
    }

    private func pruneSuggestionCache() {
        suggestionCache = suggestionCache.filter { !$0.value.isExpired }
        silenceSuggestionCache = silenceSuggestionCache.filter { !$0.value.isExpired }
    }
}
