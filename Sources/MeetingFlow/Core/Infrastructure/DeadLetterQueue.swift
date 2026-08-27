import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — dead-letter queue state machine
#endif

// MARK: - DeadLetterQueue

/// Queues failed API requests during transient network transitions for automatic retry.
/// Entries expire after a configurable timeout (default: 60s) to avoid stale context.
///
/// The queue STATE (enqueue / prune-on-expiry / retry-count tracking) lives in the
/// shared Rust core. This actor is a thin platform façade: the cancellable retry
/// loop (URLSession + structured-concurrency `Task`) stays native, driving the Rust
/// queue via `retryableEntries()` for the snapshot and `recordRetrySuccess/Failure`
/// for outcomes.

#if canImport(MeetingFlowCore)

public actor DeadLetterQueue {

    // MARK: - Singleton

    public static let shared = DeadLetterQueue()

    // MARK: - State

    /// Shared Rust queue. Owns entries, expiry pruning, and retry-count bookkeeping.
    private let core: MeetingFlowCore.DeadLetterQueue
    private var retryTask: Task<Void, Never>?

    // MARK: - Init

    private init() {
        self.core = MeetingFlowCore.DeadLetterQueue()
    }

    // MARK: - Enqueue

    /// Add a failed request to the dead letter queue.
    /// - Parameters:
    ///   - prompt: The original prompt that failed.
    ///   - model: The model that was being used.
    ///   - temperature: The generation temperature.
    public func enqueue(prompt: String, model: GeminiModel, temperature: Double) {
        core.enqueue(prompt: prompt, model: model.toRust(), temperature: temperature)
        AppLogger.network.info("DeadLetterQueue: enqueued request (\(self.core.count(), privacy: .public) pending)")
    }

    // MARK: - Retry

    /// Attempt to retry all queued requests. Called when network reconnects.
    /// - Parameter apiClient: The Gemini API client to use for retries.
    public func retryAll(using apiClient: GeminiAPIClient) {
        retryTask?.cancel()
        let pending = core.count()
        // There is no live consumer after a reconnect. Regenerating an answer
        // solely to discard it spends credits and can surface an answer for the
        // wrong turn. The user can explicitly regenerate the current turn.
        core.clearAll()
        if pending > 0 {
            AppLogger.network.info("DeadLetterQueue: discarded \(pending, privacy: .public) stale request(s) after reconnect")
        }
    }

    // MARK: - Query

    /// Number of pending entries.
    public var count: Int { Int(core.count()) }

    /// Whether there are any pending retries.
    public var hasPendingRetries: Bool { core.hasPendingRetries() }

    // MARK: - Clear

    /// Clear all entries (e.g., on new session).
    public func clearAll() {
        retryTask?.cancel()
        core.clearAll()
    }
}

#else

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
        let pending = queue.count
        // No view remains attached to an interrupted request. Recreating an
        // answer only to discard it spends credits and can cross turn boundaries.
        queue.removeAll()
        if pending > 0 {
            AppLogger.network.info("DeadLetterQueue: discarded \(pending, privacy: .public) stale request(s) after reconnect")
        }
    }

    // MARK: - Queue mutation by identity

    /// Drop one entry by id.
    ///
    /// Identity-based, never a wholesale `queue = remaining` assignment: that
    /// wrote back a list snapshotted before the first `await`, so anything
    /// `enqueue` added while a retry was in flight — exactly the reconnect burst
    /// this queue exists for — was silently erased.
    private func remove(_ id: UUID) {
        queue.removeAll { $0.id == id }
    }

    /// Write back an entry's updated `retryCount` in place, leaving entries that
    /// arrived during the retry untouched.
    ///
    /// Update-only: an entry that is no longer queued is *not* re-appended.
    /// `clearAll` can run while a retry is suspended on its network call, and
    /// appending there would resurrect the one entry that happened to be in
    /// flight when the user cleared the queue. Mirrors the shared core's
    /// `record_retry_failure`, which likewise does nothing when the id is gone.
    private func replace(_ entry: Entry) {
        guard let index = queue.firstIndex(where: { $0.id == entry.id }) else { return }
        queue[index] = entry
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

#endif
