//! System prompt cache — shared port of the macOS `SystemPromptCache` actor
//! (`Sources/MeetingFlow/Services/AI/SystemPromptCache.swift`) and the Windows
//! `SystemPromptCache.cs`.
//!
//! Caches the Gemini "cached content" resource name keyed by a SHA-256 hash of
//! the system prompt (plus an optional profile hash), so identical system
//! instructions across requests can be referenced instead of resent.
//!
//! Semantics are the union of the two platform implementations:
//! - profile-hash tracking comes from the Swift version (Windows passes `None`
//!   until it adopts profile hashing);
//! - the blank-name guard + trim on `store` comes from the C# version;
//! - `select_cached_content_header` is the pure part of the C#
//!   `StoreFromResponseHeaders` (header iteration stays native).

use std::sync::Mutex;

use sha2::{Digest, Sha256};

#[derive(Default)]
struct State {
    /// Server-side "cached content" resource name returned by Gemini's caching
    /// API. `None` means no cache exists yet — caller must send the full
    /// system instruction.
    cached_content_name: Option<String>,
    /// SHA-256 (lowercase hex) of the last system prompt that was cached.
    content_hash: Option<String>,
    /// Profile hash when the cache was last valid.
    profile_hash: Option<i64>,
}

/// Thread-safe system-prompt cache. Exported as a UniFFI object; each platform
/// wraps its process-wide singleton around one instance.
#[derive(Default, uniffi::Object)]
pub struct SystemPromptCache {
    state: Mutex<State>,
}

#[uniffi::export]
impl SystemPromptCache {
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self::default()
    }

    /// Returns the cached content name if the system prompt hash AND the
    /// profile hash both match the stored entry, or `None` if the cache is
    /// stale / not yet created.
    ///
    /// Platforms that don't track a profile hash pass `None` consistently to
    /// both `get_if_valid` and `store`.
    pub fn get_if_valid(&self, system_prompt: String, profile_hash: Option<i64>) -> Option<String> {
        let hash = sha256_hex(&system_prompt);
        let state = self.lock();
        if state.content_hash.as_deref() == Some(hash.as_str())
            && state.profile_hash == profile_hash
        {
            state.cached_content_name.clone()
        } else {
            None
        }
    }

    /// Store a cached content name returned by the Gemini caching API.
    ///
    /// The name is trimmed; blank names are rejected (returns `false` and the
    /// existing entry is left untouched). Returns `true` when stored.
    pub fn store(&self, name: String, system_prompt: String, profile_hash: Option<i64>) -> bool {
        let trimmed = name.trim();
        if trimmed.is_empty() {
            return false;
        }
        let mut state = self.lock();
        state.cached_content_name = Some(trimmed.to_string());
        state.content_hash = Some(sha256_hex(&system_prompt));
        state.profile_hash = profile_hash;
        true
    }

    /// Invalidate the cache (profile changed, explicit clear, etc.).
    pub fn invalidate(&self) {
        *self.lock() = State::default();
    }

    /// True when a valid cached content name exists.
    pub fn is_cached(&self) -> bool {
        self.lock().cached_content_name.is_some()
    }
}

impl SystemPromptCache {
    fn lock(&self) -> std::sync::MutexGuard<'_, State> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

/// One response header as `(name, value)`. Multi-valued headers are passed as
/// repeated entries in request order.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CacheHeaderEntry {
    pub name: String,
    pub value: String,
}

/// Pick the cached-content name out of a response's headers.
///
/// Candidate header names are checked in priority order (matching the C#
/// `StoreFromResponseHeaders`); names compare case-insensitively. For each
/// candidate, the first entry with that name is consulted: a non-blank value
/// wins, a blank one falls through to the next candidate.
#[uniffi::export]
pub fn select_cached_content_header(headers: Vec<CacheHeaderEntry>) -> Option<String> {
    const CANDIDATES: [&str; 3] = [
        "x-cached-content",
        "x-cached-content-name",
        "x-system-prompt-cache",
    ];
    for candidate in CANDIDATES {
        if let Some(entry) = headers
            .iter()
            .find(|h| h.name.eq_ignore_ascii_case(candidate))
        {
            let value = entry.value.trim();
            if !value.is_empty() {
                return Some(value.to_string());
            }
        }
    }
    None
}

