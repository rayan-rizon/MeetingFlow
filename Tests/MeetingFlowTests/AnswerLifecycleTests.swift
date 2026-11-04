import XCTest
@testable import MeetingFlow

@MainActor
final class AnswerLifecycleTests: XCTestCase {
    func testSupersededAnswerCannotRetryOrBorrowTheNewAnswersCacheContext() async {
        let lifecycle = AnswerLifecycle()
        let old = UUID(), current = UUID()
        lifecycle.begin(old, evidence: .init(contextKey: "old", isCurrent: { true }))
        lifecycle.begin(current, evidence: .init(contextKey: "new", isCurrent: { true }))
        let retried = await lifecycle.retry(old) { XCTFail("stale paid request"); return "stale" }
        XCTAssertNil(retried)
        XCTAssertNil(lifecycle.contextKey(for: old))
        XCTAssertEqual(lifecycle.contextKey(for: current), "new")
    }

    func testRecoveryAndRefinementShareOneRetryAndANewAnswerGetsItsOwnBudget() async {
        let lifecycle = AnswerLifecycle()
        let first = UUID(), next = UUID()
        lifecycle.begin(first)
        let recovered = await lifecycle.retry(first) { "recovered" }
        let duplicate = await lifecycle.retry(first) { XCTFail("second paid retry"); return "duplicate" }
        XCTAssertEqual(recovered, "recovered")
        XCTAssertNil(duplicate)
        lifecycle.begin(next)
        let fresh = await lifecycle.retry(next) { "fresh" }
        XCTAssertEqual(fresh, "fresh")
    }

    func testRetryFinishingAfterSupersessionIsWithheldWithoutSpendingNewBudget() async {
        let lifecycle = AnswerLifecycle()
        let old = UUID(), next = UUID()
        lifecycle.begin(old)
        let stale = await lifecycle.retry(old) {
            lifecycle.begin(next)
            return "obsolete answer"
        }
        XCTAssertNil(stale)
        let fresh = await lifecycle.retry(next) { "current answer" }
        XCTAssertEqual(fresh, "current answer")
    }

    func testChangedEvidenceRejectsDeliveryRetryCacheAndRefresh() async {
        let lifecycle = AnswerLifecycle()
        let id = UUID()
        var valid = true
        lifecycle.begin(id, evidence: .init(contextKey: "original", isCurrent: { valid }))
        valid = false
        XCTAssertFalse(lifecycle.isCurrent(id))
        XCTAssertFalse(lifecycle.refresh(id, evidence: .init(contextKey: "changed", isCurrent: { true })))
        XCTAssertNil(lifecycle.contextKey(for: id))
        let retry = await lifecycle.retry(id) { XCTFail("invalid evidence"); return "bad" }
        XCTAssertNil(retry)
    }

    func testRefreshDoesNotReplenishRetryAndInvalidationRetiresDelivery() async {
        let lifecycle = AnswerLifecycle()
        let id = UUID()
        lifecycle.begin(id)
        _ = await lifecycle.retry(id) { "first" }
        XCTAssertTrue(lifecycle.refresh(id, evidence: .init(contextKey: "refreshed", isCurrent: { true })))
        let again = await lifecycle.retry(id) { XCTFail("refresh reset budget"); return "second" }
        XCTAssertNil(again)
        lifecycle.invalidate()
        XCTAssertFalse(lifecycle.isCurrent(id))
    }
    func testOnlyCurrentCompleteConfidentReusableAnswersCanBeCached() {
        let lifecycle = AnswerLifecycle(), id = UUID()
        lifecycle.begin(id)
        XCTAssertTrue(lifecycle.canCache(id, candidate: .init(confidence: 0.85, timedOut: false, reusable: true)))
        XCTAssertFalse(lifecycle.canCache(id, candidate: .init(confidence: 0.59, timedOut: false, reusable: true)))
        XCTAssertFalse(lifecycle.canCache(id, candidate: .init(confidence: 0.85, timedOut: true, reusable: true)))
        XCTAssertFalse(lifecycle.canCache(id, candidate: .init(confidence: 0.85, timedOut: false, reusable: false)))
        lifecycle.invalidate()
        XCTAssertFalse(lifecycle.canCache(id, candidate: .init(confidence: 0.85, timedOut: false, reusable: true)))
    }

}
