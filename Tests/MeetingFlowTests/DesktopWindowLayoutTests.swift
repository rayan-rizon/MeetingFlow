import AppKit
import XCTest
import SwiftUI
@testable import MeetingFlow

final class DesktopWindowLayoutTests: XCTestCase {
    func testOversizedAndOffscreenWindowsFitEveryDesktop() {
        let desktops = [
            NSRect(x: 0, y: 0, width: 1024, height: 600),
            NSRect(x: 0, y: 30, width: 1280, height: 690),
            NSRect(x: 0, y: 0, width: 1512, height: 890),
            NSRect(x: -2560, y: 120, width: 2560, height: 1390),
            NSRect(x: 1512, y: -500, width: 3840, height: 2100)
        ]
        for desktop in desktops {
            let frame = DesktopWindowLayout.fittedFrame(
                NSRect(x: -5000, y: 3000, width: 2000, height: 1200), within: desktop
            )
            XCTAssertTrue(desktop.contains(frame), "Window must fit \(desktop)")
            XCTAssertGreaterThanOrEqual(frame.minX, desktop.minX + DesktopWindowLayout.margin)
            XCTAssertLessThanOrEqual(frame.maxY, desktop.maxY - DesktopWindowLayout.margin)
        }
    }

    func testAComfortableWindowIsNotEnlargedOnAnExternalMonitor() {
        let frame = NSRect(x: 1700, y: 200, width: 980, height: 740)
        let desktop = NSRect(x: 1512, y: 0, width: 3840, height: 2100)
        XCTAssertEqual(DesktopWindowLayout.fittedFrame(frame, within: desktop), frame)
    }

    func testScreenInsightShrinksItsViewportWithoutReducingThePreferredHeight() {
        XCTAssertEqual(CodePanelResizeBehavior.viewportHeight(preferred: 700, available: 240), 240)
        XCTAssertEqual(CodePanelResizeBehavior.viewportHeight(preferred: 340, available: 600), 340)
        XCTAssertEqual(CodePanelResizeBehavior.viewportHeight(preferred: 340, available: 40), 130)
    }

    func testOverlayRemainsContainedAcrossDisplaysAndSavedSizes() {
        for desktop in [
            NSRect(x: 0, y: 0, width: 800, height: 560),
            NSRect(x: -1024, y: -200, width: 1024, height: 600),
            NSRect(x: 1512, y: 80, width: 2560, height: 1390),
            NSRect(x: 0, y: 0, width: 800, height: 240)
        ] {
            let bar = OverlayWindowLayout.initialBarFrame(
                within: desktop, width: 1600, height: OverlayWindowLayout.barHeight
            )
            let expanded = OverlayWindowLayout.expandedFrame(
                from: bar, within: desktop, width: 1600, height: 1000
            )
            XCTAssertTrue(desktop.contains(bar))
            XCTAssertTrue(desktop.contains(expanded))
            XCTAssertLessThanOrEqual(expanded.width, OverlayWindowLayout.availableWidth(within: desktop))
            XCTAssertLessThanOrEqual(expanded.height, OverlayWindowLayout.maximumHeight(within: desktop))
        }
    }
    @MainActor
    func testEverySettingsDestinationFitsItsNativeWindowSizes() throws {
        for size in [DesktopWindowLayout.settingsMinimum, DesktopWindowLayout.settingsPreferred,
                     DesktopWindowLayout.settingsMaximum] {
            for tab in SettingsView.SettingsTab.allCases {
                let host = AppDelegate.makeSettingsHostingController(initialTab: tab)
                let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: size),
                    styleMask: AppDelegate.settingsWindowStyleMask, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentViewController = host
                window.contentMinSize = DesktopWindowLayout.settingsMinimum
                window.contentMaxSize = DesktopWindowLayout.settingsMaximum
                window.setContentSize(size)
                host.view.layoutSubtreeIfNeeded()
                XCTAssertEqual(window.contentMinSize, DesktopWindowLayout.settingsMinimum,
                               "\(tab): layout must not overwrite the native resize minimum")
                XCTAssertEqual(window.contentMaxSize, DesktopWindowLayout.settingsMaximum,
                               "\(tab): layout must not overwrite the native resize maximum")
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
                host.view.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.view.bounds.width, size.width, accuracy: 1, "\(tab)")
                XCTAssertLessThanOrEqual(host.view.fittingSize.width, size.width + 1, "\(tab) cannot fit its native window")
                if let directory = ProcessInfo.processInfo.environment["MEETING_FLOW_LAYOUT_SNAPSHOTS"] {
                    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
                    if let bitmap = host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds) {
                        host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
                        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        let name = "\(tab.rawValue)-\(Int(size.width))x\(Int(size.height)).png"
                        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
                    }
                }
                window.close()
            }
        }
    }

    @MainActor
    func testSettingsNativeMinimumCannotBeReplacedBySmallerLayoutProposal() {
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: DesktopWindowLayout.settingsPreferred),
            styleMask: AppDelegate.settingsWindowStyleMask, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 200, height: 100)
        let minimumContent = window.contentRect(forFrameRect: NSRect(origin: .zero, size: window.minSize)).size
        XCTAssertGreaterThanOrEqual(minimumContent.width, DesktopWindowLayout.settingsMinimum.width)
        XCTAssertGreaterThanOrEqual(minimumContent.height, DesktopWindowLayout.settingsMinimum.height)
        let standardFrame = window.windowWillUseStandardFrame(window,
            defaultFrame: NSRect(x: 0, y: 0, width: 1800, height: 1100))
        let standardContent = window.contentRect(forFrameRect: standardFrame).size
        XCTAssertLessThanOrEqual(standardContent.width, DesktopWindowLayout.settingsPreferred.width + 1)
        XCTAssertLessThanOrEqual(standardContent.height, DesktopWindowLayout.settingsPreferred.height + 1)
        if let screen = window.screen ?? NSScreen.main {
            XCTAssertTrue(screen.visibleFrame.contains(standardFrame), "zoom must fit the available desktop")
            let preferredFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: DesktopWindowLayout.settingsPreferred))
            let available = screen.visibleFrame.insetBy(dx: DesktopWindowLayout.margin, dy: DesktopWindowLayout.margin)
            if preferredFrame.width <= available.width && preferredFrame.height <= available.height {
                XCTAssertEqual(standardContent.width, DesktopWindowLayout.settingsPreferred.width, accuracy: 1)
                XCTAssertEqual(standardContent.height, DesktopWindowLayout.settingsPreferred.height, accuracy: 1)
            }
        }
        for proposed in [NSSize(width: 300, height: 200), NSSize(width: 2000, height: 1500)] {
            let frame = window.windowWillResize(window, to: proposed)
            let content = window.contentRect(forFrameRect: NSRect(origin: .zero, size: frame)).size
            XCTAssertGreaterThanOrEqual(content.width, DesktopWindowLayout.settingsMinimum.width)
            XCTAssertGreaterThanOrEqual(content.height, DesktopWindowLayout.settingsMinimum.height)
            XCTAssertLessThanOrEqual(content.width, DesktopWindowLayout.settingsMaximum.width)
            XCTAssertLessThanOrEqual(content.height, DesktopWindowLayout.settingsMaximum.height)
        }
        window.close()
    }

}
