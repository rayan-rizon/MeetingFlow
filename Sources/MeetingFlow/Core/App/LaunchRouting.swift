import Foundation

/// What is true about the app at the moment a launch decision is made.
///
/// `AppDelegate` reads these from the session service, the windows it has open and
/// the system's permission state, and asks `LaunchRouting` what to do. Nothing here
/// touches AppKit, so every ordering is testable.
struct LaunchState: Equatable, Sendable {
    var signedIn: Bool
    /// The stored session is still being read. `signedIn` is `false` until it finishes,
    /// for returning and new users alike.
    var sessionRestoreInFlight: Bool
    var onboardingComplete: Bool
    /// The user chose to continue without signing in during setup.
    var onboardingAuthSkipped: Bool
    var onboardingWindowOpen: Bool
    var microphoneGranted: Bool
    var screenCaptureGranted: Bool
    /// A use case was chosen during setup. Without it the assistant answers for
    /// the default profile, so a signed-in Mac with both permissions still needs setup.
    var onboardingPersonalized: Bool
}

/// Which screen the app shows first, and when the sign-in gate may open.
enum LaunchRouting {
    enum Route: Equatable {
        case showMainApp
        /// Setup was dismissed but nothing is left to do (signed in, both permissions
        /// granted, use case chosen): show the app and remember it,
        /// so the wizard is not walked through again on every launch.
        case showMainAppAndRecordSetupDone
        case showOnboarding
        /// Signed out with both permissions already granted (for example after a
        /// sign-out): nothing to set up, so go straight to the sign-in window.
        case showSignIn
        /// Who is returning is not known until the stored session has been read; decide
        /// again once the restore resolves.
        case waitForSessionRestore
    }

    enum SignInGate: Equatable {
        case present
        /// Setup has its own sign-in step; bring it forward instead of stacking a second.
        case focusOnboarding
        case stayClosed
    }

    /// Call at launch and again when the session restore resolves.
    static func route(_ state: LaunchState) -> Route {
        if state.onboardingComplete { return .showMainApp }
        if state.sessionRestoreInFlight { return .waitForSessionRestore }
        if !state.signedIn && state.microphoneGranted && state.screenCaptureGranted { return .showSignIn }
        let nothingLeftToSetUp = state.signedIn && state.microphoneGranted && state.screenCaptureGranted
            && state.onboardingPersonalized
        return nothingLeftToSetUp ? .showMainAppAndRecordSetupDone : .showOnboarding
    }

    /// An automatic open (`initiatedByUser == false`) happens on a sign-out or a failed
    /// restore and must never take focus from anything. An explicit Sign In click must
    /// always do something visible, except while a restore is in flight or the user is
    /// already signed in.
    static func signInGate(_ state: LaunchState, initiatedByUser: Bool) -> SignInGate {
        if !initiatedByUser && state.onboardingAuthSkipped { return .stayClosed }
        if state.onboardingWindowOpen { return initiatedByUser ? .focusOnboarding : .stayClosed }
        if !initiatedByUser && !state.onboardingComplete { return .stayClosed }
        if state.sessionRestoreInFlight { return .stayClosed }
        if state.signedIn { return .stayClosed }
        return .present
    }

    /// The auth publisher starts at `false` while a stored session is restored; clearing
    /// settings there erased overlay and model preferences on every launch. Only a real
    /// signed-in to signed-out transition counts.
    static func shouldResetSettings(previousSignedIn: Bool?, signedIn: Bool) -> Bool {
        previousSignedIn == true && !signedIn
    }
}
