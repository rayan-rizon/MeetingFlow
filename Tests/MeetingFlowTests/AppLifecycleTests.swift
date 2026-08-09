import XCTest
@testable import MeetingFlow

final class AppLifecycleTests: XCTestCase {
    func testInitialUnauthenticatedStateDoesNotResetUserPreferences() {
        XCTAssertFalse(AppDelegate.shouldResetSettings(
            previousAuthenticationState: nil,
            currentAuthenticationState: false
        ))
    }

    func testSessionRestoreDoesNotResetUserPreferences() {
        XCTAssertFalse(AppDelegate.shouldResetSettings(
            previousAuthenticationState: false,
            currentAuthenticationState: true
        ))
    }

    func testExplicitSignOutResetsUserPreferences() {
        XCTAssertTrue(AppDelegate.shouldResetSettings(
            previousAuthenticationState: true,
            currentAuthenticationState: false
        ))
    }
}
