import Foundation

// MARK: - DeadLetterQueue

/// Queues failed API requests during transient network transitions for automatic retry.
/// Entries expire after a configurable timeout (default: 60s) to avoid stale context.
public actor DeadLetterQueue {

    // MARK: - Singleton

    public static let shared = DeadLetterQueue()

    // MARK: - Entry

    public struct Entry: Sendable {
        public let id: UUID
        public let prompt: String
        public let model: GeminiModel
        public let temperature: Double
        public let createdAt: Date
        public var retryCount: Int

        public var isExpired: Bool {
            Date().timeIntervalSince(createdAt) > AppConfig.deadLetterExpirySeconds
        }
    }

    // MARK: - State

    private var queue: [Entry] = []
    private var retryTask: Task<Void, Never>?

    // MARK: - Init

    private init() {}

    // MARK: - Enqueue

    /// Add a failed request to the dead letter queue.
    /// - Parameters:
    ///   - prompt: The original prompt that failed.
    ///   - model: The model that was being used.
    ///   - temperature: The generation temperature.
    public func enqueue(prompt: String, model: GeminiModel, temperature: Double) {
        // Prune expired entries first
        pruneExpired()

        let entry = Entry(
            id: UUID(),
            prompt: prompt,
            model: model,
            temperature: temperature,
            createdAt: Date(),
            retryCount: 0
        )
        queue.append(entry)
        AppLogger.network.info("DeadLetterQueue: enqueued request (\(self.queue.count, privacy: .public) pending)")
    }

    // MARK: - Retry

    /// Attempt to retry all queued requests. Called when network reconnects.
    /// - Parameter apiClient: The Gemini API client to use for retries.
    public func retryAll(using apiClient: GeminiAPIClient) {
        retryTask?.cancel()

        retryTask = Task {
            pruneExpired()

            var remaining: [Entry] = []

            for var entry in queue {
                guard !Task.isCancelled else { break }
                guard !entry.isExpired else { continue }
                guard entry.retryCount < AppConfig.deadLetterMaxRetries else {
                    AppLogger.network.warning("DeadLetterQueue: entry \(entry.id, privacy: .public) exceeded max retries")
                    continue
                }

                entry.retryCount += 1

                do {
                    _ = try await apiClient.generateResponse(
                        prompt: entry.prompt,
                        model: entry.model,
                        temperature: entry.temperature
                    )
                    AppLogger.network.info("DeadLetterQueue: retry succeeded for \(entry.id, privacy: .public)")
                } catch {
                    // Still failing — keep in queue if not expired
                    if !entry.isExpired && entry.retryCount < AppConfig.deadLetterMaxRetries {
                        remaining.append(entry)
                    }
                }
            }

            queue = remaining
            AppLogger.network.info("DeadLetterQueue: \(self.queue.count, privacy: .public) entries remaining after retry")
        }
    }

    // MARK: - Query

    /// Number of pending entries.
    public var count: Int { queue.count }

    /// Whether there are any pending retries.
    public var hasPendingRetries: Bool { !queue.isEmpty }

    // MARK: - Private

    private func pruneExpired() {
        let before = queue.count
        queue.removeAll { $0.isExpired }
        let pruned = before - queue.count
        if pruned > 0 {
            AppLogger.network.debug("DeadLetterQueue: pruned \(pruned, privacy: .public) expired entries")
        }
    }

    /// Clear all entries (e.g., on new session).
    public func clearAll() {
        retryTask?.cancel()
        queue.removeAll()
    }
}
