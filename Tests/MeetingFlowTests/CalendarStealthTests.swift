import XCTest
@testable import MeetingFlow

/// With Stealth Mode on, nothing about connecting a calendar may open a window
/// that a screen share would show: macOS's permission prompt, the provider's
/// sign-in page, or System Settings.
@MainActor
final class CalendarStealthTests: XCTestCase {
    private let key = "isStealthMode"
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.object(forKey: key)
        CalendarService.shared.notice = nil
        CloudCalendarService.shared.lastError = nil
    }

    override func tearDown() {
        if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        CalendarService.shared.notice = nil
        CloudCalendarService.shared.lastError = nil
        super.tearDown()
    }

    func testStealthIsOnByDefaultLikeEveryOtherStealthSwitch() {
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(CalendarStealth.isOn)
        UserDefaults.standard.set(false, forKey: key)
        XCTAssertFalse(CalendarStealth.isOn)
    }

    func testAskingMacOSForCalendarAccessIsRefusedWhileStealthIsOn() async {
        UserDefaults.standard.set(true, forKey: key)
        await CalendarService.shared.requestAccess()
        XCTAssertEqual(CalendarService.shared.notice, CalendarStealth.blockedMessage)
    }

    func testOpeningSystemSettingsIsRefusedWhileStealthIsOn() {
        UserDefaults.standard.set(true, forKey: key)
        CalendarService.openPrivacySettings()
        XCTAssertEqual(CalendarService.shared.notice, CalendarStealth.blockedMessage)
    }

    func testProviderSignInIsRefusedWhileStealthIsOnAndNeverBecomesBusy() async {
        UserDefaults.standard.set(true, forKey: key)
        for provider in CloudCalendarProvider.allCases {
            await CloudCalendarService.shared.connect(provider)
            XCTAssertEqual(CloudCalendarService.shared.lastError, CalendarStealth.blockedMessage)
            XCTAssertFalse(CloudCalendarService.shared.isBusy)
        }
    }

    func testAServerThatIsNotSetUpIsDescribedPlainly() {
        for status in [404, 503] {
            let message = CloudCalendarService.friendlyMessage(
                for: SupabaseError.apiError(statusCode: status, message: "x"), provider: .google
            )
            XCTAssertEqual(message, "Google Calendar isn't set up on the server yet.")
        }
        let offline = CloudCalendarService.friendlyMessage(for: SupabaseError.networkError("down"), provider: .microsoft)
        XCTAssertTrue(offline.contains("Check your connection"))
    }
}
