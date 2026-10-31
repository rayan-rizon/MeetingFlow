import XCTest
@testable import MeetingFlow

/// A mic turn was stamped from a voice-detector burst that room noise had held
/// open since before the meeting began: it was filed 3.5s above the speaker line
/// it answered. The provider says where its words lie on its own audio clock;
/// the clock's offset from the wall is learned from the turns that already ended.
final class StreamClockTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 90_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    /// A lane whose audio clock began at `at(0)`; each provider end of turn
    /// arrives `lag` after the last word.
    private func clockAfterTurns(lags: [TimeInterval]) -> StreamClock {
        var clock = StreamClock()
        var end = 10.0
        for lag in lags {
            clock.observe(arrivedAt: at(end + lag), streamEnd: end)
            end += 12
        }
        return clock
    }

    func testNothingIsKnownBeforeAnyTurnHasEnded() {
        XCTAssertNil(StreamClock().wallTime(ofStreamSecond: 5))
    }

    func testAFirstTurnIsOnlyKnownToWithinTheLagAllowance() throws {
        let clock = clockAfterTurns(lags: [1.5])
        let wall = try XCTUnwrap(clock.wallTime(ofStreamSecond: 20))
        // The true time is at(20); a slow provider could have delayed the end.
        XCTAssertLessThanOrEqual(wall, at(20))
        XCTAssertGreaterThanOrEqual(wall, at(20 - AttributionArbiter.streamedOnsetLagAllowance - 0.01))
    }

    func testTheClockSettlesOnTheQuickestAnswerSeen() throws {
        let clock = clockAfterTurns(lags: [3.0, 2.0, 0.6, 1.8])
        let wall = try XCTUnwrap(clock.wallTime(ofStreamSecond: 100))
        XCTAssertEqual(wall.timeIntervalSince(at(100)), 0, accuracy: 1.1, "within the best lag seen")
        XCTAssertLessThanOrEqual(wall, at(100))
    }

    func testAnOutageThatRestartsTheStreamForgetsTheOldClock() {
        var clock = clockAfterTurns(lags: [1, 1, 1])
        clock.reset()
        XCTAssertNil(clock.wallTime(ofStreamSecond: 5))
    }

    /// A start is placed at the likeliest moment, not the earliest: a turn's
    /// words are filed against the other lane's, and six seconds of caution
    /// put a reply above the question it answered.
    func testAStartIsPlacedAtTheLikeliestMomentNotTheEarliest() throws {
        let clock = clockAfterTurns(lags: [1.5])
        let guess = try XCTUnwrap(clock.bestGuess(ofStreamSecond: 20))
        XCTAssertEqual(guess.timeIntervalSince(at(20)), 0, accuracy: 0.6)
        let earliest = try XCTUnwrap(clock.wallTime(ofStreamSecond: 20))
        XCTAssertLessThan(earliest, guess)
    }

    /// Whether a mic turn was the user's is decided by what the mic heard while
    /// its words were spoken. A span that missed them dropped the user's real
    /// first word ("Okay,") as echo.
    func testTheSpanOfAWindowAlwaysContainsTheWordsWhateverTheLag() throws {
        for lags in [[0.4], [1.5], [4.0], [0.4, 3.0, 5.0, 1.0]] {
            let clock = clockAfterTurns(lags: lags)
            let ends = 10.0 + 12 * Double(lags.count - 1)
            let span = try XCTUnwrap(clock.wallSpan(of: (ends - 3)...ends))
            XCTAssertLessThanOrEqual(span.lowerBound, at(ends - 3), "lags \(lags)")
            XCTAssertGreaterThanOrEqual(span.upperBound, at(ends), "lags \(lags)")
        }
    }
}
