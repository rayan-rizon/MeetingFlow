import XCTest
@testable import MeetingFlow

/// Lane-state transitions, driven with explicit times and no sockets.
final class StreamingLaneSetTests: XCTestCase {

    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
    private let both: Set<AudioSource> = [.microphone, .systemAudio]

    func testNewSpeakerOnlySessionDoesNotInheritThePreviousLocalMicActivity() {
        var lanes = StreamingLaneSet()
        lanes.begin([.systemAudio], at: t0)
        _ = lanes.hearSpeech(on: .microphone, at: t0.addingTimeInterval(100))
        lanes.begin([.systemAudio], at: t0.addingTimeInterval(10))
        XCTAssertTrue(lanes.isIdle(.systemAudio, at: t0.addingTimeInterval(30), preservingConversationContext: true))
    }

    private func liveSet() -> StreamingLaneSet {
        var lanes = StreamingLaneSet()
        lanes.begin(both, at: t0)
        _ = lanes.confirm(.microphone)
        _ = lanes.confirm(.systemAudio)
        return lanes
    }

    func testOpeningLanesRouteToTheirSocketBeforeTheyConfirm() {
        var lanes = StreamingLaneSet()
        lanes.begin(both, at: t0)
        XCTAssertFalse(lanes.isLive)
        XCTAssertTrue(lanes.routesToSocket(.microphone))
        XCTAssertTrue(lanes.routesToSocket(.systemAudio))
        XCTAssertFalse(lanes.isEmpty)
    }

    func testSetGoesLiveOnlyWhenEveryLaneConfirms() {
        var lanes = StreamingLaneSet()
        lanes.begin(both, at: t0)
        XCTAssertFalse(lanes.confirm(.microphone))
        XCTAssertFalse(lanes.isLive)
        XCTAssertTrue(lanes.confirm(.systemAudio))
        XCTAssertTrue(lanes.isLive)
        // A repeated confirmation does not announce the set live again.
        XCTAssertFalse(lanes.confirm(.systemAudio))
        XCTAssertEqual(lanes.starting, [])
    }

    func testConfirmationFromALaneNotInTheSetIsIgnored() {
        var lanes = StreamingLaneSet()
        lanes.begin([.systemAudio], at: t0)
        XCTAssertFalse(lanes.confirm(.microphone))
        XCTAssertEqual(lanes.connected, [])
    }

    func testLosingOneLaneTakesTheSetOffLive() {
        var lanes = liveSet()
        lanes.lose(.systemAudio)
        XCTAssertFalse(lanes.isLive)
        XCTAssertTrue(lanes.routesToSocket(.microphone))
        XCTAssertFalse(lanes.routesToSocket(.systemAudio))
    }

    func testFailedOpenLeavesNothingConfirmed() {
        var lanes = liveSet()
        lanes.failToOpen()
        XCTAssertFalse(lanes.isLive)
        XCTAssertEqual(lanes.connected, [])
    }

    func testQuietLaneSuspendsAndSpeechReopensIt() {
        var lanes = liveSet()
        let quiet = t0.addingTimeInterval(AppConfig.fluxIdleSuspendSeconds + 1)
        XCTAssertTrue(lanes.isIdle(.systemAudio, at: quiet))
        lanes.suspendToSave(.systemAudio, at: quiet)
        XCTAssertEqual(lanes.openLanes, [.microphone])
        XCTAssertTrue(lanes.hearSpeech(on: .systemAudio, at: quiet.addingTimeInterval(10)))
        XCTAssertFalse(lanes.hearSpeech(on: .microphone, at: quiet.addingTimeInterval(10)))
    }

    func testResumeCountsTheSavedTimeOnceAndBlocksASecondResume() {
        var lanes = liveSet()
        let closedAt = t0.addingTimeInterval(20)
        lanes.suspendToSave(.systemAudio, at: closedAt)
        XCTAssertTrue(lanes.beginResume(.systemAudio, at: closedAt.addingTimeInterval(30)))
        XCTAssertFalse(lanes.beginResume(.systemAudio, at: closedAt.addingTimeInterval(31)))
        XCTAssertEqual(lanes.suspendedSeconds, 30, accuracy: 0.001)
        XCTAssertFalse(lanes.openLanes.contains(.systemAudio))
        lanes.finishResume(.systemAudio, at: closedAt.addingTimeInterval(32))
        XCTAssertEqual(Set(lanes.openLanes), both)
        // Just reopened: not idle, even though the last speech was long ago.
        XCTAssertFalse(lanes.isIdle(.systemAudio, at: closedAt.addingTimeInterval(34)))
    }

    func testAnOpenLaneCannotBeResumed() {
        var lanes = liveSet()
        XCTAssertFalse(lanes.beginResume(.microphone, at: t0))
    }

    func testCancelledResumeStaysClosedAndFailedResumeReleasesTheLane() {
        var lanes = liveSet()
        lanes.suspendToSave(.microphone, at: t0)
        _ = lanes.beginResume(.microphone, at: t0.addingTimeInterval(1))
        lanes.cancelResume(.microphone)
        XCTAssertTrue(lanes.suspended.contains(.microphone))
        XCTAssertTrue(lanes.beginResume(.microphone, at: t0.addingTimeInterval(2)))
        lanes.failResume(.microphone)
        XCTAssertFalse(lanes.suspended.contains(.microphone))
        XCTAssertFalse(lanes.resuming.contains(.microphone))
    }

    func testRecycleWaitsForAGapInSpeechUntilTheDeadline() {
        var lanes = liveSet()
        let due = t0.addingTimeInterval(AppConfig.fluxLaneRecycleSeconds)
        XCTAssertNil(lanes.recycleAge(of: .microphone, at: due.addingTimeInterval(-1), turnOpen: false))
        XCTAssertEqual(lanes.recycleAge(of: .microphone, at: due, turnOpen: false)?.midSpeech, false)
        XCTAssertNil(lanes.recycleAge(of: .microphone, at: due, turnOpen: true))
        _ = lanes.hearSpeech(on: .microphone, at: due.addingTimeInterval(-0.5))
        XCTAssertNil(lanes.recycleAge(of: .microphone, at: due, turnOpen: false))
        let deadline = t0.addingTimeInterval(AppConfig.fluxLaneRecycleDeadlineSeconds)
        XCTAssertEqual(lanes.recycleAge(of: .microphone, at: deadline, turnOpen: true)?.midSpeech, true)
    }

    func testRecyclingIsNotCountedAsSaving() {
        var lanes = liveSet()
        lanes.suspendToRecycle(.microphone)
        XCTAssertNil(lanes.recycleAge(of: .microphone, at: t0.addingTimeInterval(500), turnOpen: false))
        XCTAssertTrue(lanes.beginResume(.microphone, at: t0.addingTimeInterval(1)))
        XCTAssertEqual(lanes.suspendedSeconds, 0)
    }

    func testClosingEverythingSettlesOpenSuspensions() {
        var lanes = liveSet()
        lanes.suspendToSave(.systemAudio, at: t0)
        let sources = lanes.closeAll(at: t0.addingTimeInterval(12))
        XCTAssertEqual(sources, both)
        XCTAssertEqual(lanes.suspendedSeconds, 12, accuracy: 0.001)
        XCTAssertTrue(lanes.isEmpty)
        XCTAssertEqual(lanes.openLanes, [])
        XCTAssertFalse(lanes.routesToSocket(.microphone))
    }
}
