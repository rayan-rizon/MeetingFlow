//! Burst-protection rate limiter for the Gemini API.
//!
//! Faithful port of `RateLimitManager.swift`: two rolling windows (per-minute
//! AND per-hour), plan-indexed caps, jittered exponential error backoff.
//! Exposed as a stateful UniFFI object.
//!
//! Async waiting + cooperative cancellation stay on the platform side. This
//! exposes `wait_duration_if_capped()` (a pure decision) and the Swift caller
//! runs the `Task.sleep` loop — preserving Swift structured-concurrency
//! cancellation, which does not map cleanly through FFI.

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use rand::Rng;

use crate::config::AppConfig;

/// Burst-protection rate limiter (thread-safe; no OS dependencies).
#[derive(uniffi::Object)]
pub struct RateLimitManager {
    inner: Mutex<RateLimiterState>,
}

struct RateLimiterState {
    burst_limit_per_minute: i32,
    hourly_limit: i32,
    minute_timestamps: Vec<Instant>,
    hour_timestamps: Vec<Instant>,
    backoff_delay: f64,
    consecutive_errors: i32,
}

/// Clamp a plan sort_order to a valid caps index (0=free … 3=premium).
fn plan_index(sort_order: i32) -> usize {
    sort_order.clamp(0, AppConfig::BURST_LIMITS_PER_MINUTE.len() as i32 - 1) as usize
}

#[uniffi::export]
impl RateLimitManager {
    /// Create a limiter for the given plan sort_order (0=free, 1=starter, 2=pro, 3=premium).
    #[uniffi::constructor]
    pub fn new(plan_sort_order: i32) -> Arc<Self> {
        let idx = plan_index(plan_sort_order);
        Arc::new(Self {
            inner: Mutex::new(RateLimiterState {
                burst_limit_per_minute: AppConfig::BURST_LIMITS_PER_MINUTE[idx],
                hourly_limit: AppConfig::HOURLY_CAPS[idx],
                minute_timestamps: Vec::new(),
                hour_timestamps: Vec::new(),
                backoff_delay: AppConfig::INITIAL_BACKOFF_SECONDS,
                consecutive_errors: 0,
            }),
        })
    }

    /// Whether a new request can be made immediately (both windows under cap).
    pub fn can_make_request(&self) -> bool {
        let mut s = self.lock();
        s.prune();
        (s.minute_timestamps.len() as i32) < s.burst_limit_per_minute
            && (s.hour_timestamps.len() as i32) < s.hourly_limit
    }

    /// Record that a request was made (call immediately after sending).
    pub fn record_request(&self) {
        let mut s = self.lock();
        let now = Instant::now();
        s.minute_timestamps.push(now);
        s.hour_timestamps.push(now);
    }

    /// Record a successful response — resets error backoff.
    pub fn record_success(&self) {
        let mut s = self.lock();
        s.consecutive_errors = 0;
        s.backoff_delay = AppConfig::INITIAL_BACKOFF_SECONDS;
    }

    /// Record an API error — increments backoff with jitter (anti-thundering-herd).
    /// Only for server-side errors (5xx/429), never burst-cap hits.
    pub fn record_error(&self) {
        let jitter: f64 = rand::thread_rng().gen_range(0.75..=1.25);
        let mut s = self.lock();
        s.consecutive_errors += 1;
        s.backoff_delay = (s.backoff_delay * 2.0 * jitter).min(AppConfig::MAX_BACKOFF_SECONDS);
    }

    /// If currently capped, returns Some(seconds to wait); else None.
    /// Mirrors Swift `waitForAvailableSlot`'s per-iteration decision: a minute-cap
    /// hit waits `seconds_until_burst_clears`; an hour-cap hit waits a fixed 5.0s.
    /// The Swift caller loops on this with `Task.sleep` for cancellable waiting.
    pub fn wait_duration_if_capped(&self) -> Option<f64> {
        let mut s = self.lock();
        s.prune();
        let minute_capped = (s.minute_timestamps.len() as i32) >= s.burst_limit_per_minute;
        let hour_capped = (s.hour_timestamps.len() as i32) >= s.hourly_limit;
        if minute_capped {
            Some(s.seconds_until_burst_clears())
        } else if hour_capped {
            Some(5.0)
        } else {
            None
        }
    }

    /// Current requests in the rolling 60-second window.
    pub fn requests_in_current_window(&self) -> i32 {
        let mut s = self.lock();
        s.prune();
        s.minute_timestamps.len() as i32
    }

    /// Remaining burst slots before the per-minute cap.
    pub fn remaining_burst_slots(&self) -> i32 {
        let mut s = self.lock();
        s.prune();
        (s.burst_limit_per_minute - s.minute_timestamps.len() as i32).max(0)
    }

