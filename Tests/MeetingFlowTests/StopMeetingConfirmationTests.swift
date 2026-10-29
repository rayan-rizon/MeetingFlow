import XCTest
@testable import MeetingFlow

@MainActor
final class StopMeetingConfirmationTests: XCTestCase {
    func testFirstPressArmsAndSecondConfirms() {
        let confirmation = StopMeetingConfirmation()
        XCTAssertFalse(confirmation.request())
        XCTAssertTrue(confirmation.isArmed)
        XCTAssertTrue(confirmation.request())
        XCTAssertFalse(confirmation.isArmed)
    }

    func testImmediateSecondClickIsIgnoredAndStaysArmed() {
        let confirmation = StopMeetingConfirmation()
        XCTAssertFalse(confirmation.request(settle: 5))
        XCTAssertFalse(confirmation.request(settle: 5))
        XCTAssertTrue(confirmation.isArmed)
    }

    func testDisarmClearsPendingStop() {
        let confirmation = StopMeetingConfirmation()
        _ = confirmation.request()
        confirmation.disarm()
        XCTAssertFalse(confirmation.isArmed)
        XCTAssertFalse(confirmation.request())
    }
}
