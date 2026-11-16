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

    func testStopShortcutArmsWithoutOpeningTheTranscript() {
        let stt = STTService.shared
        let presentation = OverlayPresentationState.shared
        let confirmation = StopMeetingConfirmation.shared
        let wasListening = stt.isListening
        let wasVisible = presentation.isTranscriptVisible
        confirmation.disarm()
        stt.isListening = true
        presentation.setTranscriptVisible(false)
        defer {
            confirmation.disarm()
            stt.isListening = wasListening
            presentation.setTranscriptVisible(wasVisible)
        }

        UnifiedWindowController.shared.perform(25)

        XCTAssertTrue(confirmation.isArmed)
        XCTAssertFalse(presentation.isTranscriptVisible)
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
