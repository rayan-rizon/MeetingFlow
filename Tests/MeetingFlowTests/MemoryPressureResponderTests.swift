import XCTest
@testable import MeetingFlow

/// Covers the memory-relief policy: what the app gives back at each pressure
/// level, and that repeated events for a level already in effect are ignored.
///
/// The policy is asserted through `actions(for:)` rather than by observing the
/// singletons it drives, so these tests need no kernel pressure source, no
/// `EventBus` traffic and no network.
final class MemoryPressureResponderTests: XCTestCase {

    // MARK: - Policy

    func testWarningPausesPrefetchAndDropsScreenReadings() {
        let actions = MemoryPressureResponder.actions(for: .warning)

        XCTAssertEqual(actions, [.pausePrefetching, .dropScreenReadingCache])
    }

    func testWarningKeepsSuggestionCaches() {
        // Suggestion entries cost an API call each to rebuild. Warning-level
        // pressure is not worth paying that; critical is.
        XCTAssertFalse(
            MemoryPressureResponder.actions(for: .warning).contains(.dropSuggestionCaches),
            "warning must not drop caches that cost money to refill"
        )
    }

    func testCriticalIsASupersetOfWarning() {
        let warning = MemoryPressureResponder.actions(for: .warning)
        let critical = MemoryPressureResponder.actions(for: .critical)

        for action in warning {
            XCTAssertTrue(
                critical.contains(action),
                "critical must give up at least everything warning gives up, missing \(action)"
            )
        }
        XCTAssertTrue(critical.contains(.dropSuggestionCaches))
    }

    func testNormalOnlyLiftsRestraint() {
        // Returning to normal must not itself drop anything — the pressure has
        // passed, so dropping caches at that point is pure waste.
        let actions = MemoryPressureResponder.actions(for: .normal)

        XCTAssertEqual(actions, [.resumePrefetching])
    }

    func testEveryLevelResolvesToAtLeastOneAction() {
        for level: MemoryPressureLevel in [.normal, .warning, .critical] {
            XCTAssertFalse(
                MemoryPressureResponder.actions(for: level).isEmpty,
                "\(level.rawValue) produced no actions"
            )
        }
    }

    func testPrefetchIsNeverPausedAndResumedByTheSameLevel() {
        // A level that both pauses and resumes would leave the outcome
        // dependent on the order the actions happen to be applied in.
        for level: MemoryPressureLevel in [.normal, .warning, .critical] {
            let actions = MemoryPressureResponder.actions(for: level)
            XCTAssertFalse(
                actions.contains(.pausePrefetching) && actions.contains(.resumePrefetching),
                "\(level.rawValue) both pauses and resumes prefetching"
            )
        }
    }

    // MARK: - Transition de-duplication

    @MainActor
    func testRepeatedWarningIsAppliedOnce() {
        let responder = MemoryPressureResponder.shared
        responder.stop()   // known-good starting point: level == .normal

        XCTAssertTrue(responder.handle(level: .warning), "first warning must apply")
        XCTAssertFalse(responder.handle(level: .warning), "repeat warning must be ignored")

        responder.stop()
    }

    @MainActor
    func testEscalationAndRecoveryBothApply() {
        let responder = MemoryPressureResponder.shared
        responder.stop()

        XCTAssertTrue(responder.handle(level: .warning))
        // The kernel escalates warning → critical precisely when trimming was
        // not enough; that second event must not be swallowed as a repeat.
        XCTAssertTrue(responder.handle(level: .critical))
        XCTAssertTrue(responder.handle(level: .normal), "recovery must lift restraint")
        XCTAssertFalse(responder.handle(level: .normal), "already normal")

        responder.stop()
    }

    @MainActor
    func testStopLiftsRestraintSoPrefetchCannotStayPausedForever() {
        let responder = MemoryPressureResponder.shared
        responder.stop()

        XCTAssertTrue(responder.handle(level: .critical))
        responder.stop()

        // After stop() the responder is back at .normal, so a fresh warning is
        // a transition again rather than a no-op.
        XCTAssertTrue(responder.handle(level: .warning))

        responder.stop()
    }
}
