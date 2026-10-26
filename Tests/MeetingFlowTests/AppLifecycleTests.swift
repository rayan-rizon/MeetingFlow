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

    func testMeetingStartBlocksWhenRequiredSpeakerPermissionIsMissing() {
        XCTAssertEqual(
            AppDelegate.meetingStartBlocker(
                systemAudioEnabled: true,
                screenRecordingGranted: false
            ),
            .screenRecordingPermission
        )
    }

    func testMeetingStartPassesWhenSpeakerPermissionIsReady() {
        XCTAssertNil(AppDelegate.meetingStartBlocker(
            systemAudioEnabled: true,
            screenRecordingGranted: true
        ))
    }

    func testExplicitMicrophoneOnlyModeDoesNotRequireScreenRecording() {
        XCTAssertNil(AppDelegate.meetingStartBlocker(
            systemAudioEnabled: false,
            screenRecordingGranted: false
        ))
    }

    func testOnlyAServerRejectionEndsARestoredSession() {
        // An outage or no network at launch must keep the refresh token.
        XCTAssertFalse(SupabaseService.isDefinitiveAuthRejection(URLError(.timedOut)))
        XCTAssertFalse(SupabaseService.isDefinitiveAuthRejection(URLError(.notConnectedToInternet)))
        XCTAssertFalse(SupabaseService.isDefinitiveAuthRejection(SupabaseError.networkError("Invalid response")))
        XCTAssertFalse(SupabaseService.isDefinitiveAuthRejection(SupabaseError.apiError(statusCode: 503, message: "")))
        XCTAssertFalse(SupabaseService.isDefinitiveAuthRejection(SupabaseError.apiError(statusCode: 429, message: "")))
        XCTAssertFalse(SupabaseService.isDefinitiveAuthRejection(SupabaseError.apiError(statusCode: 408, message: "")))
        // The server saying the token is invalid ends it.
        XCTAssertTrue(SupabaseService.isDefinitiveAuthRejection(SupabaseError.apiError(statusCode: 400, message: "invalid_grant")))
        XCTAssertTrue(SupabaseService.isDefinitiveAuthRejection(SupabaseError.notAuthenticated))
        XCTAssertTrue(SupabaseService.isDefinitiveAuthRejection(SupabaseError.noRefreshToken))
    }

    func testDelayedKeychainRestoreCannotOverwriteNewlyCreatedSession() {
        XCTAssertFalse(SupabaseService.shouldApplyPersistedSession(
            currentAccessToken: "new-access-token",
            currentRefreshToken: nil
        ))
        XCTAssertFalse(SupabaseService.shouldApplyPersistedSession(
            currentAccessToken: nil,
            currentRefreshToken: "new-refresh-token"
        ))
        XCTAssertTrue(SupabaseService.shouldApplyPersistedSession(
            currentAccessToken: nil,
            currentRefreshToken: nil
        ))
    }

    func testRestoreWatchdogWaitsForInFlightSessionValidation() {
        XCTAssertFalse(SupabaseService.sessionRestoreWatchdogShouldExpire(
            isLoading: true,
            sessionValidationStarted: true
        ))
        XCTAssertTrue(SupabaseService.sessionRestoreWatchdogShouldExpire(
            isLoading: true,
            sessionValidationStarted: false
        ))
        XCTAssertFalse(SupabaseService.sessionRestoreWatchdogShouldExpire(
            isLoading: false,
            sessionValidationStarted: false
        ))
    }
}
