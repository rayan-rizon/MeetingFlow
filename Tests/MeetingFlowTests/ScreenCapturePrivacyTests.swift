import CoreGraphics
import XCTest
@testable import MeetingFlow

final class ScreenCapturePrivacyTests: XCTestCase {
    func testOwnWindowsAreNeverEligibleCaptureTargets() {
        XCTAssertFalse(ScreenCaptureService.isEligibleWindow(
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            isOnScreen: true,
            ownerBundleIdentifier: "com.meetingflow.app",
            currentBundleIdentifier: "com.meetingflow.app"
        ))
    }

    func testOffscreenAndUtilitySizedWindowsAreRejected() {
        XCTAssertFalse(ScreenCaptureService.isEligibleWindow(
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            isOnScreen: false,
            ownerBundleIdentifier: "com.example.editor",
            currentBundleIdentifier: "com.meetingflow.app"
        ))
        XCTAssertFalse(ScreenCaptureService.isEligibleWindow(
            frame: CGRect(x: 0, y: 0, width: 100, height: 80),
            isOnScreen: true,
            ownerBundleIdentifier: "com.example.editor",
            currentBundleIdentifier: "com.meetingflow.app"
        ))
    }

    func testNormalExternalWindowRemainsEligible() {
        XCTAssertTrue(ScreenCaptureService.isEligibleWindow(
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            isOnScreen: true,
            ownerBundleIdentifier: "com.example.editor",
            currentBundleIdentifier: "com.meetingflow.app"
        ))
    }

    func testCaptureTargetDescriptionAlwaysMakesWindowSizeVisible() {
        let target = ScreenCaptureService.CaptureTarget(
            id: 42,
            applicationName: "Browser",
            windowTitle: "Meeting",
            bundleIdentifier: "com.example.browser",
            windowSize: CGSize(width: 1_280, height: 720)
        )

        XCTAssertEqual(target.displayName, "Meeting")
        XCTAssertEqual(target.detail, "Browser · 1280×720")
    }
}
