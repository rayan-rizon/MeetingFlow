//! Dead-letter queue for failed API requests during transient network blips.
//!
//! Port of the PURE data-model + bookkeeping of `DeadLetterQueue.swift`:
//! enqueue, expiry, pruning, and retry-count accounting. The actual retry loop
//! (`retryAll`) drives `URLSession` and stays native — this exposes the pure
//! decisions (eligibility, expiry, prune) so the platform layer can run the
//! async retry while Rust owns the state.
//!
//! Entries expire after `AppConfig::DEAD_LETTER_EXPIRY_SECONDS` and are dropped
//! once they reach `AppConfig::DEAD_LETTER_MAX_RETRIES` attempts.

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use uuid::Uuid;

use crate::config::AppConfig;
use crate::models::GeminiModel;

// ─────────────────────────────────────────────
// MARK: - Entry
// ─────────────────────────────────────────────

/// A queued failed request. Mirrors `DeadLetterQueue.Entry` (Swift).
///
/// `created_at` is a monotonic `Instant` rather than a wall-clock `Date`; the
/// only observable use in Swift is the elapsed-time expiry check, so this is
/// behaviorally identical and immune to clock changes.
#[derive(Debug, Clone)]
struct Entry {
    id: Uuid,
    prompt: String,
    model: GeminiModel,
    temperature: f64,
    created_at: Instant,
    retry_count: i32,
}

impl Entry {
    /// Port of `Entry.isExpired`: elapsed time exceeds the configured expiry.
    fn is_expired(&self, now: Instant) -> bool {
        // A production entry is created with `Instant::now()`, but use the
        // saturating form so a future timestamp from a restored/test entry can
        // never turn routine queue maintenance into a process panic.
        now.saturating_duration_since(self.created_at)
            > Duration::from_secs_f64(AppConfig::DEAD_LETTER_EXPIRY_SECONDS)
    }
}

/// A snapshot of a queued entry, safe to hand across the FFI boundary so the
/// platform layer can drive the native `URLSession` retry. Mirrors the data the
/// Swift `retryAll` loop reads off each `Entry`.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct DeadLetterEntry {
    pub id: String,
    pub prompt: String,
    pub model: GeminiModel,
    pub temperature: f64,
    pub retry_count: i32,
}

// ─────────────────────────────────────────────
// MARK: - DeadLetterQueue
// ─────────────────────────────────────────────

/// Thread-safe dead-letter queue (no OS dependencies). Mirrors the Swift
/// `DeadLetterQueue` actor's pure state machine.
#[derive(uniffi::Object)]
pub struct DeadLetterQueue {
    inner: Mutex<Vec<Entry>>,
}

