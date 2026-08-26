import XCTest
@testable import MeetingFlow

/// `evictionScore` weights `hitCount`, but nothing ever incremented it, so the
/// term contributed zero and a question asked in every interview was evicted as
/// readily as one asked once.
final class ResponseCacheHitCountTests: XCTestCase {

    func testInsertDoesNotCountAsAHit() async {
        let cache = ResponseCache.shared
        await cache.clearAll()

        let question = "cache-hitcount-insert-\(UUID().uuidString)"
        await cache.set(key: question, answer: "an answer", model: .gemini25Flash, confidence: 0.9, category: .competency)

        // Reading it back is the first hit; storing it was not one.
        let first = await cache.get(key: question)
        XCTAssertEqual(first?.hitCount, 1, "Storing an entry must not pre-count a read.")

        await cache.clearAll()
    }

    func testRepeatedReadsIncrementHitCount() async {
        let cache = ResponseCache.shared
        await cache.clearAll()

        let question = "cache-hitcount-reads-\(UUID().uuidString)"
        await cache.set(key: question, answer: "an answer", model: .gemini25Flash, confidence: 0.9, category: .competency)

        for expected in 1...4 {
            let entry = await cache.get(key: question)
            XCTAssertEqual(entry?.hitCount, expected, "Each read must count once.")
        }

        await cache.clearAll()
    }
}
