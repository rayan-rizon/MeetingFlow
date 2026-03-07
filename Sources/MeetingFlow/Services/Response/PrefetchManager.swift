import Foundation

// MARK: - PrefetchManager

/// Orchestrates background pre-fetching of predicted follow-up answers.
/// After each response delivery, uses `FollowUpPredictor` to anticipate
/// the next questions and pre-populates the `ResponseCache`.
///
/// Respects memory pressure and cancels in-flight prefetches on new questions.
public actor PrefetchManager {

    // MARK: - Singleton

    public static let shared = PrefetchManager()

    // MARK: - State

    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var isPaused: Bool = false

    // Hit rate tracking
    private var totalPrefetched: Int = 0
    private var prefetchHits: Int = 0

    // MARK: - Dependencies

    private let predictor = FollowUpPredictor.shared
    private let cache = ResponseCache.shared
    private let apiClient = GeminiAPIClient.shared

    // MARK: - Init

    private init() {}

    // MARK: - Public API

    /// Prefetch likely follow-up answers after a question has been answered.
    /// P1: Uses batch API call to combine predictions into single request.
    public func prefetchFollowUps(
        for question: String,
        category: QuestionCategory,
        history: [ConversationTurn] = [],
        role: String = "Software Engineer"
    ) async {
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

        let predictions = predictor.predict(
            category: category,
            history: history,
            role: role,
            maxResults: AppConfig.prefetchMaxConcurrent
        )

        // Filter out already-cached predictions
        var uncachedPredictions: [(question: String, cacheKey: String)] = []
        for predicted in predictions {
            let cacheKey = await cache.normalize(predicted)
            if await cache.get(key: predicted) != nil {
                AppLogger.cache.debug("PrefetchManager: skip (cached): \(cacheKey.prefix(30), privacy: .public)")
                continue
            }
            uncachedPredictions.append((question: predicted, cacheKey: cacheKey))
        }

        guard !uncachedPredictions.isEmpty else { return }

        // P1: Batch multiple predictions into a single API call (saves rate limit slots)
        let task = Task.detached(priority: .utility) {
            await self.executeBatchPrefetch(predictions: uncachedPredictions, category: category)
        }
        activeTasks["batch"] = task
    }

    /// Record a prefetch hit (the prefetched answer was actually used).
    public func recordHit(for key: String) {
        prefetchHits += 1
        totalPrefetched = max(totalPrefetched, prefetchHits)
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

    /// Current prefetch hit rate as a percentage.
    public var hitRatePercent: Double {
        guard totalPrefetched > 0 else { return 0 }
        return Double(prefetchHits) / Double(totalPrefetched) * 100.0
    }

    // MARK: - Private

    /// P1: Batch prefetch — combines multiple predictions into a single API call.
    private func executeBatchPrefetch(
        predictions: [(question: String, cacheKey: String)],
        category: QuestionCategory
    ) async {
        let start = Date()
        let questions = predictions.map(\.question)

        do {
            // Build a single prompt with all questions
            let numberedQuestions = questions.enumerated()
                .map { "Q\($0.offset + 1): \($0.element)" }
                .joined(separator: "\n")

            let prompt = """
            You are an expert interview coach. For each question below, provide a concise, confident, professional answer.
            Format: Answer each as "A[number]: [answer]" on its own line. Keep each answer to 2-4 sentences.

            \(numberedQuestions)
            """

            let response = try await apiClient.generateResponse(
                prompt: prompt,
                model: .gemini25FlashLite,
                temperature: 0.4,
                maxOutputTokens: questions.count * 150  // ~150 tokens per answer
            )

            try Task.checkCancellation()

            // Parse batch response back into individual answers
            let answers = parseBatchResponse(response, count: questions.count)

            for (i, prediction) in predictions.enumerated() {
                let answer = i < answers.count ? answers[i] : response  // Fallback to full response
                guard !answer.isEmpty else { continue }

                await cache.set(
                    key: prediction.question,
                    answer: answer,
                    model: .gemini25FlashLite,
                    confidence: 0.7,
                    category: category
                )
                totalPrefetched += 1
            }

            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            await PerformanceProfiler.shared.record(.prefetchLatency, valueMs: Double(elapsed))
            AppLogger.cache.info("PrefetchManager: batch cached \(predictions.count, privacy: .public) answers in \(elapsed, privacy: .public)ms")

        } catch is CancellationError {
            // Normal: cancelled because a new question arrived
        } catch {
            AppLogger.logError(error, context: "PrefetchManager.batchPrefetch", logger: AppLogger.cache)
        }

        activeTasks.removeValue(forKey: "batch")
    }

    /// Parse a batch response like "A1: ...\nA2: ..." into individual answers.
    private func parseBatchResponse(_ response: String, count: Int) -> [String] {
        var answers = [String](repeating: "", count: count)
        let lines = response.components(separatedBy: "\n")
        var currentIndex = -1
        var currentAnswer = ""

        for line in lines {
            // Check if this line starts a new answer (A1:, A2:, etc.)
            for i in 0..<count {
                let prefix = "A\(i + 1):"
                if line.trimmingCharacters(in: .whitespaces).hasPrefix(prefix) {
                    // Save previous answer
                    if currentIndex >= 0 && currentIndex < count {
                        answers[currentIndex] = currentAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    currentIndex = i
                    currentAnswer = String(line.trimmingCharacters(in: .whitespaces).dropFirst(prefix.count))
                    break
                }
            }
            // If no match, append to current answer
            if currentIndex >= 0 {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.hasPrefix("A\(currentIndex + 1):") {
                    currentAnswer += "\n" + line
                }
            }
        }

        // Save last answer
        if currentIndex >= 0 && currentIndex < count {
            answers[currentIndex] = currentAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return answers
    }
}
