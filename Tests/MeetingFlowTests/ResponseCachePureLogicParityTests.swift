import XCTest
@testable import MeetingFlow
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

/// Parity gate for the pure ResponseCache logic delegated to the shared Rust core.
///
/// Covers the deterministic pieces the Rust port reproduces:
/// - `_mf_scope_` scoped-key composition (delegated in `ResponseCache.scopedKey`)
/// - stale-profile-key predicate (delegated in `invalidateStaleProfileEntries`)
/// - eviction-score formula (`daysSinceAccess - 2*confidence - 0.5*hitCount`)
///
/// SQLite, CryptoKit, Keychain, NLEmbedding semantic lookup and `normalizeKeyText`
/// stay native by design and are NOT exercised here (the live SQLite/crypto state
/// makes the in-memory eviction/trim loops too coupled to delegate safely — they
/// remain native, and this test instead proves the Rust formula matches the native
/// one numerically).
final class ResponseCachePureLogicParityTests: XCTestCase {

    private static let separator = "_mf_scope_"

    /// Native scoped-key composition (the algorithm kept under #else).
    private func scopedKeyNative(_ q: String, _ cat: String, _ pol: String, _ hash: String) -> String {
        [q, cat, pol, hash].joined(separator: Self.separator)
    }

    /// Native stale-key predicate (the algorithm kept under #else).
    private func isStaleNative(_ key: String, _ currentHash: String) -> Bool {
        let components = key.components(separatedBy: Self.separator)
        guard components.count >= 4 else { return false }
        return components.last != currentHash
    }

    /// Native eviction-score formula, mirroring `ResponseCache.evictionScore(for:)`.
    private func evictionScoreNative(daysSinceAccess: Double, confidence: Float, hitCount: Int) -> Double {
        daysSinceAccess - (2.0 * Double(confidence)) - (0.5 * Double(hitCount))
    }

    #if canImport(MeetingFlowCore)
    func testScopedKeyParityWithNative() {
        let cases: [(String, String, String, String)] = [
            ("tell me about yourself", "competency", "default", "abc123"),
            ("", "technical", "v1|standard", "deadbeef"),
            ("multi _mf_scope_ injected", "behavioral", "default", "h"),
            ("আপনি নিজের সম্পর্কে বলুন", "smallTalk", "concise|short", "ff00"),
        ]
        for (q, cat, pol, hash) in cases {
            let rust = MeetingFlowCore.scopedKey(
                normalizedQuestion: q, categoryRaw: cat, policyKey: pol, scopeHash: hash)
            let native = scopedKeyNative(q, cat, pol, hash)
            XCTAssertEqual(rust, native, "scopedKey divergence q=\(q)")
        }
    }

    func testStaleProfileKeyParityWithNative() {
        let fresh = scopedKeyNative("q1", "c", "p", "HASH")
        let stale = scopedKeyNative("q2", "c", "p", "OLD")
        let cases: [(String, String)] = [
            (fresh, "HASH"),
            (stale, "HASH"),
            (fresh, "OTHER"),
            ("plainkey", "HASH"),
            ("a_mf_scope_b_mf_scope_c", "HASH"),
        ]
        for (key, currentHash) in cases {
            let rust = MeetingFlowCore.isStaleProfileKey(key: key, currentHash: currentHash)
            let native = isStaleNative(key, currentHash)
            XCTAssertEqual(rust, native, "isStaleProfileKey divergence key=\(key) hash=\(currentHash)")
        }
    }

    /// Verify the Rust `ResponseMemoryCache.evictionScore` reproduces the native
    /// formula across a grid of (daysSinceAccess, confidence, hitCount).
    func testEvictionScoreFormulaParityWithNative() {
        let day: Int64 = 86_400
        let dayGrid: [Int64] = [0, 1, 3, 7, 30]
        let confidences: [Float] = [0.0, 0.5, 0.9, 1.0]
        let hits: [Int] = [0, 1, 4, 10]

        for days in dayGrid {
            for confidence in confidences {
                for hitCount in hits {
                    let cache = MeetingFlowCore.ResponseMemoryCache()
                    let created: Int64 = 0
                    let accessed: Int64 = 0
                    cache.insert(entry: CacheEntryRecord(
                        key: "k", answer: "answer", model: "gemini-2.5-flash",
                        confidence: confidence, questionCategory: "competency",
                        hitCount: Int32(hitCount), createdAt: created,
                        lastAccessedAt: accessed, tokenCount: 1
                    ))
                    let now = accessed + days * day
                    let rust = cache.evictionScore(key: "k", now: now)
                    let native = evictionScoreNative(
                        daysSinceAccess: Double(days), confidence: confidence, hitCount: hitCount)
                    XCTAssertEqual(rust, native, accuracy: 1e-9,
                        "evictionScore divergence days=\(days) conf=\(confidence) hits=\(hitCount)")
                }
            }
        }
    }

    func testEvictionScoreOrphanKeyIsMax() {
        let cache = MeetingFlowCore.ResponseMemoryCache()
        XCTAssertEqual(cache.evictionScore(key: "missing", now: 0), Double.greatestFiniteMagnitude)
    }
    #endif
}
