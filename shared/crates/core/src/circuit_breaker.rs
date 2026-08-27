//! Circuit breaker for API resilience.
//!
//! Faithful port of `CircuitBreaker.swift` — closed/open/half-open state machine
//! with consecutive-failure and rolling-window-failure thresholds plus a recovery
//! timeout. Exposed as a stateful UniFFI object.
//!
//! Parity contract (must match CircuitBreaker.swift):
//!   - closed: allow; count failures.
//!   - open(since): deny until `recovery_timeout_seconds` elapsed → half-open (allow probe).
//!   - half-open: allow; a failure re-opens, a success closes.
//!   - trip open when consecutive_failures >= consecutive_threshold OR
//!     failures-in-window >= window_threshold.
//!
//! os_log lines from the Swift version are intentionally omitted (logging is
//! platform-side and not behavioral). The Swift wrapper keeps any logging.

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Phase {
    Closed,
    Open(Instant),
    HalfOpen,
}

/// Circuit breaker (thread-safe; no OS dependencies).
#[derive(uniffi::Object)]
pub struct CircuitBreaker {
    inner: Mutex<CbState>,
}

struct CbState {
    phase: Phase,
    consecutive_failures: i32,
    failure_timestamps: Vec<Instant>,
    consecutive_failure_threshold: i32,
    window_failure_threshold: i32,
    failure_window_seconds: f64,
    recovery_timeout_seconds: f64,
}

#[uniffi::export]
impl CircuitBreaker {
    /// Defaults match CircuitBreaker.swift: 3 / 5 / 60s / 30s.
    #[uniffi::constructor]
    pub fn new(
        consecutive_failure_threshold: i32,
        window_failure_threshold: i32,
        failure_window_seconds: f64,
        recovery_timeout_seconds: f64,
    ) -> Arc<Self> {
        Arc::new(Self {
            inner: Mutex::new(CbState {
                phase: Phase::Closed,
                consecutive_failures: 0,
                failure_timestamps: Vec::new(),
                consecutive_failure_threshold,
                window_failure_threshold,
                failure_window_seconds,
                recovery_timeout_seconds,
            }),
        })
    }

    /// Whether the circuit allows a request to the primary service.
    /// Closed/half-open → true; open → true only once the recovery timeout has
    /// elapsed (transitioning to half-open).
    pub fn should_allow_request(&self) -> bool {
        let mut s = self.lock();
        match s.phase {
            Phase::Closed => true,
            Phase::Open(since) => {
                if since.elapsed().as_secs_f64() >= s.recovery_timeout_seconds {
                    s.phase = Phase::HalfOpen;
                    true
                } else {
                    false
                }
            }
            Phase::HalfOpen => true,
        }
    }

    /// Record a success — resets failure counters and closes the circuit.
    pub fn record_success(&self) {
        let mut s = self.lock();
        s.consecutive_failures = 0;
        s.phase = Phase::Closed;
    }

    /// Record a failure — may open the circuit if thresholds are exceeded.
    pub fn record_failure(&self) {
        let mut s = self.lock();
        s.consecutive_failures += 1;
        let now = Instant::now();
        s.failure_timestamps.push(now);

        let window = Duration::from_secs_f64(s.failure_window_seconds);
        let window_start = now - window;
        s.failure_timestamps.retain(|t| *t >= window_start);

        match s.phase {
            Phase::Closed => {
                if s.consecutive_failures >= s.consecutive_failure_threshold
                    || (s.failure_timestamps.len() as i32) >= s.window_failure_threshold
                {
                    s.phase = Phase::Open(Instant::now());
                }
            }
            Phase::HalfOpen => {
                // Probe failed — re-open.
                s.phase = Phase::Open(Instant::now());
            }
            Phase::Open(_) => {}
        }
    }

    /// Reset to closed (e.g. app restart / manual recovery).
    pub fn reset(&self) {
        let mut s = self.lock();
        s.phase = Phase::Closed;
        s.consecutive_failures = 0;
        s.failure_timestamps.clear();
    }

    /// Whether the circuit is currently open (denying primary requests).
    /// Does not mutate state. For diagnostics/UI.
    pub fn is_open(&self) -> bool {
        matches!(self.lock().phase, Phase::Open(_))
    }
}

impl CircuitBreaker {
    fn lock(&self) -> std::sync::MutexGuard<'_, CbState> {
        self.inner
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cb() -> Arc<CircuitBreaker> {
        CircuitBreaker::new(3, 5, 60.0, 30.0)
    }

    #[test]
    fn test_closed_allows() {
        let c = cb();
        assert!(c.should_allow_request());
    }

    #[test]
    fn test_consecutive_failures_trip_open() {
        let c = cb();
        c.record_failure();
        c.record_failure();
        assert!(
            c.should_allow_request(),
            "2 failures < threshold 3 → still closed"
        );
        c.record_failure(); // 3rd consecutive → open
        assert!(
            !c.should_allow_request(),
            "open → deny (recovery not elapsed)"
        );
        assert!(c.is_open());
    }

    #[test]
    fn test_success_closes() {
        let c = cb();
        c.record_failure();
        c.record_failure();
        c.record_failure();
        assert!(c.is_open());
        c.record_success();
        assert!(c.should_allow_request());
        assert!(!c.is_open());
    }

    #[test]
    fn test_window_threshold_trips_without_consecutive() {
        // consecutive threshold high so only the window rule can trip it.
        let c = CircuitBreaker::new(100, 3, 60.0, 30.0);
        c.record_failure();
        c.record_failure();
        assert!(c.should_allow_request());
        c.record_failure(); // 3 in window → open
        assert!(c.is_open());
    }

    #[test]
    fn test_recovery_to_half_open_then_close() {
        // 0s recovery timeout → immediately half-open on next check.
        let c = CircuitBreaker::new(1, 5, 60.0, 0.0);
        c.record_failure(); // opens
        assert!(c.is_open());
        assert!(
            c.should_allow_request(),
            "recovery elapsed → half-open allows probe"
        );
        c.record_success(); // probe success → closed
        assert!(!c.is_open());
    }

    #[test]
    fn test_half_open_failure_reopens() {
        let c = CircuitBreaker::new(1, 5, 60.0, 0.0);
        c.record_failure(); // open
        assert!(c.should_allow_request()); // → half-open (0s recovery)
        c.record_failure(); // probe fails → re-open
        assert!(c.is_open());
    }

    #[test]
    fn test_recovers_after_mutex_poisoning() {
        let c = cb();
        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let _guard = c.inner.lock().unwrap();
            panic!("poison test mutex");
        }));

        c.reset();
        assert!(c.should_allow_request());
    }
}
