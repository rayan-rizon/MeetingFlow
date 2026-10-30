//! Response cache pure logic — port of the deterministic parts of
//! `Sources/MeetingFlow/Services/Response/ResponseCache.swift`.
//!
//! ## Ported (pure, deterministic)
//! - `scopedKey` composition with the `_mf_scope_` separator
//! - `_mf_scope_` parsing helpers (scope-hash extraction, stale detection)
//! - `evictionScore`, `evictIfOverCapacity`, `trimToSize`
//! - `isExpired`
//! - LRU bookkeeping (`touchLRU`, insert/evict, `min`-by-timestamp selection)
//! - `estimatedMemoryBytes`
//!
//! ## NOT ported (kept native by design)
//! - SQLite L2 storage, CryptoKit AES/SHA, Keychain
//! - `NLEmbedding` semantic lookup
//! - `normalizeKeyText` (Foundation `.folding` uses ICU) — callers pass an
//!   already-normalized question/key in.
//!
//! ## Time handling
//! Swift uses wall-clock `Date()`. To keep this layer pure and unit-testable,
//! all time-dependent operations take an explicit `now` (epoch seconds, `i64`).
//! Entry timestamps (`created_at`, `last_accessed_at`) are likewise `i64`.

use crate::response_text_processor::is_ambiguous_follow_up_question;
use crate::config::AppConfig;
use std::collections::HashMap;

pub const SCOPE_SEPARATOR: &str = "_mf_scope_";

/// A cached response entry (pure-logic mirror of Swift `CacheEntry`, with time
/// represented as epoch seconds for determinism).
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct CacheEntryRecord {
    pub key: String,
    pub answer: String,
    pub model: String,
    pub confidence: f32,
    pub question_category: String,
    pub hit_count: i32,
    /// Creation time, epoch seconds.
    pub created_at: i64,
    /// Last access time, epoch seconds.
    pub last_accessed_at: i64,
    pub token_count: i32,
}

/// Compose a scoped cache key from already-normalized parts.
///
/// Mirrors Swift `scopedKey(for:profile:category:policy:)`, which joins
/// `[normalizedQuestion, category.rawValue, policyKey, scopeHash]` with the
/// `_mf_scope_` separator. The native layer supplies the normalized question
/// (Foundation folding), the SHA-256 scope hash, and the policy variant key
/// (defaulting to "default" when no policy).
#[uniffi::export]
pub fn scoped_key(
    normalized_question: String,
    category_raw: String,
    policy_key: String,
    scope_hash: String,
) -> String {
    [normalized_question, category_raw, policy_key, scope_hash].join(SCOPE_SEPARATOR)
}

/// Whether an entry is expired given the current time.
/// Mirrors `Date().timeIntervalSince(createdAt) > cacheExpirySeconds`.
#[uniffi::export]
pub fn is_expired(created_at: i64, now: i64) -> bool {
    ((now - created_at) as f64) > AppConfig::CACHE_EXPIRY_SECONDS
}

/// Extract the scope hash (4th component) from a composite key, if present.
/// Returns `None` when the key has fewer than 4 components.
#[uniffi::export]
pub fn scope_hash_of(key: String) -> Option<String> {
    let parts: Vec<&str> = key.split(SCOPE_SEPARATOR).collect();
    if parts.len() >= 4 {
        Some(parts[3].to_string())
    } else {
        None
    }
}

/// Whether a key is "stale" relative to the current profile hash — i.e. the key
/// has the expected 4-component scoped shape and its last component differs from
/// `current_hash`. Mirrors `invalidateStaleProfileEntries`'s per-key predicate
/// (note Swift checks `components.last`, the final element, not strictly index 3).
#[uniffi::export]
pub fn is_stale_profile_key(key: String, current_hash: String) -> bool {
    let parts: Vec<&str> = key.split(SCOPE_SEPARATOR).collect();
    if parts.len() < 4 {
        return false;
    }
    *parts.last().unwrap() != current_hash
}

/// In-memory LRU response cache reproducing the deterministic bookkeeping and
/// eviction semantics of the Swift `ResponseCache` memory tier.
#[derive(uniffi::Object)]
pub struct ResponseMemoryCache {
    inner: std::sync::Mutex<CacheState>,
}

