import Foundation
import MeetingFlowCore   // Shared Rust core (UniFFI) — dead-letter queue state machine

// MARK: - DeadLetterQueue

/// Queues failed API requests during transient network transitions for automatic retry.
/// Entries expire after a configurable timeout (default: 60s) to avoid stale context.
///
/// The queue STATE (enqueue / prune-on-expiry / retry-count tracking) lives in the
/// shared Rust core. This actor is a thin platform façade: the cancellable retry
/// loop (URLSession + structured-concurrency `Task`) stays native, driving the Rust
/// queue via `retryableEntries()` for the snapshot and `recordRetrySuccess/Failure`
/// for outcomes.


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