#[uniffi::export]
impl DeadLetterQueue {
    /// Create an empty queue.
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        Arc::new(Self {
            inner: Mutex::new(Vec::new()),
        })
    }

    /// Add a failed request to the queue. Prunes expired entries first, exactly
    /// like Swift `enqueue(prompt:model:temperature:)`.
    pub fn enqueue(&self, prompt: String, model: GeminiModel, temperature: f64) {
        let mut queue = self.lock();
        prune_expired(&mut queue, Instant::now());
        queue.push(Entry {
            id: Uuid::new_v4(),
            prompt,
            model,
            temperature,
            created_at: Instant::now(),
            retry_count: 0,
        });
    }

    /// Number of pending entries. Port of Swift `count`.
    pub fn count(&self) -> u32 {
        self.lock().len() as u32
    }

    /// Whether there are any pending retries. Port of Swift `hasPendingRetries`.
    pub fn has_pending_retries(&self) -> bool {
        !self.lock().is_empty()
    }

    /// Remove all expired entries. Port of Swift private `pruneExpired()`.
    /// Returns the number of entries pruned.
    pub fn prune_expired(&self) -> u32 {
        let mut queue = self.lock();
        prune_expired(&mut queue, Instant::now())
    }

    /// Clear all entries (e.g., on new session). Port of Swift `clearAll()`
    /// (minus the native `retryTask?.cancel()`, which has no Rust analogue).
    pub fn clear_all(&self) {
        self.lock().clear();
    }

    /// Snapshot the entries eligible for a retry pass, in queue order, after
    /// pruning expired ones. An entry is eligible when it is not expired and has
    /// not yet reached `DEAD_LETTER_MAX_RETRIES` — the exact guard the Swift
    /// `retryAll` loop applies before attempting each request. The platform
    /// layer iterates these and calls `record_retry_*` per outcome.
    pub fn retryable_entries(&self) -> Vec<DeadLetterEntry> {
        let now = Instant::now();
        let mut queue = self.lock();
        prune_expired(&mut queue, now);
        queue
            .iter()
            .filter(|e| !e.is_expired(now) && e.retry_count < AppConfig::DEAD_LETTER_MAX_RETRIES)
            .map(|e| DeadLetterEntry {
                id: e.id.to_string(),
                prompt: e.prompt.clone(),
                model: e.model,
                temperature: e.temperature,
                retry_count: e.retry_count,
            })
            .collect()
    }

    /// Record a successful retry: increment the attempt count, then drop the
    /// entry from the queue. Mirrors the Swift success branch (`retryCount += 1`
    /// then the entry is not re-added to `remaining`). Returns whether the entry
    /// was found.
    pub fn record_retry_success(&self, id: String) -> bool {
        let mut queue = self.lock();
        if let Some(pos) = queue.iter().position(|e| e.id.to_string() == id) {
            queue.remove(pos);
            true
        } else {
            false
        }
    }

    /// Record a failed retry: increment the attempt count, and drop the entry if
    /// it has now expired or exhausted its retries. Mirrors the Swift failure
    /// branch (`retryCount += 1`, then keep only `if !isExpired && retryCount <
    /// maxRetries`). Returns `true` if the entry remains queued for another pass.
    pub fn record_retry_failure(&self, id: String) -> bool {
        let now = Instant::now();
        let mut queue = self.lock();
        let Some(pos) = queue.iter().position(|e| e.id.to_string() == id) else {
            return false;
        };
        queue[pos].retry_count += 1;
        let keep = !queue[pos].is_expired(now)
            && queue[pos].retry_count < AppConfig::DEAD_LETTER_MAX_RETRIES;
        if !keep {
            queue.remove(pos);
        }
        keep
    }
}

impl DeadLetterQueue {
    fn lock(&self) -> std::sync::MutexGuard<'_, Vec<Entry>> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }
}

