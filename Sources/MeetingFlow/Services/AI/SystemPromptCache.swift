import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — hash + cache-state logic
#else
import CryptoKit
#endif

// MARK: - SystemPromptCache
//
// Caches the system instruction by its content hash so identical payloads
// across requests aren't re-processed. When the user's profile changes
// the hash changes and the cache is automatically invalidated.
//
// **How it helps:**
// - Gemini's `system_instruction` field is sent with every request.
//   When the content doesn't change between requests (which it rarely does
//   within a session), we can tell GeminiAPIClient to include a
//   `cached_content` reference instead of resending the full prompt,
//   reducing input token billing by ~75%.
//
// **Design:**
// - Actor isolation because the cache is shared across streaming calls.
// - SHA-256 hash of the system prompt text is the cache key.
// - When `getOrCreate` returns a non-nil cached content name the caller
//   should include it in the API request headers.
// - When the profile hash changes, `invalidate()` clears the stale entry.
//
// The hash/state machine lives in the shared Rust core; this actor is a thin
// platform façade (same layout as CircuitBreaker).

/// Gemini's cached-content resources are bound to the model that created them:
/// a name minted for `gemini-2.5-pro` is rejected outright when replayed against
/// `gemini-2.5-flash`. The cache must therefore be *partitioned* by model.
///
/// One slot shared by every model was not merely a missing key — it thrashed.
/// A turn is answered on the primary model while alternatives, filler intents
/// and background prefetch run on Flash / Flash-Lite, and whichever finished
/// last overwrote the single slot. The next user turn then missed its own
/// cache and resent the whole system instruction — 1,000–3,000 tokens billed
/// at full rate, on the latency-critical path, once per turn.
///
/// Each model therefore gets its own cache instance rather than sharing one
/// keyed slot, which keeps the shared core's state machine as the single source
/// of truth for *what* a valid entry is while letting several coexist.
func systemPromptCacheKeyHash(profileHash: Int, model: GeminiModel) -> Int {
    var hasher = Hasher()
    hasher.combine(profileHash)
    hasher.combine(model.rawValue)
    return hasher.finalize()
}

#if canImport(MeetingFlowCore)

public actor SystemPromptCache {

    // MARK: - Singleton

    public static let shared = SystemPromptCache()

    /// One shared-core cache per model. The core keeps a single entry, which is
    /// correct *per model*; partitioning here is what stops a Flash-Lite
    /// prefetch evicting the primary model's entry.
    private var cores: [GeminiModel: MeetingFlowCore.SystemPromptCache] = [:]

    private init() {}

    private func core(for model: GeminiModel) -> MeetingFlowCore.SystemPromptCache {
        if let existing = cores[model] { return existing }
        let created = MeetingFlowCore.SystemPromptCache()
        cores[model] = created
        return created
    }

    // MARK: - Public API

    /// Returns the cached content name if the system prompt hasn't changed,
    /// or nil if the cache is stale / not yet created.
    ///
    /// Callers should still send the full `system_instruction` on the first
    /// request (or after invalidation) and store the resulting cached-content
    /// name via `store(name:for:profileHash:)`.
    public func getIfValid(for systemPrompt: String, profileHash: Int, model: GeminiModel) -> String? {
        core(for: model).getIfValid(
            systemPrompt: systemPrompt,
            profileHash: Int64(systemPromptCacheKeyHash(profileHash: profileHash, model: model))
        )
    }

    /// Store a cached content name returned by the Gemini caching API.
    /// Blank names are ignored (core-side guard).
    public func store(name: String, for systemPrompt: String, profileHash: Int, model: GeminiModel) {
        if core(for: model).store(
            name: name,
            systemPrompt: systemPrompt,
            profileHash: Int64(systemPromptCacheKeyHash(profileHash: profileHash, model: model))
        ) {
            AppLogger.ai.info("SystemPromptCache: stored \(name, privacy: .public) for \(model.rawValue, privacy: .public)")
        }
    }

    /// Invalidate the cache (profile changed, explicit clear, etc.)
    /// Invalidate every model's entry — the profile changed, so no prompt that
    /// any of them cached is still current.
    public func invalidate() {
        for core in cores.values { core.invalidate() }
        cores.removeAll()
        AppLogger.ai.info("SystemPromptCache: invalidated")
    }

    /// True when any model holds a valid cached content name.
    public var isCached: Bool { cores.values.contains { $0.isCached() } }
}

#else

public actor SystemPromptCache {

    // MARK: - Singleton

    public static let shared = SystemPromptCache()
    private init() {}

    // MARK: - State

    /// One entry per model. See the note on `systemPromptCacheKeyHash` for why
    /// a single shared slot thrashed rather than merely mis-keying.
    private struct Entry {
        /// The server-side "cached content" resource name from Gemini's caching API.
        let cachedContentName: String
        /// SHA-256 of the system prompt this name was minted for.
        let contentHash: String
        /// Combined profile + model key at the time of storage.
        let keyHash: Int
    }

    private var entries: [GeminiModel: Entry] = [:]

    // MARK: - Public API

    /// Returns the cached content name if the system prompt hasn't changed,
    /// or nil if the cache is stale / not yet created.
    public func getIfValid(for systemPrompt: String, profileHash: Int, model: GeminiModel) -> String? {
        guard let entry = entries[model] else { return nil }
        let hash = Self.sha256(systemPrompt)
        let key = systemPromptCacheKeyHash(profileHash: profileHash, model: model)
        guard hash == entry.contentHash, key == entry.keyHash else {
            return nil // stale, a different profile, or not yet cached
        }
        return entry.cachedContentName
    }

    /// Store a cached content name returned by the Gemini caching API.
    public func store(name: String, for systemPrompt: String, profileHash: Int, model: GeminiModel) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        entries[model] = Entry(
            cachedContentName: name,
            contentHash: Self.sha256(systemPrompt),
            keyHash: systemPromptCacheKeyHash(profileHash: profileHash, model: model)
        )
        AppLogger.ai.info("SystemPromptCache: stored \(name, privacy: .public) for \(model.rawValue, privacy: .public)")
    }

    /// Invalidate every model's entry (profile changed, explicit clear, etc.)
    public func invalidate() {
        entries.removeAll()
        AppLogger.ai.info("SystemPromptCache: invalidated")
    }

    /// True when any model holds a valid cached content name.
    public var isCached: Bool { !entries.isEmpty }

    // MARK: - Helpers

    private static func sha256(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

#endif