    /// Seconds until the per-minute burst window clears.
    pub fn seconds_until_burst_clears(&self) -> f64 {
        self.lock().seconds_until_burst_clears()
    }

    /// Update caps when the subscription plan changes.
    pub fn update_for_plan(&self, sort_order: i32) {
        let idx = plan_index(sort_order);
        let new_burst = AppConfig::BURST_LIMITS_PER_MINUTE[idx];
        let new_hourly = AppConfig::HOURLY_CAPS[idx];
        let mut s = self.lock();
        if new_burst != s.burst_limit_per_minute || new_hourly != s.hourly_limit {
            s.burst_limit_per_minute = new_burst;
            s.hourly_limit = new_hourly;
        }
    }
}

impl RateLimitManager {
    /// Atomically check the rolling windows and reserve one request slot.
    /// Platform facades use this while holding their own executor/lock so a
    /// concurrent caller cannot pass the check and increment separately.
    /// (Its only production caller, the removed direct Gemini client, is gone;
    /// kept under test for the atomicity contract platform facades mirror.)
    #[cfg(test)]
    pub(crate) fn try_reserve_request(&self) -> bool {
        let mut s = self.lock();
        s.prune();
        if (s.minute_timestamps.len() as i32) >= s.burst_limit_per_minute
            || (s.hour_timestamps.len() as i32) >= s.hourly_limit
        {
            return false;
        }

        let now = Instant::now();
        s.minute_timestamps.push(now);
        s.hour_timestamps.push(now);
        true
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, RateLimiterState> {
        self.inner
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

impl RateLimiterState {
    /// Drop timestamps older than their window (minute<60s, hour<3600s).
    fn prune(&mut self) {
        let now = Instant::now();
        // `Instant` starts at an opaque platform epoch. On a recently booted
        // Windows machine, subtracting a whole rolling window can underflow
        // and panic. Comparing elapsed durations has the same window semantics
        // without requiring an earlier representable instant.
        self.minute_timestamps.retain(|t| {
            now.saturating_duration_since(*t) < Duration::from_secs(60)
        });
        self.hour_timestamps.retain(|t| {
            now.saturating_duration_since(*t) < Duration::from_secs(3600)
        });
    }

    fn seconds_until_burst_clears(&self) -> f64 {
        if let Some(oldest) = self.minute_timestamps.first() {
            let expiry = *oldest + Duration::from_secs(60);
            let now = Instant::now();
            if expiry > now {
                return (expiry - now).as_secs_f64();
            }
        }
        0.0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_under_limit_free_plan() {
        let m = RateLimitManager::new(0);
        assert!(m.can_make_request());
        assert_eq!(m.remaining_burst_slots(), 10); // free burst cap
    }

    #[test]
    fn test_minute_cap_blocks() {
        let m = RateLimitManager::new(0);
        for _ in 0..10 {
            m.record_request();
        }
        assert!(!m.can_make_request());
        assert_eq!(m.remaining_burst_slots(), 0);
        assert!(m.wait_duration_if_capped().is_some());
    }

    #[test]
    fn test_update_for_plan_changes_caps() {
        let m = RateLimitManager::new(0);
        assert_eq!(m.remaining_burst_slots(), 10);
        m.update_for_plan(2); // pro → 40
        assert_eq!(m.remaining_burst_slots(), 40);
    }

    #[test]
    fn test_plan_index_clamps_out_of_range() {
        let m = RateLimitManager::new(99); // clamps to premium (idx 3 → 60)
        assert_eq!(m.remaining_burst_slots(), 60);
    }

    #[test]
    fn test_backoff_jitter_bounds_and_reset() {
        let m = RateLimitManager::new(0);
        let initial = AppConfig::INITIAL_BACKOFF_SECONDS;
        m.record_error();
        let after_one = m.inner.lock().unwrap().backoff_delay;
        // Jittered doubling: within [2*initial*0.75, 2*initial*1.25].
        assert!(after_one >= 2.0 * initial * 0.75 - 1e-9);
        assert!(after_one <= 2.0 * initial * 1.25 + 1e-9);
        m.record_success();
        assert_eq!(m.inner.lock().unwrap().backoff_delay, initial);
    }

    #[test]
    fn test_fresh_not_capped() {
        let m = RateLimitManager::new(0);
        assert!(m.wait_duration_if_capped().is_none());
    }

    #[test]
    fn try_reserve_request_is_atomic_at_the_cap() {
        let m = RateLimitManager::new(0);
        for _ in 0..10 {
            assert!(m.try_reserve_request());
        }
        assert!(!m.try_reserve_request());
    }
}
