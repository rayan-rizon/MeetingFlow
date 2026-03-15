import Foundation

// MARK: - RateLimitManager

/// A token-bucket rate limiter for the Gemini API.
/// Tracks requests within a rolling 60-second window and enforces per-minute limits.
/// Uses exponential backoff when the limit is reached.
public actor RateLimitManager {

    // MARK: - Properties

    private var maxRequestsPerMinute: Int
    private var requestTimestamps: [Date] = []
    private var backoffDelay: TimeInterval
    private var consecutiveErrors: Int = 0

    // MARK: - Init

    public init(maxRequestsPerMinute: Int = AppConfig.maxRequestsPerMinute) {
        self.maxRequestsPerMinute = maxRequestsPerMinute
        self.backoffDelay = AppConfig.initialBackoffSeconds
    }

    // MARK: - Public API

    /// Check whether a new request can be made immediately.
    public func canMakeRequest() -> Bool {
        pruneOldTimestamps()
        return requestTimestamps.count < maxRequestsPerMinute
    }

    /// Record that a request was made (call immediately after sending).
    public func recordRequest() {
        requestTimestamps.append(Date())
    }

    /// Record a successful response — resets backoff.
    public func recordSuccess() {
        consecutiveErrors = 0
        backoffDelay = AppConfig.initialBackoffSeconds
    }

    /// Record an error — increments backoff with jitter to avoid thundering herd.
    public func recordError() {
        consecutiveErrors += 1
        let jitter = Double.random(in: 0.75...1.25)
        backoffDelay = min(backoffDelay * 2 * jitter, AppConfig.maxBackoffSeconds)
        AppLogger.network.warning("Rate limit backoff: \(self.backoffDelay, privacy: .public)s after \(self.consecutiveErrors, privacy: .public) errors")
    }

    /// Wait until a request slot is available, observing exponential backoff.
    /// Uses cooperative cancellation — will throw `CancellationError` on task cancel.
    public func waitForAvailableSlot() async throws {
        pruneOldTimestamps()

        while requestTimestamps.count >= maxRequestsPerMinute {
            AppLogger.network.info("Rate limit: waiting \(self.backoffDelay, privacy: .public)s for slot")
            try await Task.sleep(for: .seconds(backoffDelay))
            pruneOldTimestamps()
        }
    }

    /// Current request count within the rolling window.
    public var requestsInCurrentWindow: Int {
        pruneOldTimestamps()
        return requestTimestamps.count
    }

    /// Remaining slots before hitting the rate limit.
    public var remainingSlots: Int {
        max(0, effectiveLimit - requestsInCurrentWindow)
    }

    /// Seconds until the oldest request falls out of the 60s window.
    public var secondsUntilNextSlot: TimeInterval {
        guard let oldest = requestTimestamps.first else { return 0 }
        let windowExpiry = oldest.addingTimeInterval(60)
        return max(0, windowExpiry.timeIntervalSinceNow)
    }

    // MARK: - Auto-Detection (P2)

    /// The detected limit from API headers, nil if not yet detected.
    private var detectedLimit: Int?

    /// Effective limit: use detected (from API headers) if available and higher.
    private var effectiveLimit: Int {
        if let detected = detectedLimit, detected > maxRequestsPerMinute {
            return detected
        }
        return maxRequestsPerMinute
    }

    /// Sync the rate limit to the user's subscription plan RPM.
    /// Called after subscription data loads to enforce per-plan limits.
    public func setMaxRequestsPerMinute(_ limit: Int) {
        let newLimit = max(1, limit)
        if newLimit != maxRequestsPerMinute {
            AppLogger.network.info("RateLimitManager: plan RPM updated \(self.maxRequestsPerMinute, privacy: .public) → \(newLimit, privacy: .public)")
            maxRequestsPerMinute = newLimit
        }
    }

    /// Update the rate limit based on auto-detected API response headers.
    /// Only upgrades the limit (never downgrades below the configured default).
    public func updateDetectedLimit(_ limit: Int) {
        guard limit > maxRequestsPerMinute else { return }
        if detectedLimit != limit {
            detectedLimit = limit
            AppLogger.network.info("RateLimitManager: auto-detected API tier limit: \(limit, privacy: .public) RPM (was \(self.maxRequestsPerMinute, privacy: .public))")
        }
    }

    // MARK: - Private

    private func pruneOldTimestamps() {
        let cutoff = Date().addingTimeInterval(-60)
        requestTimestamps = requestTimestamps.filter { $0 > cutoff }
    }
}
