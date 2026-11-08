import XCTest
@testable import MeetingFlow

/// Which screen the app shows first, and when the sign-in gate may open. Decided from facts
/// about the launch, so every ordering the AppKit code used to be trusted with (restore still
/// in flight, onboarding half-finished, signed out in a meeting) is a plain assertion.
final class LaunchRoutingTests: XCTestCase {
    /// A returning user's launch once the stored session has been read.
    private func launch(_ edit: (inout LaunchState) -> Void = { _ in }) -> LaunchState {
        var state = LaunchState(
            signedIn: true, sessionRestoreInFlight: false, onboardingComplete: true,
            onboardingAuthSkipped: false, onboardingWindowOpen: false, signInWindowOpen: false,
            microphoneGranted: true, screenCaptureGranted: true, onboardingPersonalized: true)
        edit(&state)
        return state
    }

    // MARK: - First screen

    func testSetupIsNotRepeatedOnceItIsDone() {
        XCTAssertEqual(LaunchRouting.route(launch()), .showMainApp)
        // Even mid-restore: a finished setup never waits on the network.
        XCTAssertEqual(LaunchRouting.route(launch { $0.sessionRestoreInFlight = true }), .showMainApp)
    }

    func testAnUnfinishedSetupWaitsForTheStoredSessionBeforeDeciding() {
        let state = launch { $0.onboardingComplete = false; $0.sessionRestoreInFlight = true }
        XCTAssertEqual(LaunchRouting.route(state), .waitForSessionRestore,
                       "isLoading is true for everyone until the session is read, so it cannot say who is returning")
    }

    func testAReturningUserWhoDismissedSetupSkipsItAndIsRemembered() {
        let state = launch { $0.onboardingComplete = false }
        XCTAssertEqual(LaunchRouting.route(state), .showMainAppAndRecordSetupDone)
    }

    func testASignedInMacWithBothPermissionsStillNeedsSetupUntilAUseCaseIsChosen() {
        // A reinstall or restored session used to skip setup entirely, so role, use case and
        // language were never written and the assistant answered for the default profile.
        let state = launch { $0.onboardingComplete = false; $0.onboardingPersonalized = false }
        XCTAssertEqual(LaunchRouting.route(state), .showOnboarding)
    }

    func testAnyMissingPieceSendsTheUserToSetup() {
        XCTAssertEqual(LaunchRouting.route(launch { $0.onboardingComplete = false; $0.signedIn = false }), .showOnboarding)
        XCTAssertEqual(LaunchRouting.route(launch { $0.onboardingComplete = false; $0.microphoneGranted = false }), .showOnboarding)
        XCTAssertEqual(LaunchRouting.route(launch { $0.onboardingComplete = false; $0.screenCaptureGranted = false }), .showOnboarding)
    }

    // MARK: - Sign-in gate

    func testASignedOutUserAfterRestoreSeesTheGate() {
        XCTAssertEqual(LaunchRouting.signInGate(launch { $0.signedIn = false }, initiatedByUser: false), .present)
        XCTAssertEqual(LaunchRouting.signInGate(launch { $0.signedIn = false }, initiatedByUser: true), .present)
    }

    func testTheGateNeverOpensWhileARestoreIsInFlight() {
        let state = launch { $0.signedIn = false; $0.sessionRestoreInFlight = true }
        XCTAssertEqual(LaunchRouting.signInGate(state, initiatedByUser: false), .stayClosed,
                       "isAuthenticated starts false, so presenting here showed signed-in users a sign-in window on every launch")
        XCTAssertEqual(LaunchRouting.signInGate(state, initiatedByUser: true), .stayClosed)
    }

    func testASignedInUserIsNeverShownTheGate() {
        XCTAssertEqual(LaunchRouting.signInGate(launch(), initiatedByUser: true), .stayClosed)
    }

    func testOnboardingOwnsSignInWhileItIsOpen() {
        let state = launch { $0.signedIn = false; $0.onboardingWindowOpen = true }
        XCTAssertEqual(LaunchRouting.signInGate(state, initiatedByUser: true), .focusOnboarding,
                       "a Sign In click brings setup forward instead of stacking a second sign-in UI")
        XCTAssertEqual(LaunchRouting.signInGate(state, initiatedByUser: false), .stayClosed,
                       "an automatic open must not steal focus from setup")
    }

    func testAutomaticOpensRespectUnfinishedAndSkippedSetup() {
        let unfinished = launch { $0.signedIn = false; $0.onboardingComplete = false }
        XCTAssertEqual(LaunchRouting.signInGate(unfinished, initiatedByUser: false), .stayClosed)
        XCTAssertEqual(LaunchRouting.signInGate(unfinished, initiatedByUser: true), .present,
                       "an explicit Sign In click must always work")

        let skipped = launch { $0.signedIn = false; $0.onboardingAuthSkipped = true }
        XCTAssertEqual(LaunchRouting.signInGate(skipped, initiatedByUser: false), .stayClosed)
        XCTAssertEqual(LaunchRouting.signInGate(skipped, initiatedByUser: true), .present)
    }

    func testAnOpenGateIsBroughtForwardNotDuplicated() {
        let state = launch { $0.signedIn = false; $0.signInWindowOpen = true }
        XCTAssertEqual(LaunchRouting.signInGate(state, initiatedByUser: true), .focusSignIn)
        XCTAssertEqual(LaunchRouting.signInGate(state, initiatedByUser: false), .focusSignIn)
    }

    // MARK: - Settings reset

    func testOnlyARealSignOutClearsSettings() {
        XCTAssertFalse(LaunchRouting.shouldResetSettings(previousSignedIn: nil, signedIn: false), "first value after launch")
        XCTAssertFalse(LaunchRouting.shouldResetSettings(previousSignedIn: false, signedIn: true), "session restore")
        XCTAssertFalse(LaunchRouting.shouldResetSettings(previousSignedIn: false, signedIn: false))
        XCTAssertTrue(LaunchRouting.shouldResetSettings(previousSignedIn: true, signedIn: false))
    }
}
