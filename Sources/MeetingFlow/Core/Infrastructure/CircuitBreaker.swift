import Foundation
import MeetingFlowCore   // Shared Rust core (UniFFI) — circuit-breaker state machine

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