struct CacheState {
    entries: HashMap<String, CacheEntryRecord>,
    access_timestamps: HashMap<String, i64>,
}

#[uniffi::export]
impl ResponseMemoryCache {
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self {
            inner: std::sync::Mutex::new(CacheState {
                entries: HashMap::new(),
                access_timestamps: HashMap::new(),
            }),
        }
    }

    /// Number of entries currently held in memory.
    pub fn count(&self) -> u32 {
        self.lock().entries.len() as u32
    }

    /// Estimated memory used by in-memory entries (bytes).
    /// Mirrors `answer.utf8.count + key.utf8.count + 64` per entry.
    pub fn estimated_memory_bytes(&self) -> u64 {
        let state = self.lock();
        state.entries.values().map(Self::entry_size).sum()
    }

    /// Insert an entry and record its access time (mirrors `insertToMemory` +
    /// `touchLRU`). Then evict if over the item-count capacity (mirrors `set`'s
    /// trailing `evictIfOverCapacity()`).
    pub fn insert(&self, entry: CacheEntryRecord) {
        let mut state = self.lock();
        let key = entry.key.clone();
        let now = entry.last_accessed_at;
        state.entries.insert(key.clone(), entry);
        state.access_timestamps.insert(key, now);
        Self::evict_if_over_capacity(&mut state);
    }

    /// Look up a non-expired entry, touching its LRU timestamp on hit. Mirrors
    /// the memory-tier path of `exactLookup`/`get`: expired entries are evicted
    /// and treated as a miss.
    pub fn get(&self, key: String, now: i64) -> Option<CacheEntryRecord> {
        let mut state = self.lock();
        let entry = state.entries.get(&key).cloned();
        match entry {
            Some(e) => {
                if is_expired(e.created_at, now) {
                    state.entries.remove(&key);
                    state.access_timestamps.remove(&key);
                    None
                } else {
                    state.access_timestamps.insert(key, now);
                    Some(e)
                }
            }
            None => None,
        }
    }

    /// Remove a single entry (mirrors `evictFromMemory`).
    pub fn remove(&self, key: String) {
        let mut state = self.lock();
        state.entries.remove(&key);
        state.access_timestamps.remove(&key);
    }

    /// Remove all entries.
    pub fn clear_all(&self) {
        let mut state = self.lock();
        state.entries.clear();
        state.access_timestamps.clear();
    }

    /// Eviction score for a key at the given `now`. Higher = more evictable.
    /// Mirrors `evictionScore(for:)`:
    /// `daysSinceAccess - 2*confidence - 0.5*hitCount`, with orphaned keys
    /// scoring `+inf`.
    pub fn eviction_score(&self, key: String, now: i64) -> f64 {
        let state = self.lock();
        Self::eviction_score_locked(&state, &key, now)
    }

    /// Evict LRU entries until estimated memory usage is at/below `target_bytes`.
    /// Mirrors `trimToSize`: repeatedly drop the entry with the oldest access
    /// timestamp.
    pub fn trim_to_size(&self, target_bytes: u64) {
        let mut state = self.lock();
        let mut bytes: u64 = state.entries.values().map(Self::entry_size).sum();
        if bytes <= target_bytes {
            return;
        }

        // Build the eviction order once. The previous loop rescanned the full
        // entry and timestamp maps after every removal, making a deep trim
        // quadratic while holding the cache mutex.
        let mut eviction_order: Vec<(i64, String, u64)> = state
            .entries
            .iter()
            .map(|(key, entry)| {
                let accessed = state
                    .access_timestamps
                    .get(key)
                    .copied()
                    .unwrap_or(i64::MIN);
                (accessed, key.clone(), Self::entry_size(entry))
            })
            .collect();
        eviction_order.sort_unstable_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));

        for (_, key, entry_bytes) in eviction_order {
            if bytes <= target_bytes {
                break;
            }
            if state.entries.remove(&key).is_some() {
                bytes = bytes.saturating_sub(entry_bytes);
            }
            state.access_timestamps.remove(&key);
        }
    }

    /// Evict entries whose key's final component differs from `current_hash`.
    /// Mirrors `invalidateStaleProfileEntries`.
    pub fn invalidate_stale_profile_entries(&self, current_hash: String) -> u32 {
        let mut state = self.lock();
        let stale: Vec<String> = state
            .entries
            .keys()
            .filter(|k| is_stale_profile_key((*k).clone(), current_hash.clone()))
            .cloned()
            .collect();
        for k in &stale {
            state.entries.remove(k);
            state.access_timestamps.remove(k);
        }
        stale.len() as u32
    }
}

