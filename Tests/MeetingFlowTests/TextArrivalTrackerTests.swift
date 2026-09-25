import XCTest
@testable import MeetingFlow

@MainActor
final class TextArrivalTrackerTests: XCTestCase {
    func testFirstTextSettlesAndAppendedChunkIsFresh() {
        let tracker = TextArrivalTracker()
        let start = Date()
        XCTAssertTrue(tracker.update("Tell me about", now: start).isEmpty)

        let segments = tracker.update("Tell me about yourself", now: start.addingTimeInterval(0.1))
        XCTAssertEqual(segments.map(\.start), [13])
    }

    func testRevisedTailReResolvesFromFirstChangedCharacter() {
        let tracker = TextArrivalTracker()
        let start = Date()
        _ = tracker.update("I want to", now: start)
        _ = tracker.update("I want to talk", now: start.addingTimeInterval(0.05))

        let segments = tracker.update("I want two", now: start.addingTimeInterval(0.1))
        XCTAssertEqual(segments.map(\.start), [8]) // "I want t" is shared
    }

    func testResolvedArrivalsAreDropped() {
        let tracker = TextArrivalTracker()
        let start = Date()
        _ = tracker.update("One", now: start)
        _ = tracker.update("One two", now: start.addingTimeInterval(0.05))

        let later = start.addingTimeInterval(OverlayMotion.wordReveal + 1)
        let segments = tracker.update("One two three", now: later)
        XCTAssertEqual(segments.map(\.start), [7])
        XCTAssertEqual(tracker.revealingUntil, later.addingTimeInterval(OverlayMotion.wordReveal))
    }
}
