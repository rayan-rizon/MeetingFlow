//! Token-bucket rate limiter for the Gemini API.
//!
//! Port of `RateLimitManager.swift` — tracks requests within a rolling
//! 60-second window and enforces per-minute limits with exponential backoff.

use std::time::{Duration, Instant};

use crate::config::AppConfig;
use crate::models::AppError;

// ─────────────────────────────────────────────
// MARK: - RateLimitManager
// ─────────────────────────────────────────────

/// Thread-safe rate limiter for API requests.
pub struct RateLimitManager {
    max_requests_per_minute: i32,
    request_timestamps: Vec<Instant>,
    backoff_delay: Duration,
    consecutive_errors: i32,
}

impl Default for RateLimitManager {
    fn default() -> Self {
        Self::new(AppConfig::MAX_REQUESTS_PER_MINUTE)
    }
}

impl RateLimitManager {
    pub fn new(max_requests_per_minute: i32) -> Self {
        Self {
            max_requests_per_minute,
            request_timestamps: Vec::new(),
            backoff_delay: Duration::from_secs_f64(AppConfig::INITIAL_BACKOFF_SECONDS),
            consecutive_errors: 0,
        }
    }

    /// Check whether a new request can be made immediately.
    pub fn can_make_request(&mut self) -> bool {
        self.prune_old_timestamps();
        (self.request_timestamps.len() as i32) < self.max_requests_per_minute
    }

    /// Record that a request was made.
    pub fn record_request(&mut self) {
        self.request_timestamps.push(Instant::now());
    }

    /// Record a successful response — resets backoff.
    pub fn record_success(&mut self) {
        self.consecutive_errors = 0;
        self.backoff_delay = Duration::from_secs_f64(AppConfig::INITIAL_BACKOFF_SECONDS);
    }

    /// Record an error — increments backoff.
    pub fn record_error(&mut self) {
        self.consecutive_errors += 1;
        let new_delay = self.backoff_delay.as_secs_f64() * 2.0;
        self.backoff_delay =
            Duration::from_secs_f64(new_delay.min(AppConfig::MAX_BACKOFF_SECONDS));
        log::warn!(
            "Rate limit backoff: {:.1}s after {} errors",
            self.backoff_delay.as_secs_f64(),
            self.consecutive_errors
        );
    }

    /// Wait until a request slot is available, observing exponential backoff.
    /// This is an async function for use within tokio.
    pub async fn wait_for_available_slot(&mut self) -> Result<(), AppError> {
        self.prune_old_timestamps();

        while (self.request_timestamps.len() as i32) >= self.max_requests_per_minute {
            log::info!(
                "Rate limit: waiting {:.1}s for slot",
                self.backoff_delay.as_secs_f64()
            );
            tokio::time::sleep(self.backoff_delay).await;
            self.prune_old_timestamps();
        }

        Ok(())
    }

    /// Current request count within the rolling window.
    pub fn requests_in_current_window(&mut self) -> i32 {
        self.prune_old_timestamps();
        self.request_timestamps.len() as i32
    }

    /// Remaining slots before hitting the rate limit.
    pub fn remaining_slots(&mut self) -> i32 {
        (self.max_requests_per_minute - self.requests_in_current_window()).max(0)
    }

    /// Seconds until the oldest request falls out of the 60s window.
    pub fn seconds_until_next_slot(&self) -> f64 {
        if let Some(oldest) = self.request_timestamps.first() {
            let window_expiry = *oldest + Duration::from_secs(60);
            let now = Instant::now();
            if window_expiry > now {
                return (window_expiry - now).as_secs_f64();
            }
        }
        0.0
    }

    // ── Private ───────────────────────────────

    fn prune_old_timestamps(&mut self) {
        let cutoff = Instant::now() - Duration::from_secs(60);
        self.request_timestamps.retain(|t| *t > cutoff);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_under_limit() {
        let mut limiter = RateLimitManager::new(5);
        assert!(limiter.can_make_request());
        assert_eq!(limiter.remaining_slots(), 5);
    }

    #[test]
    fn test_at_limit() {
        let mut limiter = RateLimitManager::new(2);
        limiter.record_request();
        limiter.record_request();
        assert!(!limiter.can_make_request());
        assert_eq!(limiter.remaining_slots(), 0);
    }

    #[test]
    fn test_backoff_doubles() {
        let mut limiter = RateLimitManager::new(10);
        let initial = limiter.backoff_delay;
        limiter.record_error();
        assert_eq!(limiter.backoff_delay, initial * 2);
        limiter.record_error();
        assert_eq!(limiter.backoff_delay, initial * 4);
    }

    #[test]
    fn test_success_resets_backoff() {
        let mut limiter = RateLimitManager::new(10);
        limiter.record_error();
        limiter.record_error();
        limiter.record_success();
        assert_eq!(
            limiter.backoff_delay,
            Duration::from_secs_f64(AppConfig::INITIAL_BACKOFF_SECONDS)
        );
    }
}
