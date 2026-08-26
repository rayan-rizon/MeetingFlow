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

        retryTask = Task {
            // Snapshot eligible entries (Rust prunes expired ones first and filters
            // out anything that has exhausted its retries).
            let entries = core.retryableEntries()

            for entry in entries {
                guard !Task.isCancelled else { break }

                do {
                    _ = try await apiClient.generateResponse(
                        prompt: entry.prompt,
                        model: entry.model.toSwift(),
                        temperature: entry.temperature
                    )
                    _ = core.recordRetrySuccess(id: entry.id)
                    AppLogger.network.info("DeadLetterQueue: retry succeeded for \(entry.id, privacy: .public)")
                } catch {
                    // Still failing — Rust increments the retry count and drops the
                    // entry if it is now expired or has exhausted its retries.
                    _ = core.recordRetryFailure(id: entry.id)
                }
            }

            AppLogger.network.info("DeadLetterQueue: \(self.core.count(), privacy: .public) entries remaining after retry")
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

        retryTask = Task {
            pruneExpired()

            // Snapshot what is being retried. `queue` is re-read on every
            // resumption below, because this loop suspends on each network call
            // and `enqueue` is free to run in those gaps — actor isolation
            // serializes the accesses, it does not stop them interleaving.
            let attempted = queue

            for var entry in attempted {
                guard !Task.isCancelled else { break }
                guard !entry.isExpired else {
                    remove(entry.id)
                    continue
                }
                guard entry.retryCount < AppConfig.deadLetterMaxRetries else {
                    AppLogger.network.warning("DeadLetterQueue: entry \(entry.id, privacy: .public) exceeded max retries")
                    remove(entry.id)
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
                    remove(entry.id)
                } catch {
                    // Still failing — keep it queued unless it is now spent.
                    if entry.isExpired || entry.retryCount >= AppConfig.deadLetterMaxRetries {
                        remove(entry.id)
                    } else {
                        replace(entry)
                    }
                }
            }

            AppLogger.network.info("DeadLetterQueue: \(self.queue.count, privacy: .public) entries remaining after retry")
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
    private func replace(_ entry: Entry) {
        if let index = queue.firstIndex(where: { $0.id == entry.id }) {
            queue[index] = entry
        } else {
            queue.append(entry)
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
    private func replace(_ entry: Entry) {
        if let index = queue.firstIndex(where: { $0.id == entry.id }) {
            queue[index] = entry
        } else {
            queue.append(entry)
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

#endif
