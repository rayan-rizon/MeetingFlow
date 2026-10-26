import AppKit
import SwiftUI
import XCTest
@testable import MeetingFlow

/// Drives the real onboarding view through a sign-in that completes on the
/// account step. The regression: `OnboardingView` read `isAuthenticated` without
/// observing it, so the account form stayed up after a successful sign-in.
@MainActor
final class OnboardingSignInTransitionTests: XCTestCase {

    private var window: NSWindow?

    override func tearDown() async throws {
        window?.close()
        window = nil
        SupabaseService.shared.isAuthenticated = false
        SupabaseService.shared.currentUser = nil
        try await super.tearDown()
    }

    func testSigningInOnAccountStepHoldsThenAdvancesToPersonalize() async throws {
        let auth = SupabaseService.shared
        auth.isAuthenticated = false
        auth.currentUser = nil

        var steps: [OnboardingView.Step] = []
        let host = NSHostingView(rootView: OnboardingView(
            initialStep: .auth,
            onStepChange: { steps.append($0) }
        ))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: OnboardingView.windowContentSize),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window

        try await Task.sleep(for: .seconds(0.5))
        XCTAssertTrue(steps.isEmpty, "signed out: the account step must stay put")

        auth.isAuthenticated = true

        // The confirmation holds for `signedInHold` before setup moves on.
        try await Task.sleep(for: .seconds(0.8))
        XCTAssertTrue(steps.isEmpty, "confirmation should still be showing: \(steps)")

        try await Task.sleep(for: .seconds(1.2))
        XCTAssertEqual(steps, [.personalize], "sign-in must advance past the account step exactly once")
    }

    func testRestoredSessionSkipsAccountStepImmediately() async throws {
        let auth = SupabaseService.shared
        auth.isAuthenticated = true

        var steps: [OnboardingView.Step] = []
        let host = NSHostingView(rootView: OnboardingView(
            initialStep: .auth,
            onStepChange: { steps.append($0) }
        ))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: OnboardingView.windowContentSize),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window

        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(steps, [.personalize], "an already-valid session has nothing to confirm")
    }
}