impl ResponseMemoryCache {
    fn lock(&self) -> std::sync::MutexGuard<'_, CacheState> {
        self.inner
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn entry_size(entry: &CacheEntryRecord) -> u64 {
        entry.answer.len() as u64 + entry.key.len() as u64 + 64
    }

    fn eviction_score_locked(state: &CacheState, key: &str, now: i64) -> f64 {
        let last_access = *state.access_timestamps.get(key).unwrap_or(&now);
        let days_since_access = (now - last_access) as f64 / 86400.0;
        match state.entries.get(key) {
            None => f64::MAX,
            Some(entry) => {
                let confidence = entry.confidence as f64;
                let hit_count = entry.hit_count as f64;
                days_since_access - (2.0 * confidence) - (0.5 * hit_count)
            }
        }
    }

    /// Mirrors `evictIfOverCapacity`: while count exceeds `CACHE_MAX_ITEMS`,
    /// evict the entry with the maximum eviction score.
    ///
    /// Uses the entries' own `last_accessed_at` as `now` for scoring — this
    /// matches Swift only up to the wall-clock difference; since Swift's
    /// `evictionScore` reads `Date()` at call time and all candidates share that
    /// `now`, the *relative* ordering depends only on each key's stored access
    /// timestamp, confidence, and hit count, all of which are reproduced here.
    /// We use the newest access timestamp among entries as the common `now`.
    fn evict_if_over_capacity(state: &mut CacheState) {
        while state.entries.len() > AppConfig::CACHE_MAX_ITEMS {
            let now = state.access_timestamps.values().copied().max().unwrap_or(0);
            // Pick key with the maximum eviction score; tie-break on key for
            // determinism.
            let evict = state
                .entries
                .keys()
                .cloned()
                .map(|k| {
                    let score = Self::eviction_score_locked(state, &k, now);
                    (k, score)
                })
                .max_by(|a, b| {
                    a.1.partial_cmp(&b.1)
                        .unwrap_or(std::cmp::Ordering::Equal)
                        .then_with(|| a.0.cmp(&b.0))
                })
                .map(|(k, _)| k);
            match evict {
                Some(k) => {
                    state.entries.remove(&k);
                    state.access_timestamps.remove(&k);
                }
                None => break,
            }
        }
    }
}

impl Default for ResponseMemoryCache {
    fn default() -> Self {
        Self::new()
    }
}

/// Words that point at the conversation rather than a topic.
const CONTEXT_WORDS: &[&str] = &[
    "that", "this", "these", "those", "it", "its", "they", "them", "their", "he", "she", "him",
    "her", "there", "then", "we", "our", "us", "i", "my", "earlier", "before", "previous",
    "previously", "last", "again", "already", "just", "now", "today", "tomorrow", "yesterday",
    "next", "current", "latest", "recent", "else", "other", "another", "same",
];
/// Phrases whose answer is a reaction to what was just said.
const CONTEXT_PHRASES: &[&str] = &[
    "what do you think",
    "do you agree",
    "your thoughts",
    "what about",
    "how about",
    "and you",
    "why not",
    "how so",
];
/// Too few words to carry their own topic ("Why is that?", "Go on.").
const MINIMUM_SELF_CONTAINED_WORDS: usize = 4;

