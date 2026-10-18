import XCTest
import AppKit
@testable import MeetingFlow

/// Settings is a window of its own, so the overlay's screen-share protection
/// never covered it: with Stealth Mode on, a shared screen still showed the whole
/// Settings window.
@MainActor
final class SettingsWindowStealthTests: XCTestCase {
    private let key = "isStealthMode"
    private var original: Any?

    override func setUp() {
        super.setUp()
        original = UserDefaults.standard.object(forKey: key)
    }

    override func tearDown() {
        if let original { UserDefaults.standard.set(original, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
        super.tearDown()
    }

    private func makeWindow() -> SettingsWindow {
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                    styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    func testHiddenFromScreenSharesWhenStealthModeIsOn() {
        UserDefaults.standard.set(true, forKey: key)
        let window = makeWindow()
        window.followStealthMode()
        XCTAssertEqual(window.sharingType, .none)
    }

    func testVisibleWhenStealthModeIsOff() {
        UserDefaults.standard.set(false, forKey: key)
        let window = makeWindow()
        window.followStealthMode()
        XCTAssertEqual(window.sharingType, .readOnly)
    }

    func testFollowsTheToggleWhileTheWindowIsOpen() async throws {
        UserDefaults.standard.set(false, forKey: key)
        let window = makeWindow()
        window.followStealthMode()

        UserDefaults.standard.set(true, forKey: key)
        try await Task.sleep(for: .milliseconds(100))   // the notification is delivered on the main queue
        XCTAssertEqual(window.sharingType, .none, "turning Stealth Mode on must hide an already-open Settings window")

        UserDefaults.standard.set(false, forKey: key)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(window.sharingType, .readOnly)
    }
}
