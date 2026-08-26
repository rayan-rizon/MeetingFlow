import CryptoKit
import Foundation
import SQLite
import NaturalLanguage
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — pure cache key/eviction logic
#endif

// MARK: - ResponseCache

/// A two-tier LRU response cache:
/// - **L1** in-memory `OrderedDictionary` for instant access
/// - **L2** SQLite-backed persistence for cross-session recall
///
/// Thread-safe via Swift `actor` isolation.
public actor ResponseCache {
    private static let scopeSeparator = "_mf_scope_"

    // MARK: - Singleton

    public static let shared = ResponseCache()

    // MARK: - Properties

    private var memoryCache: [String: CacheEntry] = [:]
    private var accessTimestamps: [String: Date] = [:]  // O(1) LRU tracking
    private var database: Connection?
    private var currentScopeID = LocalDataScope.signedOutScope
    private var isReady = false
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []

    // SQLite table/columns
    private let table        = Table("responses")
    private let colKey       = Expression<String>("key")
    private let colAnswer    = Expression<String>("answer")
    private let colModel     = Expression<String>("model")
    private let colConfidence = Expression<Double>("confidence")
    private let colCategory  = Expression<String>("category")
    private let colHitCount  = Expression<Int>("hit_count")
    private let colCreatedAt = Expression<Date>("created_at")
    private let colAccessedAt = Expression<Date>("last_accessed_at")

    // MARK: - Init

    private init() {
        // Kick off async database setup detached from the actor
        // (actor init cannot directly call async methods)
        Task.detached(priority: .utility) { [weak self] in
            await self?.setupDatabase()
        }
    }

    // MARK: - Setup

    private func setupDatabase() {
        do {
            let dir = LocalDataScope.scopedDirectory(scopeID: currentScopeID)
                .appendingPathComponent("cache", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            // Mark directory as excluded from backups (per security spec)
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            var dirURL = dir
            _ = try? dirURL.setResourceValues(resourceValues)

            migrateLegacyDatabaseIfNeeded(to: dir)

            let dbPath = dir.appendingPathComponent("responses.db").path
            let db = try Connection(dbPath)

            // Create table if needed
            try db.run(table.create(ifNotExists: true) { t in
                t.column(colKey, primaryKey: true)
                t.column(colAnswer)
                t.column(colModel)
                t.column(colConfidence)
                t.column(colCategory)
                t.column(colHitCount, defaultValue: 0)
                t.column(colCreatedAt)
                t.column(colAccessedAt)
            })

            // Create index for fast lookups
            try db.run(table.createIndex(colKey, ifNotExists: true))

            database = db
            warmMemoryCache()
            isReady = true
            for waiter in readyWaiters { waiter.resume() }
            readyWaiters.removeAll()
            AppLogger.cache.info("ResponseCache: database ready")
        } catch {
            AppLogger.logError(error, context: "ResponseCache.setupDatabase", logger: AppLogger.cache)
            isReady = true
            for waiter in readyWaiters { waiter.resume() }
            readyWaiters.removeAll()
        }
    }

    /// Wait until the database is initialized before performing operations.
    private func ensureReady() async {
        guard !isReady else { return }
        await withCheckedContinuation { continuation in
            if isReady {
                continuation.resume()
            } else {
                readyWaiters.append(continuation)
            }
        }
    }

    public func switchScope(userID: String?) {
        let scopeID = LocalDataScope.scopeID(for: userID)
        guard scopeID != currentScopeID else { return }

        currentScopeID = scopeID
        memoryCache.removeAll()
        accessTimestamps.removeAll()
        database = nil
        setupDatabase()
    }

    /// Evict memory cache entries whose keys don't match the current profile hash.
    /// Called when the user edits their profile (name, resume, job description, etc.).
    /// Drop cached answers that were generated against a previous profile.
    ///
    /// Evicts from **both** tiers. Clearing only L1 left the stale rows in
    /// SQLite, where two paths served them straight back:
    ///
    /// - `fetchFromDatabase` is consulted on an L1 miss, so a stale answer could
    ///   be returned in the same session, moments after the profile changed —
    ///   this was never only a relaunch problem.
    /// - `warmMemoryCache` reloads the most recent 100 rows at launch, lifting
    ///   the stale entries back into L1.
    ///
    /// The candidate set is the union of both tiers for the same reason: keys
    /// that were persisted but never warmed into memory do not appear in
    /// `memoryCache`, so scanning L1 alone could not see them at all.
    public func invalidateStaleProfileEntries(currentProfile: UserProfile) {
        let currentHash = Self.sha256(currentProfile.cacheFingerprintSource)

        var candidates = Set(memoryCache.keys)
        candidates.formUnion(allDatabaseKeys())

        // Cache keys are: normalizedQ_category_policy_profileHash. The stale-key
        // predicate (4-component shape + final-component mismatch) is delegated to
        // the Rust core; native fallback kept under #else.
        let staleKeys = candidates.filter { key in
            #if canImport(MeetingFlowCore)
            return MeetingFlowCore.isStaleProfileKey(key: key, currentHash: currentHash)
            #else
            let components = key.components(separatedBy: Self.scopeSeparator)
            guard components.count >= 4 else { return false }
            return components.last != currentHash
            #endif
        }
        for key in staleKeys {
            memoryCache.removeValue(forKey: key)
            accessTimestamps.removeValue(forKey: key)
            deleteFromDatabase(key)
        }
        if !staleKeys.isEmpty {
            AppLogger.cache.debug("Evicted \(staleKeys.count) stale cache entries (memory + disk) after profile change")
        }
    }

    public func wipeAllData() {
        memoryCache.removeAll()
        accessTimestamps.removeAll()
        database = nil

        let fileManager = FileManager.default
        try? fileManager.removeItem(at: LocalDataScope.accountsDirectory())
        let legacyDBURL = LocalDataScope.legacyCacheDirectory().appendingPathComponent("responses.db")
        try? fileManager.removeItem(at: legacyDBURL)

        currentScopeID = LocalDataScope.signedOutScope
        setupDatabase()
    }

    // MARK: - Read

    public nonisolated static func scopedKey(
        for question: String,
        profile: UserProfile,
        category: QuestionCategory,
        policy: AdaptiveResponsePolicy? = nil
    ) -> String {
        // normalizeKeyText (Foundation `.folding` ICU) + SHA-256 stay native;
        // the deterministic `_mf_scope_` composition is delegated to the Rust core.
        let normalizedQuestion = normalizeKeyText(question)
        let scopeHash = sha256(profile.cacheFingerprintSource)
        let policyKey = policy?.cacheVariantKey ?? "default"
        #if canImport(MeetingFlowCore)
        return MeetingFlowCore.scopedKey(
            normalizedQuestion: normalizedQuestion,
            categoryRaw: category.rawValue,
            policyKey: policyKey,
            scopeHash: scopeHash
        )
        #else
        return [normalizedQuestion, category.rawValue, policyKey, scopeHash].joined(separator: scopeSeparator)
        #endif
    }

    public func get(
        question: String,
        profile: UserProfile,
        category: QuestionCategory,
        policy: AdaptiveResponsePolicy? = nil
    ) -> CacheEntry? {
        exactLookup(scopedKey: normalize(Self.scopedKey(for: question, profile: profile, category: category, policy: policy)))
    }

    /// Look up a cached response for the given (normalized) question key.
    /// P2: Falls back to NLEmbedding semantic similarity if exact key match fails.
    public func get(key: String) -> CacheEntry? {
        let start = Date()
        let normalizedKey = normalize(key)

        // L1: memory cache (exact match)
        if let entry = memoryCache[normalizedKey] {
            guard !entry.isExpired else {
                evictFromMemory(normalizedKey)
                return nil
            }
            touchLRU(normalizedKey)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            AppLogger.logCache(hit: true, keyHash: normalizedKey.hashValue, latencyMs: ms)
            return entry
        }

        // L2: SQLite (exact match)
        if let entry = fetchFromDatabase(normalizedKey) {
            guard !entry.isExpired else {
                deleteFromDatabase(normalizedKey)
                return nil
            }
            insertToMemory(entry)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            AppLogger.logCache(hit: true, keyHash: normalizedKey.hashValue, latencyMs: ms)
            return entry
        }

        // P2: Semantic similarity lookup (NLEmbedding)
        if let entry = semanticLookup(key: key) {
            guard !entry.isExpired else { return nil }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            AppLogger.cache.debug("ResponseCache: semantic HIT for '\(normalizedKey.prefix(30), privacy: .public)' in \(ms, privacy: .public)ms")
            return entry
        }

        let ms = Int(Date().timeIntervalSince(start) * 1000)
        AppLogger.logCache(hit: false, keyHash: normalizedKey.hashValue, latencyMs: ms)
        return nil
    }

    // MARK: - Write

    public func set(
        question: String,
        profile: UserProfile,
        category: QuestionCategory,
        policy: AdaptiveResponsePolicy? = nil,
        answer: String,
        model: GeminiModel,
        confidence: Float,
        storedCategory: QuestionCategory
    ) {
        let scopedKey = Self.scopedKey(for: question, profile: profile, category: category, policy: policy)
        set(key: scopedKey, answer: answer, model: model, confidence: confidence, category: storedCategory)
    }

    /// Store an AI response in the cache.
    public func set(
        key: String,
        answer: String,
        model: GeminiModel,
        confidence: Float,
        category: QuestionCategory
    ) {
        let normalizedKey = normalize(key)
        let entry = CacheEntry(
            key: normalizedKey,
            answer: answer,
            model: model.rawValue,
            confidence: confidence,
            questionCategory: category.rawValue,
            hitCount: 0,
            createdAt: Date(),
            lastAccessedAt: Date(),
            tokenCount: answer.count / 4
        )
        insertToMemory(entry)
        // Keep L1 and SQLite mutations ordered inside the actor. Detached writes
        // could complete after remove/clear and resurrect a deleted response.
        persistToDatabase(entry)
        evictIfOverCapacity()
    }

    // MARK: - Delete / Clear

    public func remove(
        question: String,
        profile: UserProfile,
        category: QuestionCategory,
        policy: AdaptiveResponsePolicy? = nil
    ) {
        remove(key: Self.scopedKey(for: question, profile: profile, category: category, policy: policy))
    }

    /// Remove a single entry from both caches.
    public func remove(key: String) {
        let normalizedKey = normalize(key)
        evictFromMemory(normalizedKey)
        deleteFromDatabase(normalizedKey)
    }

    /// Wipe all cached responses (called on "Clear Data").
    public func clearAll() {
        memoryCache.removeAll()
        accessTimestamps.removeAll()
        _ = try? database?.run(table.delete())
        AppLogger.cache.info("ResponseCache: all entries cleared")
    }

    // MARK: - Stats

    public var memoryCount: Int { memoryCache.count }

    /// Estimated memory used by in-memory cache entries (bytes).
    public var estimatedMemoryBytes: Int {
        memoryCache.values.reduce(0) { $0 + $1.answer.utf8.count + $1.key.utf8.count + 64 }
    }

    // MARK: - Memory Pressure

    /// Evict LRU entries until estimated memory usage is below `targetBytes`.
    /// Called by `MemoryPressureHandler` when the system reports memory pressure.
    public func trimToSize(_ targetBytes: Int) {
        while estimatedMemoryBytes > targetBytes {
            guard let lruKey = accessTimestamps.min(by: { $0.value < $1.value })?.key else { break }
            evictFromMemory(lruKey)
        }
        AppLogger.cache.info("ResponseCache: trimmed to \(self.memoryCache.count, privacy: .public) entries (\(self.estimatedMemoryBytes, privacy: .public) bytes)")
    }

    // MARK: - Key Normalization

    /// Normalize a question into a stable cache key.
    /// Lowercased, Unicode-preserving, and whitespace-normalized.
    /// Order is preserved to avoid collisions between semantically different prompts.
    public func normalize(_ text: String) -> String {
        Self.normalizeKeyText(text)
    }

    private func exactLookup(scopedKey: String) -> CacheEntry? {
        let start = Date()

        if let entry = memoryCache[scopedKey] {
            guard !entry.isExpired else {
                evictFromMemory(scopedKey)
                return nil
            }
            touchLRU(scopedKey)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            AppLogger.logCache(hit: true, keyHash: scopedKey.hashValue, latencyMs: ms)
            return entry
        }

        if let entry = fetchFromDatabase(scopedKey) {
            guard !entry.isExpired else {
                deleteFromDatabase(scopedKey)
                return nil
            }
            insertToMemory(entry)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            AppLogger.logCache(hit: true, keyHash: scopedKey.hashValue, latencyMs: ms)
            return entry
        }

        let ms = Int(Date().timeIntervalSince(start) * 1000)
        AppLogger.logCache(hit: false, keyHash: scopedKey.hashValue, latencyMs: ms)
        return nil
    }

    private nonisolated static func normalizeKeyText(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
        let sanitized = String(
            folded.unicodeScalars.map { scalar in
                CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
            }
        )

        return sanitized
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private nonisolated static func sha256(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - P2: Semantic Similarity Lookup

    /// Minimum cosine distance for semantic match (0 = identical, 2 = opposite).
    /// Lower threshold = more strict matching. 1.15 ≈ ~0.85 cosine similarity.
    private static let semanticDistanceThreshold: Double = 1.15

    /// Find a semantic match in the memory cache using NLEmbedding.
    /// Only checks in-memory entries to keep lookup fast.
    /// Detects language from the query text and uses the appropriate embedding.
    private func semanticLookup(key: String) -> CacheEntry? {
        // Extract question text and scope hash from the composite key
        let keyParts = key.components(separatedBy: Self.scopeSeparator)
        let queryQuestion = keyParts.first ?? key
        let queryScopeHash = keyParts.count >= 4 ? keyParts[3] : ""

        // Detect language from question text, fall back to English
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(queryQuestion)
        let detectedLang = recognizer.dominantLanguage ?? .english

        guard let embedding = NLEmbedding.sentenceEmbedding(for: detectedLang)
                ?? NLEmbedding.sentenceEmbedding(for: .english) else {
            return nil
        }

        let queryText = queryQuestion.lowercased()
        var bestMatch: (key: String, distance: Double)?

        for cachedKey in memoryCache.keys {
            // Only consider entries with matching profile scope hash
            let cachedParts = cachedKey.components(separatedBy: Self.scopeSeparator)
            let cachedScopeHash = cachedParts.count >= 4 ? cachedParts[3] : ""
            guard cachedScopeHash == queryScopeHash else { continue }

            let cachedQuestion = (cachedParts.first ?? cachedKey).lowercased()
            let distance = embedding.distance(between: queryText, and: cachedQuestion)
            if distance < Self.semanticDistanceThreshold {
                if bestMatch == nil || distance < bestMatch!.distance {
                    bestMatch = (key: cachedKey, distance: distance)
                }
            }
        }

        guard let match = bestMatch, let entry = memoryCache[match.key] else {
            return nil
        }

        touchLRU(match.key)
        return entry
    }

    // MARK: - LRU Helpers

    private func touchLRU(_ key: String) {
        accessTimestamps[key] = Date()
    }

    private func insertToMemory(_ entry: CacheEntry) {
        memoryCache[entry.key] = entry
        touchLRU(entry.key)
    }

    private func evictFromMemory(_ key: String) {
        memoryCache.removeValue(forKey: key)
        accessTimestamps.removeValue(forKey: key)
    }

    private func evictIfOverCapacity() {
        while memoryCache.count > AppConfig.cacheMaxItems {
            // Quality-aware eviction: score each entry and evict the worst candidate.
            // Higher score = more evictable (older, lower quality, fewer hits).
            guard let evictKey = memoryCache.keys.max(by: { a, b in
                evictionScore(for: a) < evictionScore(for: b)
            }) else { break }
            evictFromMemory(evictKey)
        }
    }

    /// Compute an eviction score for a cache entry. Higher = more evictable.
    private func evictionScore(for key: String) -> Double {
        let now = Date()
        let lastAccess = accessTimestamps[key] ?? now
        let daysSinceAccess = now.timeIntervalSince(lastAccess) / 86400.0

        guard let entry = memoryCache[key] else {
            return Double.greatestFiniteMagnitude // evict orphaned keys first
        }

        let confidence = Double(entry.confidence)
        let hitCount = Double(entry.hitCount)

        // Score: older + lower quality + fewer hits → higher score → evict first
        return daysSinceAccess - (2.0 * confidence) - (0.5 * hitCount)
    }

    // MARK: - Database Operations

    private func fetchFromDatabase(_ key: String) -> CacheEntry? {
        guard let db = database else { return nil }
        let query = table.filter(colKey == key).limit(1)
        guard let row = try? db.pluck(query) else { return nil }

        let decryptedAnswer = decryptIfNeeded(row[colAnswer])
        return CacheEntry(
            key: row[colKey],
            answer: decryptedAnswer,
            model: row[colModel],
            confidence: Float(row[colConfidence]),
            questionCategory: row[colCategory],
            hitCount: row[colHitCount],
            createdAt: row[colCreatedAt],
            lastAccessedAt: row[colAccessedAt],
            tokenCount: decryptedAnswer.count / 4
        )
    }

    private func persistToDatabase(_ entry: CacheEntry) {
        guard let db = database else { return }
        do {
            let encryptedAnswer = encryptIfPossible(entry.answer)
            try db.run(table.insert(or: .replace,
                colKey       <- entry.key,
                colAnswer    <- encryptedAnswer,
                colModel     <- entry.model,
                colConfidence <- Double(entry.confidence),
                colCategory  <- entry.questionCategory,
                colHitCount  <- entry.hitCount,
                colCreatedAt <- entry.createdAt,
                colAccessedAt <- entry.lastAccessedAt
            ))
        } catch {
            AppLogger.logError(error, context: "ResponseCache.persist", logger: AppLogger.cache)
        }
    }

    // MARK: - Field-Level Encryption

    private lazy var encryptionKey: SymmetricKey? = {
        if let existing = try? KeychainService.retrieve(key: KeychainService.Keys.dbEncryptionKey),
           let keyData = Data(base64Encoded: existing) {
            return SymmetricKey(data: keyData)
        }
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        try? KeychainService.store(key: KeychainService.Keys.dbEncryptionKey, value: keyData.base64EncodedString())
        return key
    }()

    private func encryptIfPossible(_ plaintext: String) -> String {
        guard let key = encryptionKey,
              let data = plaintext.data(using: .utf8) else { return plaintext }
        do {
            let sealed = try AES.GCM.seal(data, using: key)
            return sealed.combined?.base64EncodedString() ?? plaintext
        } catch {
            return plaintext
        }
    }

    private func decryptIfNeeded(_ stored: String) -> String {
        guard let key = encryptionKey,
              let combined = Data(base64Encoded: stored) else { return stored }
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            let decrypted = try AES.GCM.open(box, using: key)
            return String(data: decrypted, encoding: .utf8) ?? stored
        } catch {
            // Not encrypted (legacy data) or decryption failed — return as-is
            return stored
        }
    }

    /// Every key currently persisted in L2.
    ///
    /// Only the key column is read: the staleness test is a pure function of the
    /// key, so there is no reason to decrypt answers to decide what to drop.
    private func allDatabaseKeys() -> [String] {
        guard let db = database else { return [] }
        guard let rows = try? db.prepare(table.select(colKey)) else { return [] }
        return rows.map { $0[colKey] }
    }

    private func deleteFromDatabase(_ key: String) {
        guard let db = database else { return }
        _ = try? db.run(table.filter(colKey == key).delete())
    }

    private func warmMemoryCache() {
        guard let db = database else { return }
        let recent = table
            .filter(colAccessedAt > Date().addingTimeInterval(-AppConfig.cacheExpirySeconds))
            .order(colAccessedAt.desc)
            .limit(100)

        let rows = (try? db.prepare(recent)) ?? AnySequence([])
        for row in rows {
            let decryptedAnswer = decryptIfNeeded(row[colAnswer])
            let entry = CacheEntry(
                key: row[colKey],
                answer: decryptedAnswer,
                model: row[colModel],
                confidence: Float(row[colConfidence]),
                questionCategory: row[colCategory],
                hitCount: row[colHitCount],
                createdAt: row[colCreatedAt],
                lastAccessedAt: row[colAccessedAt],
                tokenCount: decryptedAnswer.count / 4
            )
            if !entry.isExpired { insertToMemory(entry) }
        }
        AppLogger.cache.info("ResponseCache: warmed \(self.memoryCache.count, privacy: .public) entries from disk")
    }

    private func migrateLegacyDatabaseIfNeeded(to scopedDirectory: URL) {
        guard currentScopeID != LocalDataScope.signedOutScope else { return }

        let fileManager = FileManager.default
        let legacyDBURL = LocalDataScope.legacyCacheDirectory().appendingPathComponent("responses.db")
        let scopedDBURL = scopedDirectory.appendingPathComponent("responses.db")

        guard fileManager.fileExists(atPath: legacyDBURL.path),
              !fileManager.fileExists(atPath: scopedDBURL.path) else {
            return
        }

        do {
            try fileManager.copyItem(at: legacyDBURL, to: scopedDBURL)
            try? fileManager.removeItem(at: legacyDBURL)
        } catch {
            AppLogger.cache.error("ResponseCache migration failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