fn sha256_hex(text: &str) -> String {
    let digest = Sha256::digest(text.as_bytes());
    digest.iter().map(|b| format!("{b:02x}")).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn header(name: &str, value: &str) -> CacheHeaderEntry {
        CacheHeaderEntry {
            name: name.to_string(),
            value: value.to_string(),
        }
    }

    #[test]
    fn miss_before_any_store() {
        let cache = SystemPromptCache::new();
        assert_eq!(cache.get_if_valid("prompt".into(), Some(1)), None);
        assert!(!cache.is_cached());
    }

    #[test]
    fn hit_when_prompt_and_profile_match() {
        let cache = SystemPromptCache::new();
        assert!(cache.store("cachedContents/abc".into(), "prompt".into(), Some(7)));
        assert_eq!(
            cache.get_if_valid("prompt".into(), Some(7)),
            Some("cachedContents/abc".into())
        );
        assert!(cache.is_cached());
    }

    #[test]
    fn miss_when_prompt_changes() {
        let cache = SystemPromptCache::new();
        cache.store("name".into(), "prompt A".into(), Some(7));
        assert_eq!(cache.get_if_valid("prompt B".into(), Some(7)), None);
    }

    #[test]
    fn miss_when_profile_hash_changes() {
        let cache = SystemPromptCache::new();
        cache.store("name".into(), "prompt".into(), Some(7));
        assert_eq!(cache.get_if_valid("prompt".into(), Some(8)), None);
    }

    #[test]
    fn none_profile_hash_roundtrips() {
        // Windows path: no profile hashing, passes None everywhere.
        let cache = SystemPromptCache::new();
        cache.store("name".into(), "prompt".into(), None);
        assert_eq!(cache.get_if_valid("prompt".into(), None), Some("name".into()));
        // A profiled lookup against an unprofiled store is stale by definition.
        assert_eq!(cache.get_if_valid("prompt".into(), Some(1)), None);
    }

    #[test]
    fn store_trims_name() {
        let cache = SystemPromptCache::new();
        assert!(cache.store("  padded  ".into(), "prompt".into(), None));
        assert_eq!(cache.get_if_valid("prompt".into(), None), Some("padded".into()));
    }

    #[test]
    fn blank_name_rejected_and_leaves_entry_untouched() {
        let cache = SystemPromptCache::new();
        cache.store("keep".into(), "prompt".into(), None);
        assert!(!cache.store("   ".into(), "other".into(), None));
        assert_eq!(cache.get_if_valid("prompt".into(), None), Some("keep".into()));
    }

    #[test]
    fn invalidate_clears_everything() {
        let cache = SystemPromptCache::new();
        cache.store("name".into(), "prompt".into(), Some(7));
        cache.invalidate();
        assert_eq!(cache.get_if_valid("prompt".into(), Some(7)), None);
        assert!(!cache.is_cached());
    }

    #[test]
    fn sha256_matches_known_vector() {
        // Guards against accidental hash-algorithm/encoding changes: the hash
        // must stay SHA-256 lowercase hex (what the Swift actor produced).
        assert_eq!(
            sha256_hex("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }

    #[test]
    fn header_priority_order_wins() {
        let name = select_cached_content_header(vec![
            header("x-system-prompt-cache", "third"),
            header("x-cached-content", "first"),
            header("x-cached-content-name", "second"),
        ]);
        assert_eq!(name, Some("first".into()));
    }

    #[test]
    fn header_names_match_case_insensitively() {
        let name = select_cached_content_header(vec![header("X-Cached-Content", " abc ")]);
        assert_eq!(name, Some("abc".into()));
    }

    #[test]
    fn blank_header_value_falls_through_to_next_candidate() {
        let name = select_cached_content_header(vec![
            header("x-cached-content", "   "),
            header("x-cached-content-name", "fallback"),
        ]);
        assert_eq!(name, Some("fallback".into()));
    }

    #[test]
    fn no_matching_headers_returns_none() {
        assert_eq!(
            select_cached_content_header(vec![header("content-type", "application/json")]),
            None
        );
    }
}
