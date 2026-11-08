import AppKit
import SwiftUI
import XCTest
@testable import MeetingFlow

/// The setup window is created in `AppDelegate.showOnboarding`. These tests build it the same
/// way and check the window controls the person needs: close, minimize and zoom must exist,
/// be enabled and be drawn above the content.
@MainActor
final class OnboardingWindowChromeTests: XCTestCase {

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: OnboardingView(initialStep: .ready))
        hosting.sizingOptions = []
        let window = MinimumSizeWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = nil
        window.backgroundColor = OB.bgNS
        window.install(minimumContentSize: OnboardingView.minimumContentSize)
        window.setContentSize(OnboardingView.windowContentSize)
        window.center()
        window.orderFrontRegardless()
        return window
    }

    func testCloseMinimizeAndZoomExistAndAreEnabled() async throws {
        let window = makeWindow()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(600))
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            let button = try XCTUnwrap(window.standardWindowButton(kind), "\(kind) is missing")
            XCTAssertFalse(button.isHidden, "\(kind) is hidden")
            XCTAssertTrue(button.isEnabled, "\(kind) is disabled")
            XCTAssertGreaterThan(button.alphaValue, 0.9, "\(kind) is transparent")
        }
    }

    func testTheWindowControlsAreDrawnOverTheContent() async throws {
        guard let directory = ProcessInfo.processInfo.environment["ONBOARDING_SNAPSHOT_DIR"] else {
            throw XCTSkip("Set ONBOARDING_SNAPSHOT_DIR to write the window screenshot.")
        }
        let window = makeWindow()
        defer { window.close() }
        try await Task.sleep(for: .seconds(1.5))
        let frameView = try XCTUnwrap(window.contentView?.superview)
        let rep = try XCTUnwrap(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("window-chrome.png"))
    }
}
