import XCTest
@testable import MeetingFlow

/// When the account service is down the app used to blame the user: "sign in or
/// add credits", "choose another transcription model", a locked Screen button.
/// None of those are things the user can fix, so none of them may show.
@MainActor
final class BackendOutageClarityTests: XCTestCase {

    // MARK: Calendar tiles

    func testOnlyTheTappedProviderShowsASpinner() {
        let tapped = CalendarTileBusy.state(for: .google, connecting: .google)
        let other = CalendarTileBusy.state(for: .microsoft, connecting: .google)
        XCTAssertTrue(tapped.showsSpinner)
        XCTAssertFalse(other.showsSpinner, "Outlook spun while Google was connecting")
        XCTAssertTrue(other.isDisabled, "the other tile still can't be tapped mid sign-in")
        XCTAssertFalse(tapped.isDisabled && !tapped.showsSpinner)
    }

    func testNoTileIsBusyWhenNothingIsConnecting() {
        for provider in CloudCalendarProvider.allCases {
            let state = CalendarTileBusy.state(for: provider, connecting: nil)
            XCTAssertFalse(state.showsSpinner)
            XCTAssertFalse(state.isDisabled)
        }
    }

    // MARK: Preflight

    func testPreflightBlamesTheServiceNotTheUserWhenAccountIsUnreachable() {
        let snapshot = InterviewPreflightEngine.snapshot(for: InterviewPreflightInputs(
            microphone: .authorized, screenRecordingGranted: true, transcriptionEngine: .whisper,
            transcriptionReady: true, networkOnline: true, aiReady: false, aiChecking: false,
            accountUnreachable: true
        ))
        let ai = snapshot.checks.first { $0.id == "ai-response" }
        XCTAssertFalse(ai?.detail.contains("sign in or add credits") ?? true)
        XCTAssertTrue(ai?.detail.contains("Can't reach") ?? false)
    }

    // MARK: Meeting banners

    func testUnreachableAccountGetsItsOwnBannerNotTheSignInOne() {
        let banner = STTService.aiUnavailableBanner(
            isListening: true, isOnline: true, hasLoadedAccount: true,
            canStartBillableRequest: false, accountUnreachable: true, currentWarning: nil
        )
        XCTAssertEqual(banner, SubscriptionService.accountUnreachableMessage)
    }

    func testRealLimitStillSaysSignInOrAddCredits() {
        let banner = STTService.aiUnavailableBanner(
            isListening: true, isOnline: true, hasLoadedAccount: true,
            canStartBillableRequest: false, accountUnreachable: false, currentWarning: nil
        )
        XCTAssertEqual(banner, STTService.aiLimitedWarning)
    }

    func testNoBannerWhenAnotherWarningIsUpOrOffline() {
        XCTAssertNil(STTService.aiUnavailableBanner(
            isListening: true, isOnline: false, hasLoadedAccount: true,
            canStartBillableRequest: false, accountUnreachable: true, currentWarning: nil))
        XCTAssertNil(STTService.aiUnavailableBanner(
            isListening: true, isOnline: true, hasLoadedAccount: true,
            canStartBillableRequest: false, accountUnreachable: true, currentWarning: "x"))
    }

    func testBackendBannerDoesNotSendTheUserToSettings() {
        XCTAssertFalse(STTService.warningOpensSettings(SubscriptionService.accountUnreachableMessage))
        XCTAssertFalse(STTService.warningOpensSettings(STTService.captionServiceUnreachableWarning))
    }

    func testLiveCaptionGiveUpDuringAnOutageDoesNotSuggestAnotherModel() {
        let giveUp = STTService.streamingGiveUp(isOnline: true, outOfCredits: false, accountUnreachable: true)
        XCTAssertEqual(giveUp.warning, STTService.captionServiceUnreachableWarning)
        XCTAssertFalse(giveUp.warning.contains("Choose another"))
        XCTAssertNotNil(giveUp.slowRetryDelay, "it keeps retrying on its own")
    }

    // MARK: Screen button

    func testScreenButtonIsNotLockedWhenThePlanCouldNotBeLoaded() {
        let sub = SubscriptionService.shared
        sub.debugSetAccountUnreachable(true)
        defer { sub.debugSetAccountUnreachable(false) }
        XCTAssertTrue(ScreenCaptureViewModel.shared.isPremiumUser,
                      "a failed plan load fell back to Free and showed a lock")
    }

    // MARK: Pre-meeting card placement

    func testPreflightPopoverAnchorClearsTheControlBar() {
        let button = CGSize(width: 150, height: 32)
        let rect = PreflightPopoverAnchor.rect(forButtonSize: button)
        XCTAssertGreaterThanOrEqual(rect.maxY, button.height + PreflightPopoverAnchor.barBottomInset)
        XCTAssertEqual(rect.minX, 0)
        XCTAssertEqual(rect.width, button.width)
    }
}
