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

    // MARK: - Word granularity (live speech captions)

    private func fresh(_ text: String, _ segments: [TextArrivalTracker.Segment]) -> [String] {
        let characters = Array(text)
        return segments.map { String(characters[$0.start..<$0.end]).trimmingCharacters(in: .whitespaces) }
    }

    func testWordModeOnlyTheAppendedWordsAreFresh() {
        let tracker = TextArrivalTracker(granularity: .words)
        let start = Date()
        XCTAssertTrue(tracker.update("I worked on a", now: start).isEmpty)
        let text = "I worked on a payments platform"
        XCTAssertEqual(fresh(text, tracker.update(text, now: start.addingTimeInterval(0.1))), ["payments platform"])
    }

    /// Regression: the recognizer revising an early word ("Okay" → "Ok") faded
    /// the whole caption in again.
    func testWordModeRevisedWordAloneIsFresh() {
        let tracker = TextArrivalTracker(granularity: .words)
        let start = Date()
        _ = tracker.update("Okay, let's move to the next one.", now: start)
        let later = start.addingTimeInterval(OverlayMotion.wordReveal + 1)
        let text = "Ok, let's move to the next one."
        XCTAssertEqual(fresh(text, tracker.update(text, now: later)), ["Ok,"])
    }

    func testWordModeMidSentenceCorrectionKeepsTheWordsAroundIt() {
        let tracker = TextArrivalTracker(granularity: .words)
        let start = Date()
        _ = tracker.update("I help to junior engineers", now: start)
        let later = start.addingTimeInterval(OverlayMotion.wordReveal + 1)
        let text = "I help two junior engineers grow"
        XCTAssertEqual(fresh(text, tracker.update(text, now: later)), ["two", "grow"])
    }

    func testWordModeWordsStillResolvingKeepTheirArrival() {
        let tracker = TextArrivalTracker(granularity: .words)
        let start = Date()
        _ = tracker.update("One", now: start)
        _ = tracker.update("One two", now: start.addingTimeInterval(0.05))
        let segments = tracker.update("One two three", now: start.addingTimeInterval(0.1))
        XCTAssertEqual(segments.map(\.arrivedAt), [start.addingTimeInterval(0.05), start.addingTimeInterval(0.1)])
    }

    func testWordModeTrailingSpaceIsNotAChange() {
        let tracker = TextArrivalTracker(granularity: .words)
        let start = Date()
        _ = tracker.update("Tell me", now: start)
        XCTAssertTrue(tracker.update("Tell me ", now: start.addingTimeInterval(OverlayMotion.wordReveal + 1)).isEmpty)
    }
}
