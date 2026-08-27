import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — burst-limiter state machine
#endif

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

#if canImport(MeetingFlowCore)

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

    /// Wait until a burst slot is available. Cooperative cancellation supported.
    /// The Rust core decides the per-iteration wait; the sleep stays native so
    /// `Task.sleep` cancellation keeps working.
    public func waitForAvailableSlot() async throws {
        while let waitSeconds = core.waitDurationIfCapped() {
            try Task.checkCancellation()
            AppLogger.network.info("Burst protection: waiting \(waitSeconds, privacy: .public)s")
            try await Task.sleep(for: .seconds(waitSeconds))
        }
    }

    public var requestsInCurrentWindow: Int { Int(core.requestsInCurrentWindow()) }

    public var remainingBurstSlots: Int { Int(core.remainingBurstSlots()) }

    public var secondsUntilBurstClears: TimeInterval { core.secondsUntilBurstClears() }

    public func updateForPlan(sortOrder: Int) { core.updateForPlan(sortOrder: Int32(sortOrder)) }
}

#else

public actor RateLimitManager {

    // MARK: - Properties

    /// Per-minute burst cap. Indexed by plan sort_order (0=free, 1=starter, 2=pro, 3=premium).
    private var burstLimitPerMinute: Int
    /// Hourly soft cap. Indexed by plan sort_order.
    private var hourlyLimit: Int

    /// Rolling 60-second window timestamps.
    private var minuteTimestamps: [Date] = []
    /// Rolling 60-minute window timestamps.
    private var hourTimestamps: [Date] = []

    /// Exponential backoff state (only used on API errors, not burst hits).
    private var backoffDelay: TimeInterval
    private var consecutiveErrors: Int = 0

    // MARK: - Init

    public init(planSortOrder: Int = 0) {
        let idx = max(0, min(planSortOrder, AppConfig.burstLimitsPerMinute.count - 1))
        self.burstLimitPerMinute = AppConfig.burstLimitsPerMinute[idx]
        self.hourlyLimit = AppConfig.hourlyCaps[idx]
        self.backoffDelay = AppConfig.initialBackoffSeconds
    }

    // MARK: - Public API

    /// Check whether a new request can be made immediately without waiting.
    public func canMakeRequest() -> Bool {
        pruneTimestamps()
        return minuteTimestamps.count < burstLimitPerMinute
            && hourTimestamps.count < hourlyLimit
    }

    /// Record that a request was made (call immediately after sending).
    public func recordRequest() {
        let now = Date()
        minuteTimestamps.append(now)
        hourTimestamps.append(now)
    }

    /// Wait for and atomically reserve one request slot. This fallback keeps
    /// the same actor-level invariant when the shared Rust core is unavailable.
    public func reserveRequestSlot() async throws {
        pruneTimestamps()

        while minuteTimestamps.count >= burstLimitPerMinute || hourTimestamps.count >= hourlyLimit {
            try Task.checkCancellation()
            let isBurstHit = minuteTimestamps.count >= burstLimitPerMinute
            let waitSeconds = isBurstHit ? secondsUntilBurstClears : 5.0
            AppLogger.network.info("Burst protection: waiting \(waitSeconds, privacy: .public)s")
            try await Task.sleep(for: .seconds(waitSeconds))
            pruneTimestamps()
        }

        try Task.checkCancellation()
        let now = Date()
        minuteTimestamps.append(now)
        hourTimestamps.append(now)
    }

    /// Record a successful response — resets error backoff.
    public func recordSuccess() {
        consecutiveErrors = 0
        backoffDelay = AppConfig.initialBackoffSeconds
    }

    /// Record an API error — increments backoff with jitter to avoid thundering herd.
    /// Only called on server-side errors (5xx/429), never on burst cap hits.
    public func recordError() {
        consecutiveErrors += 1
        let jitter = Double.random(in: 0.75...1.25)
        backoffDelay = min(backoffDelay * 2 * jitter, AppConfig.maxBackoffSeconds)
        AppLogger.network.warning("API error backoff: \(self.backoffDelay, privacy: .public)s after \(self.consecutiveErrors, privacy: .public) errors")
    }

    /// Wait until a burst slot is available. Cooperative cancellation supported.
    /// In practice, normal users should never wait here — credits exhaust first.
    public func waitForAvailableSlot() async throws {
        pruneTimestamps()

        while minuteTimestamps.count >= burstLimitPerMinute || hourTimestamps.count >= hourlyLimit {
            let isBurstHit = minuteTimestamps.count >= burstLimitPerMinute
            let waitSeconds = isBurstHit ? secondsUntilBurstClears : 5.0
            AppLogger.network.info("Burst protection: waiting \(waitSeconds, privacy: .public)s")
            try await Task.sleep(for: .seconds(waitSeconds))
            pruneTimestamps()
        }
    }

    /// Current requests in the rolling 60-second window.
    public var requestsInCurrentWindow: Int {
        pruneTimestamps()
        return minuteTimestamps.count
    }

    /// Remaining burst slots before hitting the per-minute cap.
    public var remainingBurstSlots: Int {
        max(0, burstLimitPerMinute - requestsInCurrentWindow)
    }

    /// Seconds until the burst window clears.
    public var secondsUntilBurstClears: TimeInterval {
        guard let oldest = minuteTimestamps.first else { return 0 }
        return max(0, oldest.addingTimeInterval(60).timeIntervalSinceNow)
    }

    /// Update rate limits when the subscription plan changes.
    /// planSortOrder: 0=free, 1=starter, 2=pro, 3=premium
    public func updateForPlan(sortOrder: Int) {
        let idx = max(0, min(sortOrder, AppConfig.burstLimitsPerMinute.count - 1))
        let newBurst = AppConfig.burstLimitsPerMinute[idx]
        let newHourly = AppConfig.hourlyCaps[idx]
        if newBurst != burstLimitPerMinute || newHourly != hourlyLimit {
            AppLogger.network.info(
                "RateLimitManager: plan updated → burst=\(newBurst, privacy: .public)/min, hourly=\(newHourly, privacy: .public)/hr"
            )
            burstLimitPerMinute = newBurst
            hourlyLimit = newHourly
        }
    }

    // MARK: - Private

    private func pruneTimestamps() {
        let now = Date()
        minuteTimestamps = minuteTimestamps.filter { now.timeIntervalSince($0) < 60 }
        hourTimestamps   = hourTimestamps.filter   { now.timeIntervalSince($0) < 3600 }
    }
}

#endif
