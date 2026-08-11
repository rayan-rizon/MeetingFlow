import AppKit
import XCTest
@testable import MeetingFlow

/// The overlay used to be rendered into whatever height the panel already had —
/// usually the 56pt control bar — so opening the transcript produced a window
/// too short to read and a scroll view with almost no viewport. These pin the
/// standard size, the saved-size restore, and the on-screen clamping.
final class OverlayWindowLayoutTests: XCTestCase {

    private let visible = NSRect(x: 0, y: 0, width: 1_440, height: 900)

    private func barFrame(width: CGFloat = 900, top: CGFloat = 860) -> NSRect {
        NSRect(
            x: 200,
            y: top - OverlayWindowLayout.barHeight,
            width: width,
            height: OverlayWindowLayout.barHeight
        )
    }

    // MARK: - Expanding

    func testExpandingFromTheBarReachesTheStandardSize() {
        let expanded = OverlayWindowLayout.expandedFrame(
            from: barFrame(),
            within: visible,
            savedHeight: 0
        )

        XCTAssertEqual(expanded.height, OverlayWindowLayout.defaultHeight)
        XCTAssertEqual(expanded.width, 900)
    }

    func testExpandingKeepsTheControlBarWhereItWas() {
        let bar = barFrame()

        let expanded = OverlayWindowLayout.expandedFrame(
            from: bar,
            within: visible,
            savedHeight: 0
        )

        XCTAssertEqual(expanded.maxY, bar.maxY, "The bar must not jump when the transcript opens")
        XCTAssertEqual(expanded.minX, bar.minX)
    }

    func testSavedHeightIsRestored() {
        let expanded = OverlayWindowLayout.expandedFrame(
            from: barFrame(),
            within: visible,
            savedHeight: 720
        )

        XCTAssertEqual(expanded.height, 720)
    }

    func testOutOfRangeSavedHeightFallsBackToTheStandardSize() {
        for savedHeight in [0.0, 12.0, 4_000.0] {
            let expanded = OverlayWindowLayout.expandedFrame(
                from: barFrame(),
                within: visible,
                savedHeight: savedHeight
            )
            XCTAssertEqual(
                expanded.height,
                OverlayWindowLayout.defaultHeight,
                "savedHeight \(savedHeight) is not a usable window height"
            )
        }
    }

    // MARK: - Staying on screen

    func testExpandedWindowIsLiftedRatherThanRunOffTheBottom() {
        // A bar sitting low on a short screen: expanding downward would put the
        // transcript below the visible area entirely.
        let shortScreen = NSRect(x: 0, y: 0, width: 1_280, height: 700)
        let bar = NSRect(x: 100, y: 220, width: 900, height: OverlayWindowLayout.barHeight)

        let expanded = OverlayWindowLayout.expandedFrame(
            from: bar,
            within: shortScreen,
            savedHeight: 0
        )

        XCTAssertGreaterThanOrEqual(expanded.minY, shortScreen.minY + OverlayWindowLayout.screenMargin)
        XCTAssertLessThanOrEqual(expanded.maxY, shortScreen.maxY)
    }

    func testHeightIsCappedByTheVisibleFrame() {
        let shortScreen = NSRect(x: 0, y: 0, width: 1_280, height: 500)

        let expanded = OverlayWindowLayout.expandedFrame(
            from: NSRect(x: 100, y: 420, width: 900, height: OverlayWindowLayout.barHeight),
            within: shortScreen,
            savedHeight: 900
        )

        XCTAssertLessThanOrEqual(
            expanded.height,
            shortScreen.height - OverlayWindowLayout.screenMargin * 2
        )
    }

    func testWidthIsClampedIntoTheSupportedRange() {
        let tooNarrow = OverlayWindowLayout.expandedFrame(
            from: barFrame(width: 320),
            within: visible,
            savedHeight: 0
        )
        let tooWide = OverlayWindowLayout.expandedFrame(
            from: barFrame(width: 2_000),
            within: visible,
            savedHeight: 0
        )

        XCTAssertEqual(tooNarrow.width, OverlayWindowLayout.minWidth)
        XCTAssertEqual(tooWide.width, OverlayWindowLayout.maxWidth)
    }

    // MARK: - Collapsing

    func testCollapsingReturnsToTheBarWithoutMovingItsTopEdge() {
        let expanded = NSRect(x: 200, y: 280, width: 900, height: 580)

        let collapsed = OverlayWindowLayout.collapsedFrame(
            from: expanded,
            barHeight: OverlayWindowLayout.barHeight
        )

        XCTAssertEqual(collapsed.height, OverlayWindowLayout.barHeight)
        XCTAssertEqual(collapsed.maxY, expanded.maxY)
        XCTAssertEqual(collapsed.width, expanded.width)
    }

    func testExpandCollapseRoundTripIsStable() {
        let bar = barFrame()

        let expanded = OverlayWindowLayout.expandedFrame(
            from: bar,
            within: visible,
            savedHeight: 0
        )
        let collapsed = OverlayWindowLayout.collapsedFrame(
            from: expanded,
            barHeight: OverlayWindowLayout.barHeight
        )

        XCTAssertEqual(collapsed, bar)
    }

    // MARK: - Banner allowance

    /// The panel is a fixed size, and a banner is stacked *above* the control
    /// bar. Without extra height the bar was simply clipped off the bottom of
    /// the window — visible as a half-cut "Stop Meeting" row under the warning.
    func testCollapsedHeightMakesRoomForABanner() {
        let withoutBanner = OverlayWindowLayout.collapsedHeight(isMinimized: false, hasBanner: false)
        let withBanner = OverlayWindowLayout.collapsedHeight(isMinimized: false, hasBanner: true)

        XCTAssertEqual(withoutBanner, OverlayWindowLayout.barHeight)
        XCTAssertEqual(withBanner, OverlayWindowLayout.barHeight + OverlayWindowLayout.bannerHeight)
        XCTAssertGreaterThan(withBanner, withoutBanner)
    }

    func testMinimizedBarAlsoMakesRoomForABanner() {
        let withBanner = OverlayWindowLayout.collapsedHeight(isMinimized: true, hasBanner: true)

        XCTAssertEqual(
            withBanner,
            OverlayWindowLayout.minimizedBarHeight + OverlayWindowLayout.bannerHeight
        )
    }

    func testBannerAllowanceCoversTheBannerItRepresents() {
        // Banner content is a 28pt icon row with 10pt vertical padding, sitting
        // inside 8pt of outer padding. Anything less clips the control bar.
        XCTAssertGreaterThanOrEqual(OverlayWindowLayout.bannerHeight, 56)
    }

    func testBannerGrowthKeepsTheWindowTopAnchored() {
        let bar = barFrame()
        let grown = OverlayWindowLayout.collapsedFrame(
            from: bar,
            barHeight: OverlayWindowLayout.collapsedHeight(isMinimized: false, hasBanner: true)
        )

        XCTAssertEqual(grown.maxY, bar.maxY, "The window grows downward, not upward into the menu bar")
        XCTAssertGreaterThan(grown.height, bar.height)
    }

    // MARK: - Width preference

    func testPreferredWidthRejectsUnusableSavedValues() {
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 0), OverlayWindowLayout.defaultWidth)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 100), OverlayWindowLayout.defaultWidth)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 9_999), OverlayWindowLayout.defaultWidth)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 1_000), 1_000)
    }
}
