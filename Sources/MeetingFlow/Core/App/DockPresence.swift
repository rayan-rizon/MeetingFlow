import AppKit

/// Whether Meeting Flow shows in the Dock and ⌘Tab.
///
/// The app is a menu-bar utility (`LSUIElement`). Windows that need full
/// keyboard focus switched it to a regular app, and onboarding never switched
/// it back, so the Dock icon stayed for the rest of the run — on screen for
/// everyone in a shared-screen meeting, with stealth on. Stealth now wins:
/// with it on, the app stays out of the Dock and ⌘Tab whenever it can.
enum DockPresence {
    /// Sign-in and onboarding happen before any meeting and need text fields
    /// that take the keyboard reliably, so they keep the regular policy.
    /// Settings shows in the Dock only while stealth is off.
    static func policy(stealth: Bool, signInOrOnboardingOpen: Bool, settingsOpen: Bool) -> NSApplication.ActivationPolicy {
        if signInOrOnboardingOpen { return .regular }
        return settingsOpen && !stealth ? .regular : .accessory
    }
}
