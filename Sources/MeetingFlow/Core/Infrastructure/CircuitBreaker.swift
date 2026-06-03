import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — circuit-breaker state machine
#endif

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
///
/// The state machine lives in the shared Rust core; this actor is a thin
/// platform façade. (os_log transition logging from the original is dropped —
/// it was cosmetic, not behavioral.)

#if canImport(MeetingFlowCore)

public actor CircuitBreaker {

    private let core: MeetingFlowCore.CircuitBreaker

    public init(
        consecutiveFailureThreshold: Int = 3,
        windowFailureThreshold: Int = 5,
        failureWindowSeconds: TimeInterval = 60,
        recoveryTimeoutSeconds: TimeInterval = 30
    ) {
        self.core = MeetingFlowCore.CircuitBreaker(
            consecutiveFailureThreshold: Int32(consecutiveFailureThreshold),
            windowFailureThreshold: Int32(windowFailureThreshold),
            failureWindowSeconds: failureWindowSeconds,
            recoveryTimeoutSeconds: recoveryTimeoutSeconds
        )
    }

    public func shouldAllowRequest() -> Bool { core.shouldAllowRequest() }
    public func recordSuccess() { core.recordSuccess() }
    public func recordFailure() { core.recordFailure() }
    public func reset() { core.reset() }
}

#else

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

    private let consecutiveFailureThreshold: Int
    private let windowFailureThreshold: Int
    private let failureWindowSeconds: TimeInterval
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

    public func shouldAllowRequest() -> Bool {
        switch state {
        case .closed:
            return true
        case .open(let since):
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

    public func recordSuccess() {
        let previousState = state
        consecutiveFailures = 0
        state = .closed
        if previousState != .closed {
            AppLogger.network.info("CircuitBreaker: \(Self.stateName(previousState)) → Closed (success)")
        }
    }

    public func recordFailure() {
        consecutiveFailures += 1
        let now = Date()
        failureTimestamps.append(now)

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
            tripOpen(reason: "half-open probe failed")
        case .open:
            break
        }
    }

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

#endif