/// Remove expired entries in place; returns how many were removed.
fn prune_expired(queue: &mut Vec<Entry>, now: Instant) -> u32 {
    let before = queue.len();
    queue.retain(|e| !e.is_expired(now));
    (before - queue.len()) as u32
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;

    fn make_queue_with(entries: Vec<Entry>) -> DeadLetterQueue {
        DeadLetterQueue {
            inner: Mutex::new(entries),
        }
    }

    fn entry(retry_count: i32, age_secs: f64) -> Entry {
        Entry {
            id: Uuid::new_v4(),
            prompt: "p".to_string(),
            model: GeminiModel::Gemini25Flash,
            temperature: 0.4,
            created_at: Instant::now() - Duration::from_secs_f64(age_secs),
            retry_count,
        }
    }

    #[test]
    fn test_enqueue_increments_count() {
        let q = DeadLetterQueue::new();
        assert_eq!(q.count(), 0);
        assert!(!q.has_pending_retries());

        q.enqueue("hello".to_string(), GeminiModel::Gemini25Pro, 0.4);
        assert_eq!(q.count(), 1);
        assert!(q.has_pending_retries());

        q.enqueue("again".to_string(), GeminiModel::Gemini25Flash, 0.7);
        assert_eq!(q.count(), 2);
    }

    #[test]
    fn test_is_expired_boundary() {
        let now = Instant::now();
        // Just under the expiry window → not expired.
        let fresh = entry(0, AppConfig::DEAD_LETTER_EXPIRY_SECONDS - 1.0);
        assert!(!fresh.is_expired(now));
        // Well past the expiry window → expired.
        let stale = entry(0, AppConfig::DEAD_LETTER_EXPIRY_SECONDS + 1.0);
        assert!(stale.is_expired(now));
    }

    #[test]
    fn test_future_timestamp_is_not_expired_or_panicking() {
        let future = Entry {
            id: Uuid::new_v4(),
            prompt: "p".to_string(),
            model: GeminiModel::Gemini25Flash,
            temperature: 0.4,
            created_at: Instant::now() + Duration::from_secs(1),
            retry_count: 0,
        };

        assert!(!future.is_expired(Instant::now()));
    }

    #[test]
    fn test_enqueue_prunes_expired_first() {
        // One stale + one fresh entry already present.
        let q = make_queue_with(vec![
            entry(0, AppConfig::DEAD_LETTER_EXPIRY_SECONDS + 5.0),
            entry(0, 1.0),
        ]);
        // Enqueuing prunes the stale one, then appends the new entry.
        q.enqueue("new".to_string(), GeminiModel::Gemini25Flash, 0.4);
        // Fresh (1) + new (1) = 2; stale pruned.
        assert_eq!(q.count(), 2);
    }

    #[test]
    fn test_prune_expired_returns_count() {
        let q = make_queue_with(vec![
            entry(0, AppConfig::DEAD_LETTER_EXPIRY_SECONDS + 5.0),
            entry(0, AppConfig::DEAD_LETTER_EXPIRY_SECONDS + 5.0),
            entry(0, 1.0),
        ]);
        assert_eq!(q.prune_expired(), 2);
        assert_eq!(q.count(), 1);
    }

    #[test]
    fn test_retryable_entries_filters_expired_and_exhausted() {
        let q = make_queue_with(vec![
            entry(0, 1.0),                                         // eligible
            entry(AppConfig::DEAD_LETTER_MAX_RETRIES, 1.0),        // exhausted → excluded
            entry(0, AppConfig::DEAD_LETTER_EXPIRY_SECONDS + 5.0), // expired → pruned
        ]);
        let retryable = q.retryable_entries();
        assert_eq!(retryable.len(), 1);
        assert_eq!(retryable[0].retry_count, 0);
        // The expired entry was pruned by retryable_entries().
        assert_eq!(q.count(), 2);
    }

    #[test]
    fn test_max_retries_boundary() {
        // retry_count one below max → eligible.
        let q = make_queue_with(vec![entry(AppConfig::DEAD_LETTER_MAX_RETRIES - 1, 1.0)]);
        assert_eq!(q.retryable_entries().len(), 1);

        // retry_count at max → not eligible.
        let q = make_queue_with(vec![entry(AppConfig::DEAD_LETTER_MAX_RETRIES, 1.0)]);
        assert_eq!(q.retryable_entries().len(), 0);
    }

    #[test]
    fn test_record_retry_success_removes_entry() {
        let e = entry(0, 1.0);
        let id = e.id.to_string();
        let q = make_queue_with(vec![e]);
        assert!(q.record_retry_success(id.clone()));
        assert_eq!(q.count(), 0);
        // Unknown id → false.
        assert!(!q.record_retry_success(Uuid::new_v4().to_string()));
    }

    #[test]
    fn test_record_retry_failure_keeps_until_max() {
        let e = entry(0, 1.0);
        let id = e.id.to_string();
        let q = make_queue_with(vec![e]);

        // 0 → 1: kept (1 < 3).
        assert!(q.record_retry_failure(id.clone()));
        assert_eq!(q.count(), 1);
        // 1 → 2: kept (2 < 3).
        assert!(q.record_retry_failure(id.clone()));
        assert_eq!(q.count(), 1);
        // 2 → 3: dropped (3 not < 3).
        assert!(!q.record_retry_failure(id.clone()));
        assert_eq!(q.count(), 0);
    }

    #[test]
    fn test_record_retry_failure_drops_expired() {
        let e = entry(0, AppConfig::DEAD_LETTER_EXPIRY_SECONDS + 5.0);
        let id = e.id.to_string();
        let q = make_queue_with(vec![e]);
        // Expired entry → dropped on failure regardless of retry count.
        assert!(!q.record_retry_failure(id));
        assert_eq!(q.count(), 0);
    }

    #[test]
    fn test_clear_all() {
        let q = make_queue_with(vec![entry(0, 1.0), entry(0, 1.0)]);
        assert_eq!(q.count(), 2);
        q.clear_all();
        assert_eq!(q.count(), 0);
        assert!(!q.has_pending_retries());
    }
}
