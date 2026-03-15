import Foundation

// MARK: - CircuitBreaker

/// Industry-standard circuit breaker pattern for API resilience.
///
/// Prevents hammering a failing service by automatically routing to a fallback
/// after repeated failures, then gradually testing recovery.
///
/// States:
/// - **Closed** (normal): Requests go to primary. Failures are counted.
/// - **Open** (tripped): Requests skip primary and go directly to fallback.
/// - **Half-Open** (testing): One probe request goes to primary. Success closes; failure re-opens.
public actor CircuitBreaker {

    // MARK: - State

    public enum State: Sendable, Equatable {
        case closed
        case open(since: Date)
        case halfOpen
    }

    private(set) var state: State = .closed
    private var consecutiveFailures: Int = 0
    private var failureTimestamps: [Date] = []

    // MARK: - Configuration

    /// Number of consecutive failures before opening the circuit.
    private let consecutiveFailureThreshold: Int

    /// Number of failures within `failureWindowSeconds` to open the circuit.
    private let windowFailureThreshold: Int

    /// Rolling time window for counting failures (seconds).
    private let failureWindowSeconds: TimeInterval

    /// How long the circuit stays open before moving to half-open (seconds).
    private let recoveryTimeoutSeconds: TimeInterval

    // MARK: - Init

    public init(
        consecutiveFailureThreshold: Int = 3,
        windowFailureThreshold: Int = 5,
        failureWindowSeconds: TimeInterval = 60,
        recoveryTimeoutSeconds: TimeInterval = 30
    ) {
        self.consecutiveFailureThreshold = consecutiveFailureThreshold
        self.windowFailureThreshold = windowFailureThreshold
        self.failureWindowSeconds = failureWindowSeconds
        self.recoveryTimeoutSeconds = recoveryTimeoutSeconds
    }

    // MARK: - Public API

    /// Whether the circuit allows a request to the primary service.
    /// Returns `true` for closed and half-open states, `false` for open.
    public func shouldAllowRequest() -> Bool {
        switch state {
        case .closed:
            return true
        case .open(let since):
            // Check if recovery timeout has elapsed → transition to half-open
            if Date().timeIntervalSince(since) >= recoveryTimeoutSeconds {
                state = .halfOpen
                AppLogger.network.info("CircuitBreaker: Open → Half-Open (recovery probe)")
                return true
            }
            return false
        case .halfOpen:
            return true
        }
    }

    /// Record a successful request. Resets failure counters and closes the circuit.
    public func recordSuccess() {
        let previousState = state
        consecutiveFailures = 0
        state = .closed

        if previousState != .closed {
            AppLogger.network.info("CircuitBreaker: \(Self.stateName(previousState)) → Closed (success)")
        }
    }

    /// Record a failed request. May open the circuit if thresholds are exceeded.
    public func recordFailure() {
        consecutiveFailures += 1
        let now = Date()
        failureTimestamps.append(now)

        // Prune old timestamps outside the window
        let windowStart = now.addingTimeInterval(-failureWindowSeconds)
        failureTimestamps.removeAll { $0 < windowStart }

        switch state {
        case .closed:
            if consecutiveFailures >= consecutiveFailureThreshold {
                tripOpen(reason: "\(consecutiveFailures) consecutive failures")
            } else if failureTimestamps.count >= windowFailureThreshold {
                tripOpen(reason: "\(failureTimestamps.count) failures in \(Int(failureWindowSeconds))s window")
            }

        case .halfOpen:
            // Probe failed — re-open the circuit
            tripOpen(reason: "half-open probe failed")

        case .open:
            break // Already open, nothing to do
        }
    }

    /// Reset the circuit breaker to closed state (e.g., on app restart or manual recovery).
    public func reset() {
        state = .closed
        consecutiveFailures = 0
        failureTimestamps.removeAll()
        AppLogger.network.info("CircuitBreaker: Reset to Closed")
    }

    // MARK: - Private

    private func tripOpen(reason: String) {
        state = .open(since: Date())
        AppLogger.network.warning("CircuitBreaker: → Open (\(reason, privacy: .public))")
    }

    private static func stateName(_ state: State) -> String {
        switch state {
        case .closed: return "Closed"
        case .open: return "Open"
        case .halfOpen: return "Half-Open"
        }
    }
}
