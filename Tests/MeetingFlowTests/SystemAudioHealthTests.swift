import XCTest
@testable import MeetingFlow

final class SystemAudioHealthTests: XCTestCase {
    func testStartupGraceAllowsOutputToArrive() {
        let startedAt = Date(timeIntervalSince1970: 1_000)

        XCTAssertFalse(SystemAudioOutputHealth.requiresRecovery(
            lastOutputAt: nil,
            startedAt: startedAt,
            now: startedAt.addingTimeInterval(SystemAudioOutputHealth.startupGracePeriod - 0.1)
        ))
    }

    func testStartupWithoutOutputTriggersRecoveryAfterGrace() {
        let startedAt = Date(timeIntervalSince1970: 1_000)

        XCTAssertTrue(SystemAudioOutputHealth.requiresRecovery(
            lastOutputAt: nil,
            startedAt: startedAt,
            now: startedAt.addingTimeInterval(SystemAudioOutputHealth.startupGracePeriod)
        ))
    }

    func testRecentOutputDoesNotTriggerRecoveryBeforeStallTimeout() {
        let outputAt = Date(timeIntervalSince1970: 1_010)

        XCTAssertFalse(SystemAudioOutputHealth.requiresRecovery(
            lastOutputAt: outputAt,
            startedAt: Date(timeIntervalSince1970: 1_000),
            now: outputAt.addingTimeInterval(SystemAudioOutputHealth.stallTimeout - 0.1)
        ))
    }

    func testStaleOutputTriggersRecoveryAfterStallTimeout() {
        let outputAt = Date(timeIntervalSince1970: 1_010)

        XCTAssertTrue(SystemAudioOutputHealth.requiresRecovery(
            lastOutputAt: outputAt,
            startedAt: Date(timeIntervalSince1970: 1_000),
            now: outputAt.addingTimeInterval(SystemAudioOutputHealth.stallTimeout)
        ))
    }
}
