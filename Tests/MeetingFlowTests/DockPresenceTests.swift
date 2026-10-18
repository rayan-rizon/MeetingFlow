import AppKit
import XCTest
@testable import MeetingFlow

final class DockPresenceTests: XCTestCase {
    func testStealthKeepsSettingsOutOfTheDock() {
        XCTAssertEqual(DockPresence.policy(stealth: true, signInOrOnboardingOpen: false, settingsOpen: true), .accessory)
        XCTAssertEqual(DockPresence.policy(stealth: false, signInOrOnboardingOpen: false, settingsOpen: true), .regular)
    }

    func testNothingOpenMeansNoDockIcon() {
        XCTAssertEqual(DockPresence.policy(stealth: false, signInOrOnboardingOpen: false, settingsOpen: false), .accessory)
        XCTAssertEqual(DockPresence.policy(stealth: true, signInOrOnboardingOpen: false, settingsOpen: false), .accessory)
    }

    func testSignInAndOnboardingKeepFullKeyboardFocus() {
        XCTAssertEqual(DockPresence.policy(stealth: true, signInOrOnboardingOpen: true, settingsOpen: false), .regular)
    }
}
