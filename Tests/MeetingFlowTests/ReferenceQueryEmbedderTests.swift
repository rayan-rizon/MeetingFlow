import XCTest
@testable import MeetingFlow

@MainActor
final class ReferenceQueryEmbedderTests: XCTestCase {
    func testSlowEmbeddingDoesNotBlockDeadlineAndLateResultIsCached() async throws {
        let embedder = ReferenceQueryEmbedder(isIndexed: { true }) { _ in
            try? await Task.sleep(for: .milliseconds(450))
            return "late-vector"
        }
        let start = ContinuousClock.now
        let result = await embedder.vector(for: "Where are receipts stored?", waitingUpTo: .milliseconds(30))
        XCTAssertNil(result)
        let elapsed = ContinuousClock.now - start
        print("EMBEDDING deadline=30ms elapsed=\(elapsed)")
        XCTAssertLessThan(elapsed, .milliseconds(200))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(embedder.cachedVector(for: "Where are receipts stored?"), "late-vector")
    }

    func testResetDiscardsResultFromCancelledNetworkThatStillCompletes() async throws {
        let embedder = ReferenceQueryEmbedder(isIndexed: { true }) { _ in
            try? await Task.sleep(for: .milliseconds(100))
            return "previous-account-vector"
        }
        embedder.prefetch("Account policy")
        await Task.yield()
        embedder.reset()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(embedder.cachedVector(for: "Account policy"))
    }
    func testCachedPrefetchAndConcurrentWaitersReuseOneRequest() async throws {
        var requests = 0
        let embedder = ReferenceQueryEmbedder(isIndexed: { true }) { _ in
            requests += 1
            try? await Task.sleep(for: .milliseconds(40))
            return "shared-vector"
        }
        async let first = embedder.vector(for: "Where is data stored?")
        async let second = embedder.vector(for: "  WHERE is data stored?  ")
        let results = await [first, second]
        XCTAssertEqual(results, ["shared-vector", "shared-vector"])
        embedder.prefetch("where is data stored?")
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(requests, 1)
    }

    func testCancellingWaiterReturnsWithoutCancellingSharedEmbedding() async throws {
        let embedder = ReferenceQueryEmbedder(isIndexed: { true }) { _ in
            try? await Task.sleep(for: .milliseconds(350))
            return "retained-vector"
        }
        let waiter = Task { await embedder.vector(for: "Security policy", waitingUpTo: .seconds(2)) }
        try await Task.sleep(for: .milliseconds(20))
        let start = ContinuousClock.now
        waiter.cancel()
        let result = await waiter.value
        XCTAssertNil(result)
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(150))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(embedder.cachedVector(for: "Security policy"), "retained-vector")
    }

    func testNoIndexSkipsNetworkAndFailureCanBeRetried() async {
        var requests = 0
        var indexed = false
        let embedder = ReferenceQueryEmbedder(isIndexed: { indexed }) { _ in
            requests += 1
            return requests == 1 ? nil : "recovered-vector"
        }
        let absent = await embedder.vector(for: "Data location")
        XCTAssertNil(absent)
        XCTAssertEqual(requests, 0)
        indexed = true
        let failed = await embedder.vector(for: "Data location")
        XCTAssertNil(failed)
        let recovered = await embedder.vector(for: "Data location")
        XCTAssertEqual(recovered, "recovered-vector")
        XCTAssertEqual(requests, 2)
    }

}