/// Whether a question means the same thing in every meeting, so its answer can
/// be reused. A cached answer has no conversation behind it: "What do you
/// think?" once replayed a billing migration answer into a hiring discussion.
/// A wrong "no" only costs one fresh answer, so anything unclear is a "no".
#[uniffi::export]
pub fn is_self_contained_question(text: &str, language: &str) -> bool {
    if language != "en" {
        return false;
    }
    let lowered = text.to_lowercase();
    if CONTEXT_PHRASES.iter().any(|phrase| lowered.contains(phrase))
        || is_ambiguous_follow_up_question(text.to_string())
    {
        return false;
    }
    let words: Vec<&str> = lowered
        .split(|c: char| !c.is_alphanumeric())
        .filter(|word| !word.is_empty())
        .collect();
    words.len() >= MINIMUM_SELF_CONTAINED_WORDS
        && !words.iter().any(|word| CONTEXT_WORDS.contains(word))
}

#[cfg(test)]
mod tests {
    use super::*;

    const DAY: i64 = 86400;

    fn entry(
        key: &str,
        answer: &str,
        confidence: f32,
        hits: i32,
        created: i64,
        accessed: i64,
    ) -> CacheEntryRecord {
        CacheEntryRecord {
            key: key.to_string(),
            answer: answer.to_string(),
            model: "openai/gpt-6-luna".to_string(),
            confidence,
            question_category: "competency".to_string(),
            hit_count: hits,
            created_at: created,
            last_accessed_at: accessed,
            token_count: (answer.len() / 4) as i32,
        }
    }

    #[test]
    fn only_a_question_that_stands_alone_is_reusable() {
        for question in [
            "Tell me about yourself.",
            "What is 17% of 2,340?",
            "What is the difference between TCP and UDP?",
        ] {
            assert!(is_self_contained_question(question, "en"), "{question}");
        }
        for question in [
            "What do you think?",
            "What do you think about pricing?",
            "Could you elaborate on that?",
            "Why is that?",
            "Go on.",
            "What does this slide show?",
            "How do we migrate the billing database?",
            "What did I just ask you?",
            "And what about the other option?",
        ] {
            assert!(!is_self_contained_question(question, "en"), "{question}");
        }
        assert!(!is_self_contained_question("Tell me about yourself.", "bn"));
    }

    #[test]
    fn scoped_key_joins_with_separator() {
        let k = scoped_key(
            "tell me about yourself".to_string(),
            "competency".to_string(),
            "default".to_string(),
            "abc123".to_string(),
        );
        assert_eq!(
            k,
            "tell me about yourself_mf_scope_competency_mf_scope_default_mf_scope_abc123"
        );
    }

    #[test]
    fn scope_hash_extraction() {
        let k = scoped_key(
            "q".to_string(),
            "cat".to_string(),
            "pol".to_string(),
            "hash9".to_string(),
        );
        assert_eq!(scope_hash_of(k), Some("hash9".to_string()));
        assert_eq!(scope_hash_of("noscope".to_string()), None);
        assert_eq!(scope_hash_of("a_mf_scope_b".to_string()), None);
    }

    #[test]
    fn stale_profile_key_detection() {
        let k = scoped_key(
            "q".to_string(),
            "cat".to_string(),
            "pol".to_string(),
            "oldhash".to_string(),
        );
        assert!(is_stale_profile_key(k.clone(), "newhash".to_string()));
        assert!(!is_stale_profile_key(k, "oldhash".to_string()));
        // Non-scoped keys are never stale.
        assert!(!is_stale_profile_key(
            "plainkey".to_string(),
            "x".to_string()
        ));
    }

    #[test]
    fn expiry_boundary() {
        let created = 0;
        let exactly = AppConfig::CACHE_EXPIRY_SECONDS as i64;
        // Strictly greater than threshold expires.
        assert!(!is_expired(created, exactly)); // equal → not expired (> is strict)
        assert!(is_expired(created, exactly + 1));
        assert!(!is_expired(created, exactly - 1));
    }

    #[test]
    fn get_returns_fresh_and_touches_lru() {
        let cache = ResponseMemoryCache::new();
        cache.insert(entry("k1", "hello world answer", 0.9, 0, 0, 0));
        let now = 10 * DAY; // still within 7-day? no — 10 days > 7 days expiry.
                            // 10 days exceeds 7-day TTL → expired → miss + evicted.
        assert!(cache.get("k1".to_string(), now).is_none());
        assert_eq!(cache.count(), 0);
    }

