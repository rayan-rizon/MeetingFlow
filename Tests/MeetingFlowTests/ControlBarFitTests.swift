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
        XCTAssertEqual(OverlayWindowLayout.collapsedHeight(isMinimized: false, hasBanner: false, isRefined: true), 40)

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
