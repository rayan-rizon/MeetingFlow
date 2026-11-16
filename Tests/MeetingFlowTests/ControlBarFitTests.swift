import XCTest
import SwiftUI
import AppKit
@testable import MeetingFlow

/// The bar keeps every label and keycap, so its content has to fit the
/// narrowest overlay preset (600pt). Measured with a real hosting view
/// (`fittingSize` is the content's ideal width, spacer minimums included).
@MainActor
final class ControlBarFitTests: XCTestCase {
    private func contentWidth() -> CGFloat {
        let host = NSHostingView(rootView: ControlBarView(isTranscriptVisible: true).environment(\.colorScheme, .dark))
        host.frame = NSRect(x: 0, y: 0, width: 2_000, height: 100)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.width
    }

    /// Signed in and with Screen shown (the widest idle bar); restores both.
    private func withSignedInPremiumBar(_ body: () -> Void) {
        let auth = SupabaseService.shared
        let wasAuthenticated = auth.isAuthenticated
        let wasLoading = auth.isLoading
        let wasListening = STTService.shared.isListening
        // Not "Connecting…": that pill replaces Start and is narrower.
        auth.isLoading = false
        auth.isAuthenticated = true
        SubscriptionService.shared.debugSetAccountUnreachable(true)
        defer {
            STTService.shared.isListening = wasListening
            auth.isAuthenticated = wasAuthenticated
            auth.isLoading = wasLoading
            SubscriptionService.shared.debugSetAccountUnreachable(false)
        }
        body()
    }

    func testIdleBarFitsTheCompactPreset() {
        withSignedInPremiumBar {
            STTService.shared.isListening = false
            let width = contentWidth()
            XCTAssertLessThanOrEqual(width, OverlayWindowLayout.compactWidth,
                                     "idle bar needs \(width)pt; the compact preset is \(OverlayWindowLayout.compactWidth)pt")
        }
    }

    func testLiveBarFitsTheCompactPreset() {
        withSignedInPremiumBar {
            STTService.shared.isListening = true
            let width = contentWidth()
            XCTAssertLessThanOrEqual(width, OverlayWindowLayout.compactWidth,
                                     "live bar needs \(width)pt; the compact preset is \(OverlayWindowLayout.compactWidth)pt")
        }
    }

    func testRefinedIdleAndLivePillFitTheCompactPreset() {
        let defaults = UserDefaults.standard
        let previousStyle = defaults.object(forKey: OverlayLayoutStyle.defaultsKey)
        defaults.set(OverlayLayoutStyle.refined.rawValue, forKey: OverlayLayoutStyle.defaultsKey)
        defer {
            if let previousStyle {
                defaults.set(previousStyle, forKey: OverlayLayoutStyle.defaultsKey)
            } else {
                defaults.removeObject(forKey: OverlayLayoutStyle.defaultsKey)
            }
        }

        XCTAssertEqual(OverlayWindowLayout.visibleBarHeight(isMinimized: false, isRefined: true), 40)
        XCTAssertEqual(OverlayWindowLayout.collapsedHeight(isMinimized: false, banner: .none, isRefined: true), 40)

        withSignedInPremiumBar {
            STTService.shared.isListening = false
            let idleWidth = contentWidth()
            XCTAssertLessThanOrEqual(idleWidth, OverlayWindowLayout.compactWidth,
                                     "refined idle bar needs \(idleWidth)pt; the compact preset is \(OverlayWindowLayout.compactWidth)pt")

            STTService.shared.isListening = true
            let liveWidth = contentWidth()
            XCTAssertLessThanOrEqual(liveWidth, OverlayWindowLayout.compactWidth,
                                     "refined live bar needs \(liveWidth)pt; the compact preset is \(OverlayWindowLayout.compactWidth)pt")
        }
    }

    func testCompactNoticeUsesLessSpaceBelowEitherControlBar() {
        for refined in [false, true] {
            let bar = OverlayWindowLayout.visibleBarHeight(isMinimized: false, isRefined: refined)
            let compact = OverlayWindowLayout.collapsedHeight(isMinimized: false, banner: .compact, isRefined: refined)
            let full = OverlayWindowLayout.collapsedHeight(isMinimized: false, banner: .full, isRefined: refined)
            XCTAssertEqual(compact - bar, OverlayWindowLayout.compactBannerHeight)
            XCTAssertLessThan(compact, full)
        }
    }

    func testCaptureRefusalDoesNotChangeRefinedControlBarWidth() {
        let defaults = UserDefaults.standard
        let style = defaults.object(forKey: OverlayLayoutStyle.defaultsKey)
        let capture = ScreenCaptureViewModel.shared
        let status = capture.captureStatus
        defaults.set(OverlayLayoutStyle.refined.rawValue, forKey: OverlayLayoutStyle.defaultsKey)
        defer {
            defaults.set(style, forKey: OverlayLayoutStyle.defaultsKey)
            capture.dismissCaptureNotice()
            capture.captureStatus = status
        }

        withSignedInPremiumBar {
            STTService.shared.isListening = false
            let width = contentWidth()
            capture.beginCapture()
            XCTAssertTrue(capture.captureStatusIsNotice)
            XCTAssertEqual(contentWidth(), width, accuracy: 0.5)
            capture.dismissCaptureNotice()
            XCTAssertFalse(capture.captureStatusIsNotice)
        }
    }

    func testRefinedPillShowsStealthAlongItsTopEdge() throws {
        let suiteName = "ControlBarFitTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(OverlayLayoutStyle.refined.rawValue, forKey: OverlayLayoutStyle.defaultsKey)

        func render(stealth: Bool) throws -> NSBitmapImageRep {
            defaults.set(stealth, forKey: "isStealthMode")
            let renderer = ImageRenderer(content: ControlBarView(isTranscriptVisible: false)
                .defaultAppStorage(defaults)
                .environment(\.colorScheme, .dark)
                .frame(width: OverlayWindowLayout.compactWidth))
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }

        let off = try render(stealth: false)
        let on = try render(stealth: true)
        let middle = on.pixelsWide / 2
        let edgeHasMoreBlue = (0..<4).contains { y in
            let baseline = off.colorAt(x: middle, y: y)?.usingColorSpace(.sRGB)?.blueComponent ?? 0
            let shielded = on.colorAt(x: middle, y: y)?.usingColorSpace(.sRGB)?.blueComponent ?? 0
            return shielded > baseline + 0.1
        }
        XCTAssertTrue(edgeHasMoreBlue, "Stealth Mode should add a silver-blue rim to the refined pill.")
    }

    func testDensityNeverDropsLabelsOrKeycapsAtPresetWidths() {
        for width in [OverlayWindowLayout.compactWidth, OverlayWindowLayout.standardWidth, OverlayWindowLayout.wideWidth] {
            // ControlBarView feeds `max(barWidth, defaultWidth)` to the density.
            let effective = max(width, OverlayWindowLayout.defaultWidth)
            for live in [false, true] {
                XCTAssertTrue(ControlBarDensity(width: effective, isLive: live).showsActionLabels)
                XCTAssertTrue(ControlBarDensity.showsKeycaps(width: effective, isLive: live))
            }
        }
    }
}
