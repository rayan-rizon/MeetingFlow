import Foundation
import XCTest
@testable import MeetingFlow

final class PipelineLagMonitorTests: XCTestCase {
    /// A monitor on one continuous clock. Each `windows(_:peak:)` call closes
    /// that many 5 s windows, each with the given peak lag.
    private struct Harness {
        var monitor = PipelineLagMonitor()
        var clock = Date(timeIntervalSince1970: 1_000)

        init() { _ = monitor.record(lag: 0, at: clock) }   // opens the first window

        @discardableResult
        mutating func windows(_ count: Int, peak: TimeInterval) -> [PipelineLagMonitor.Window] {
            var verdicts: [PipelineLagMonitor.Window] = []
            for _ in 0..<count {
                clock = clock.addingTimeInterval(PipelineLagMonitor.windowSeconds)
                if let verdict = monitor.record(lag: peak, at: clock) { verdicts.append(verdict) }
            }
            return verdicts
        }
    }

    func testHealthyLagNeverShowsTheHint() {
        var h = Harness()
        let verdicts = h.windows(20, peak: 0.05)
        XCTAssertEqual(verdicts.count, 20)
        XCTAssertFalse(h.monitor.isShowingHint)
        XCTAssertTrue(verdicts.allSatisfy { !$0.isBehind && !$0.visibilityChanged })
    }

    func testOneLaggingWindowIsJitterNotAWarning() {
        var h = Harness()
        h.windows(1, peak: 2.0)
        XCTAssertFalse(h.monitor.isShowingHint)
    }

    func testAHealthyWindowResetsTheBehindStreak() {
        var h = Harness()
        h.windows(2, peak: 2.0)
        h.windows(1, peak: 0.05)
        h.windows(2, peak: 2.0)
        XCTAssertFalse(h.monitor.isShowingHint, "two + two behind windows are not three in a row")
    }

    func testHintShowsOnlyAfterThreeConsecutiveBehindWindows() {
        var h = Harness()
        let verdicts = h.windows(3, peak: 1.2)
        XCTAssertEqual(verdicts.map(\.visibilityChanged), [false, false, true])
        XCTAssertTrue(h.monitor.isShowingHint)
        XCTAssertEqual(verdicts.last?.peak ?? 0, 1.2, accuracy: 0.001)
    }

    func testThresholdIsExclusive() {
        var h = Harness()
        h.windows(6, peak: PipelineLagMonitor.behindLagSeconds)
        XCTAssertFalse(h.monitor.isShowingHint, "exactly at the threshold is still on time")
    }

    func testHintClearsOnlyAfterTwoHealthyWindows() {
        var h = Harness()
        h.windows(3, peak: 1.2)
        XCTAssertTrue(h.monitor.isShowingHint)

        let recovery = h.windows(2, peak: 0.1)
        XCTAssertEqual(recovery.map(\.visibilityChanged), [false, true])
        XCTAssertFalse(h.monitor.isShowingHint)
    }

    func testAMachineHoveringAtTheThresholdDoesNotBlink() {
        var h = Harness()
        h.windows(3, peak: 1.2)
        XCTAssertTrue(h.monitor.isShowingHint)

        var changes = 0
        // Alternating behind / healthy windows never produce two healthy in a row.
        for index in 0..<10 {
            let peak: TimeInterval = index.isMultiple(of: 2) ? 0.1 : 1.2
            changes += h.windows(1, peak: peak).filter(\.visibilityChanged).count
        }
        XCTAssertEqual(changes, 0)
        XCTAssertTrue(h.monitor.isShowingHint)
    }

    func testLongGapDiscardsTheStaleWindow() {
        var h = Harness()
        _ = h.monitor.record(lag: 5.0, at: h.clock.addingTimeInterval(1))
        // Audio resumed a minute later: the old 5 s spike must not count.
        h.clock = h.clock.addingTimeInterval(60)
        XCTAssertNil(h.monitor.record(lag: 0.05, at: h.clock))
        XCTAssertFalse(h.monitor.isShowingHint)
        h.clock = h.clock.addingTimeInterval(5)
        let verdict = h.monitor.record(lag: 0.05, at: h.clock)
        XCTAssertEqual(verdict?.isBehind, false)
        XCTAssertEqual(verdict?.peak ?? 1, 0.05, accuracy: 0.001)
    }

    func testResetForgetsEverything() {
        var h = Harness()
        h.windows(3, peak: 1.2)
        XCTAssertTrue(h.monitor.isShowingHint)
        h.monitor.reset()
        XCTAssertEqual(h.monitor, PipelineLagMonitor())
    }
}