    #[test]
    fn get_within_ttl_hits_and_updates_access() {
        let cache = ResponseMemoryCache::new();
        cache.insert(entry("k1", "hello world answer", 0.9, 0, 0, 0));
        let now = 2 * DAY;
        let hit = cache.get("k1".to_string(), now);
        assert!(hit.is_some());
        // LRU timestamp updated to `now`. (f32 score vs f64 literal → epsilon compare.)
        assert!((cache.eviction_score("k1".to_string(), now) - (0.0 - 1.8 - 0.0)).abs() < 1e-4);
    }

    #[test]
    fn eviction_score_formula() {
        let cache = ResponseMemoryCache::new();
        // created/accessed at t=0, confidence 0.5, 4 hits.
        cache.insert(entry("k", "ans", 0.5, 4, 0, 0));
        let now = 3 * DAY;
        // daysSinceAccess(3) - 2*0.5 - 0.5*4 = 3 - 1 - 2 = 0.0
        assert_eq!(cache.eviction_score("k".to_string(), now), 0.0);
    }

    #[test]
    fn eviction_score_orphan_key_is_max() {
        let cache = ResponseMemoryCache::new();
        assert_eq!(cache.eviction_score("missing".to_string(), 0), f64::MAX);
    }

    #[test]
    fn trim_to_size_evicts_lru_first() {
        let cache = ResponseMemoryCache::new();
        // Three ~big entries; oldest access should go first.
        cache.insert(entry("old", &"a".repeat(200), 0.9, 0, 0, 0));
        cache.insert(entry("mid", &"b".repeat(200), 0.9, 0, 0, 100));
        cache.insert(entry("new", &"c".repeat(200), 0.9, 0, 0, 200));
        // Each ~ 200 + 3 + 64 = 267 bytes; total ~801. Trim to fit 2 entries.
        cache.trim_to_size(600);
        assert!(cache.get("new".to_string(), 0).is_some());
        assert!(cache.get("mid".to_string(), 0).is_some());
        assert!(cache.get("old".to_string(), 0).is_none());
    }

    #[test]
    fn trim_to_size_handles_large_deep_trim_in_lru_order() {
        let cache = ResponseMemoryCache::new();
        for index in 0..2_000 {
            let key = format!("k{index:04}");
            cache.insert(entry(&key, &"x".repeat(128), 0.9, 0, 0, index));
        }

        cache.trim_to_size(200);

        assert_eq!(cache.count(), 1);
        assert!(cache.get("k1999".to_string(), 0).is_some());
    }

    #[test]
    fn estimated_memory_bytes() {
        let cache = ResponseMemoryCache::new();
        cache.insert(entry("key", "answer", 0.9, 0, 0, 0));
        // answer.len()=6, key.len()=3, +64 = 73
        assert_eq!(cache.estimated_memory_bytes(), 73);
    }

    #[test]
    fn invalidate_stale_profile_entries_removes_only_stale() {
        let cache = ResponseMemoryCache::new();
        let fresh = scoped_key("q1".into(), "c".into(), "p".into(), "H".into());
        let stale = scoped_key("q2".into(), "c".into(), "p".into(), "OLD".into());
        cache.insert(entry(&fresh, "a1", 0.9, 0, 0, 0));
        cache.insert(entry(&stale, "a2", 0.9, 0, 0, 0));
        let removed = cache.invalidate_stale_profile_entries("H".to_string());
        assert_eq!(removed, 1);
        assert!(cache.get(fresh, 0).is_some());
        assert!(cache.get(stale, 0).is_none());
    }

    #[test]
    fn remove_and_clear() {
        let cache = ResponseMemoryCache::new();
        cache.insert(entry("a", "x", 0.9, 0, 0, 0));
        cache.insert(entry("b", "y", 0.9, 0, 0, 0));
        cache.remove("a".to_string());
        assert_eq!(cache.count(), 1);
        cache.clear_all();
        assert_eq!(cache.count(), 0);
    }
}
