import AppKit
import SwiftUI
import XCTest
@testable import MeetingFlow

/// Drives the real onboarding view through "choose a use case, then Continue",
/// for every use case. Regression for a crash on that path in the shipped build.
@MainActor
final class OnboardingUseCaseContinueTests: XCTestCase {

    private var window: NSWindow?

    override func tearDown() async throws {
        window?.close()
        window = nil
        UserDefaults.standard.removeObject(forKey: OnboardingFlowPolicy.useCaseKey)
        UserDefaults.standard.removeObject(forKey: OnboardingFlowPolicy.stepKey)
        try await super.tearDown()
    }

    func testChoosingAnyUseCaseThenContinueReachesAccess() async throws {
        for useCase in OnboardingUseCase.allCases {
            var steps: [OnboardingStep] = []
            UserDefaults.standard.set(useCase.rawValue, forKey: OnboardingFlowPolicy.useCaseKey)
            let host = NSHostingView(rootView: OnboardingView(
                initialStep: .useCase,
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

            try await Task.sleep(for: .seconds(0.6))
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
            )!
            XCTAssertTrue(window.performKeyEquivalent(with: event), "Return should press Continue for \(useCase)")
            try await Task.sleep(for: .seconds(1.0))
            XCTAssertEqual(steps, [.access], "Continue must reach Access for \(useCase)")
            window.close()
        }
    }

    /// A relaunch resumes at the saved step inside the real window (hosting
    /// controller, full-size content view). Every step must lay out there.
    func testEveryStepLaysOutInTheRealSetupWindow() async throws {
        for step in OnboardingStep.allCases {
            let hosting = NSHostingController(rootView: OnboardingView(initialStep: step))
            hosting.sizingOptions = []
            let window = MinimumSizeWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.install(minimumContentSize: OnboardingView.minimumContentSize)
            window.setContentSize(OnboardingView.windowContentSize)
            window.center()
            window.makeKeyAndOrderFront(nil)
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .seconds(0.8))
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertTrue(window.isVisible, "\(step) should be showing")
            window.close()
        }
    }

    /// Small desktops shrink the setup window below its design size
    /// (`DesktopWindowLayout.fit`). No step may produce an invalid size there.
    func testEveryStepLaysOutAtEveryWindowSize() async throws {
        let sizes: [NSSize] = [
            NSSize(width: 1280, height: 720), NSSize(width: 940, height: 640), NSSize(width: 880, height: 600),
            NSSize(width: 800, height: 520), NSSize(width: 700, height: 460), NSSize(width: 560, height: 380),
            NSSize(width: 1800, height: 1100),
        ]
        for useCase in [OnboardingUseCase.interview, .meeting] {
            UserDefaults.standard.set(useCase.rawValue, forKey: OnboardingFlowPolicy.useCaseKey)
            for step in OnboardingStep.allCases {
                let host = NSHostingView(rootView: OnboardingView(initialStep: step))
                let window = NSWindow(
                    contentRect: NSRect(origin: .zero, size: sizes[0]),
                    styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                window.orderFrontRegardless()
                for size in sizes {
                    window.setContentSize(size)
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .seconds(0.25))
                    host.layoutSubtreeIfNeeded()
                    _ = host.fittingSize
                }
                window.close()
            }
        }
    }
}
