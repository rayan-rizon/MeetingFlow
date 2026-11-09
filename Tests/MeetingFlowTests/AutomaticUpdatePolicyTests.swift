import XCTest
@testable import MeetingFlow

/// Updates are never optional: a user who turned automatic updates off in an
/// earlier build (Sparkle remembers the choice) must be switched back on.
@MainActor
final class AutomaticUpdatePolicyTests: XCTestCase {

    private struct FakeUpdater: AutomaticUpdateSettings {
        var automaticallyChecksForUpdates: Bool
        var automaticallyDownloadsUpdates: Bool
    }

    func testAnUpdaterTheUserTurnedOffIsTurnedBackOn() {
        var updater = FakeUpdater(automaticallyChecksForUpdates: false, automaticallyDownloadsUpdates: false)
        UpdateService.enforceAutomaticUpdates(on: &updater)
        XCTAssertTrue(updater.automaticallyChecksForUpdates)
        XCTAssertTrue(updater.automaticallyDownloadsUpdates)
    }

    func testAnAlreadyAutomaticUpdaterStaysAutomatic() {
        var updater = FakeUpdater(automaticallyChecksForUpdates: true, automaticallyDownloadsUpdates: true)
        UpdateService.enforceAutomaticUpdates(on: &updater)
        XCTAssertTrue(updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates)
    }
}
