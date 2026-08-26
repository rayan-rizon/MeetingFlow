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
/// `gemini-2.5-flash`. The cache key must therefore carry the model as well as
/// the prompt and the profile, or a model switch — which `AdaptiveModelSelector`
/// performs on its own whenever network quality drops, and which the compat
/// fallback performs on error — replays the wrong name and the request fails.
///
/// The model is folded into the profile dimension rather than added as a third
/// key in the shared core, so the Rust/Windows ports keep one key shape. The
/// combiner only has to be stable for the life of the process: the cache is
/// in-memory and does not survive a launch.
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

    private let core = MeetingFlowCore.SystemPromptCache()

    private init() {}

    // MARK: - Public API

    /// Returns the cached content name if the system prompt hasn't changed,
    /// or nil if the cache is stale / not yet created.
    ///
    /// Callers should still send the full `system_instruction` on the first
    /// request (or after invalidation) and store the resulting cached-content
    /// name via `store(name:for:profileHash:)`.
    public func getIfValid(for systemPrompt: String, profileHash: Int, model: GeminiModel) -> String? {
        core.getIfValid(
            systemPrompt: systemPrompt,
            profileHash: Int64(systemPromptCacheKeyHash(profileHash: profileHash, model: model))
        )
    }

    /// Store a cached content name returned by the Gemini caching API.
    /// Blank names are ignored (core-side guard).
    public func store(name: String, for systemPrompt: String, profileHash: Int, model: GeminiModel) {
        if core.store(
            name: name,
            systemPrompt: systemPrompt,
            profileHash: Int64(systemPromptCacheKeyHash(profileHash: profileHash, model: model))
        ) {
            AppLogger.ai.info("SystemPromptCache: stored \(name, privacy: .public)")
        }
    }

    /// Invalidate the cache (profile changed, explicit clear, etc.)
    public func invalidate() {
        core.invalidate()
        AppLogger.ai.info("SystemPromptCache: invalidated")
    }

    /// True when a valid cached content name exists.
    public var isCached: Bool { core.isCached() }
}

#else

public actor SystemPromptCache {

    // MARK: - Singleton

    public static let shared = SystemPromptCache()
    private init() {}

    // MARK: - State

    /// The server-side "cached content" resource name returned by Gemini's caching API.
    /// nil means no cache exists yet — caller must send the full system instruction.
    private var cachedContentName: String?

    /// SHA-256 hash of the last system prompt that was cached.
    private var contentHash: String?

    /// Profile hash when the cache was last valid.
    private var profileHash: Int?

    // MARK: - Public API

    /// Returns the cached content name if the system prompt hasn't changed,
    /// or nil if the cache is stale / not yet created.
    public func getIfValid(for systemPrompt: String, profileHash: Int, model: GeminiModel) -> String? {
        let hash = Self.sha256(systemPrompt)
        let key = systemPromptCacheKeyHash(profileHash: profileHash, model: model)
        guard hash == contentHash, key == self.profileHash else {
            return nil // stale, a different model, or not yet cached
        }
        return cachedContentName
    }

    /// Store a cached content name returned by the Gemini caching API.
    public func store(name: String, for systemPrompt: String, profileHash: Int, model: GeminiModel) {
        self.cachedContentName = name
        self.contentHash = Self.sha256(systemPrompt)
        self.profileHash = systemPromptCacheKeyHash(profileHash: profileHash, model: model)
        AppLogger.ai.info("SystemPromptCache: stored \(name, privacy: .public)")
    }

    /// Invalidate the cache (profile changed, explicit clear, etc.)
    public func invalidate() {
        cachedContentName = nil
        contentHash = nil
        profileHash = nil
        AppLogger.ai.info("SystemPromptCache: invalidated")
    }

    /// True when a valid cached content name exists.
    public var isCached: Bool { cachedContentName != nil }

    // MARK: - Helpers

    private static func sha256(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

#endif
