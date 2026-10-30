import Foundation
import MeetingFlowCore   // Shared Rust core (UniFFI) — burst-limiter state machine

// MARK: - RateLimitManager

/// Burst-protection rate limiter for the Gemini API.
///
/// The primary usage metering is now done via **credits** (monthly budget).
/// This limiter acts as a **technical safeguard only** — catching runaway loops,
/// bots, or accidental infinite retries, not normal meeting usage.
///
/// Limits are very generous (10–60/min, 40–400/hr) so a real interview user
/// with 25 questions + regenerations never gets throttled.
///
/// Also provides exponential backoff for API error responses.
///
/// The two-window state machine + jittered backoff live in the shared Rust core;
/// this actor is a thin platform façade. The cancellable async wait stays native
/// (Swift structured-concurrency cancellation does not map cleanly through FFI).


public actor RateLimitManager {

    /// Shared Rust limiter. Owns the two rolling windows, plan caps, and backoff.
    private let core: MeetingFlowCore.RateLimitManager

    public init(planSortOrder: Int = 0) {
        self.core = MeetingFlowCore.RateLimitManager(planSortOrder: Int32(planSortOrder))
    }

    public func canMakeRequest() -> Bool { core.canMakeRequest() }

    public func recordRequest() { core.recordRequest() }

    /// Wait for and atomically reserve one request slot. Keeping the check and
    /// increment in this actor turn prevents concurrent callers from all
    /// observing the same free slot and then exceeding the local cap.
    public func reserveRequestSlot() async throws {
        while true {
            try Task.checkCancellation()
            if core.canMakeRequest() {
                core.recordRequest()
                return
            }

            guard let waitSeconds = core.waitDurationIfCapped() else { continue }
            AppLogger.network.info("Burst protection: waiting \(waitSeconds, privacy: .public)s")
            try await Task.sleep(for: .seconds(waitSeconds))
        }
    }

    public func recordSuccess() { core.recordSuccess() }

    /// Jitter now lives in the Rust core — do not re-jitter here.
    public func recordError() { core.recordError() }

    public var requestsInCurrentWindow: Int { Int(core.requestsInCurrentWindow()) }

    public var remainingBurstSlots: Int { Int(core.remainingBurstSlots()) }

    public var secondsUntilBurstClears: TimeInterval { core.secondsUntilBurstClears() }

    public func updateForPlan(sortOrder: Int) { core.updateForPlan(sortOrder: Int32(sortOrder)) }
}

