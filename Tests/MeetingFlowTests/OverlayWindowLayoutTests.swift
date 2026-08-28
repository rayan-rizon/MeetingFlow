import AppKit
import XCTest
@testable import MeetingFlow

/// Regression coverage for the single unified overlay contract. Collapsing the
/// transcript must shrink the real native panel, not leave a tall click surface.
final class OverlayWindowLayoutTests: XCTestCase {
    private let visible = NSRect(x: 0, y: 0, width: 1_440, height: 900)

    private func barFrame(y: CGFloat = 824, height: CGFloat = OverlayWindowLayout.barHeight) -> NSRect {
        NSRect(x: 270, y: y, width: OverlayWindowLayout.defaultWidth, height: height)
    }

    private func settleFrameAnimation() {
        RunLoop.main.run(
            until: Date(timeIntervalSinceNow: OverlayWindowLayout.frameAnimationDuration + 0.1)
        )
    }

    func testExpandedUnifiedPanelAllowsNativeResizeAndUsesExplicitAppKitDragLane() {
        XCTAssertTrue(OverlayWindowInteraction.allowsNativeResize)
        XCTAssertTrue(OverlayWindowInteraction.usesExplicitAppKitDragLane)
        XCTAssertFalse(OverlayWindowInteraction.interceptsControlMouseEvents)
    }

    func testLateResponseCompletionCannotReopenTranscriptAfterMeetingStops() {
        XCTAssertFalse(
            OverlayWindowInteraction.shouldRevealTranscriptForResponseCompletion(isMeetingActive: false)
        )
        XCTAssertTrue(
            OverlayWindowInteraction.shouldRevealTranscriptForResponseCompletion(isMeetingActive: true)
        )
    }

    func testMinimumWidthPreservesCompleteControlBar() {
        XCTAssertEqual(OverlayWindowLayout.minWidth, OverlayWindowLayout.defaultWidth)
    }

    func testMinimizedBarUsesOnlyThePillWidthAsItsNativeHitSurface() {
        let frame = OverlayWindowLayout.initialBarFrame(
            within: visible,
            width: OverlayWindowLayout.minimizedWidth,
            height: OverlayWindowLayout.minimizedBarHeight
        )

        XCTAssertEqual(frame.width, OverlayWindowLayout.minimizedWidth)
        XCTAssertEqual(frame.height, OverlayWindowLayout.minimizedBarHeight)
    }

    /// The panel tracks the drawn surface and nothing else. A report renders
    /// inside the transcript surface, so a report with the transcript hidden
    /// must still collapse — expanding there left an invisible tall panel that
    /// swallowed every click meant for the app underneath.
    func testPanelExpandsOnlyWithTheVisibleTranscriptSurface() {
        XCTAssertFalse(
            OverlayWindowLayout.shouldExpand(transcriptVisible: false, hasReport: false)
        )
        XCTAssertTrue(
            OverlayWindowLayout.shouldExpand(transcriptVisible: true, hasReport: false)
        )
        XCTAssertFalse(
            OverlayWindowLayout.shouldExpand(transcriptVisible: false, hasReport: true)
        )
        XCTAssertTrue(
            OverlayWindowLayout.shouldExpand(transcriptVisible: true, hasReport: true)
        )
    }

    func testInitialBarIsTopCentered() {
        let frame = OverlayWindowLayout.initialBarFrame(
            within: visible,
            width: OverlayWindowLayout.defaultWidth,
            height: OverlayWindowLayout.barHeight
        )
        XCTAssertEqual(frame.midX, visible.midX)
        XCTAssertEqual(frame.maxY, visible.maxY - OverlayWindowLayout.screenMargin)
        XCTAssertEqual(frame.height, OverlayWindowLayout.barHeight)
    }

    func testExpandedFrameKeepsTheBarTopAnchored() {
        let bar = barFrame()
        let expanded = OverlayWindowLayout.expandedFrame(
            from: bar,
            within: visible,
            height: OverlayWindowLayout.defaultHeight
        )
        XCTAssertEqual(expanded.maxY, bar.maxY)
        XCTAssertEqual(expanded.width, bar.width)
        XCTAssertGreaterThan(expanded.height, bar.height)
    }

    func testExpandedFrameStaysWithinVisibleDesktop() {
        let lowBar = barFrame(y: 60)
        let expanded = OverlayWindowLayout.expandedFrame(
            from: lowBar,
            within: visible,
            height: OverlayWindowLayout.codeExpandedHeight
        )
        XCTAssertGreaterThanOrEqual(expanded.minY, visible.minY + OverlayWindowLayout.screenMargin)
        XCTAssertLessThanOrEqual(expanded.maxY, visible.maxY - OverlayWindowLayout.screenMargin)
    }

    func testIdleExpandedFrameUsesCompactReadableHeight() {
        let expanded = OverlayWindowLayout.expandedFrame(
            from: barFrame(),
            within: visible,
            height: OverlayWindowLayout.idleHeight
        )

        XCTAssertEqual(expanded.height, OverlayWindowLayout.minHeight)
    }

    func testCollapseRestoresOnlyBarHitSurfaceAtSameTopEdge() {
        let expanded = OverlayWindowLayout.expandedFrame(
            from: barFrame(),
            within: visible,
            height: OverlayWindowLayout.defaultHeight
        )
        let collapsed = OverlayWindowLayout.collapsedFrame(
            from: expanded,
            barHeight: OverlayWindowLayout.barHeight
        )
        XCTAssertEqual(collapsed.maxY, expanded.maxY)
        XCTAssertEqual(collapsed.height, OverlayWindowLayout.barHeight)
    }

    func testBannerAddsHeightWithoutMovingTheBarBottom() {
        let bare = barFrame()
        let withBanner = OverlayWindowLayout.collapsedFrame(
            from: bare,
            barHeight: OverlayWindowLayout.collapsedHeight(isMinimized: false, hasBanner: true)
        )
        XCTAssertEqual(withBanner.maxY, bare.maxY)
        XCTAssertEqual(withBanner.height, OverlayWindowLayout.barHeight + OverlayWindowLayout.bannerHeight)
    }

    func testBarMovementIsClampedToVisibleDesktop() {
        let outside = NSRect(x: -900, y: 2_000, width: 900, height: 56)
        let adjusted = OverlayWindowLayout.constrainedBarFrame(outside, within: visible)
        XCTAssertGreaterThanOrEqual(adjusted.minX, visible.minX)
        XCTAssertLessThanOrEqual(adjusted.maxX, visible.maxX)
        XCTAssertGreaterThanOrEqual(adjusted.minY, visible.minY)
        XCTAssertLessThanOrEqual(adjusted.maxY, visible.maxY)
    }

    func testSavedWidthRejectsClippingValues() {
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 0), OverlayWindowLayout.defaultWidth)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 320), OverlayWindowLayout.defaultWidth)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 1_000), 1_000)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 9_999), OverlayWindowLayout.defaultWidth)
    }

    func testPresentationStateIsTheSingleVisibilitySource() {
        let state = OverlayPresentationState.shared
        state.setTranscriptVisible(false)
        XCTAssertFalse(state.isTranscriptVisible)
        state.setTranscriptVisible(true)
        XCTAssertTrue(state.isTranscriptVisible)
        state.setTranscriptVisible(false)
    }

    @MainActor
    func testInstallingSwiftUIHostRetainsTheRealCollapsedPanelFrame() {
        // Collapsed (transcript hidden) uses the narrower toolbar-only width,
        // not `defaultWidth` — that shared width is what left a dead gap in
        // the middle of the bar. See `barOnlyWidth`.
        OverlayPresentationState.shared.setTranscriptVisible(false)
        UnifiedWindowController.shared.setup()
        guard let snapshot = UnifiedWindowController.shared.runtimeSnapshot else {
            return XCTFail("Expected unified native overlay panel")
        }
        XCTAssertEqual(snapshot.frame.width, OverlayWindowLayout.barOnlyWidth)
        XCTAssertEqual(snapshot.frame.height, OverlayWindowLayout.barHeight)
        XCTAssertFalse(snapshot.transcriptVisible)
        XCTAssertTrue(snapshot.isResizable)
    }

    @MainActor
    func testShowingAndHidingTranscriptSettlesTheSinglePanelFrame() {
        let controller = UnifiedWindowController.shared
        controller.setup()
        controller.showTranscript()
        settleFrameAnimation()
        guard let shown = controller.runtimeSnapshot else {
            return XCTFail("Expected runtime overlay state")
        }
        XCTAssertTrue(shown.transcriptVisible)
        XCTAssertGreaterThan(shown.frame.height, OverlayWindowLayout.barHeight)
        // Opening the transcript must widen out from the narrow toolbar to the
        // width the transcript is actually readable at, regardless of what
        // width the collapsed bar started from.
        // The active test display can be narrower than the preferred 900pt
        // transcript width. The contract is that the panel grows beyond the
        // toolbar-only frame without exceeding the preferred maximum.
        XCTAssertGreaterThan(shown.frame.width, OverlayWindowLayout.barOnlyWidth)
        XCTAssertLessThanOrEqual(shown.frame.width, OverlayWindowLayout.defaultWidth)

        controller.toggleTranscript()
        settleFrameAnimation()
        guard let hidden = controller.runtimeSnapshot else {
            return XCTFail("Expected collapsed runtime overlay state")
        }
        XCTAssertFalse(hidden.transcriptVisible)
        XCTAssertEqual(hidden.frame.height, OverlayWindowLayout.barHeight)
        // And it must narrow back down rather than leaving the panel at
        // transcript width with an empty toolbar rattling around inside it.
        XCTAssertEqual(hidden.frame.width, OverlayWindowLayout.barOnlyWidth)
        XCTAssertFalse(hidden.ignoresMouseEvents)
    }

    @MainActor
    func testBarOnlyWidthLeavesRoomForTheFullToolbarContent() {
        // Guards against the failure mode narrowing risks: `barOnlyWidth` must
        // stay comfortably above `minWidth`'s floor logic and never be mistaken
        // for a transcript-capable width, or the toolbar's trailing controls
        // would be squeezed or the divider logic would misfire.
        XCTAssertLessThan(OverlayWindowLayout.barOnlyWidth, OverlayWindowLayout.defaultWidth)
        XCTAssertGreaterThan(OverlayWindowLayout.barOnlyWidth, OverlayWindowLayout.minimizedWidth * 4)
    }

    func testSavedHeightRejectsClippingValues() {
        XCTAssertEqual(OverlayWindowLayout.preferredHeight(saved: 0, fallback: 580), 580)
        XCTAssertEqual(OverlayWindowLayout.preferredHeight(saved: 720, fallback: 580), 720)
        XCTAssertEqual(OverlayWindowLayout.preferredHeight(saved: 9_999, fallback: 580), 580)
    }

    func testExpandedResizeNeverUndercutsTheControlBarAndOverlayBody() {
        let clamped = OverlayWindowLayout.constrainedExpandedSize(
            NSSize(width: 940, height: 120),
            within: visible
        )
        XCTAssertEqual(clamped.width, 940)
        XCTAssertEqual(clamped.height, OverlayWindowLayout.minHeight)
        XCTAssertGreaterThan(
            clamped.height,
            OverlayWindowLayout.barHeight + 200,
            "The panel must have room for both the control bar and OverlayView's minimum body"
        )
    }

    func testExpandedFrameUsesSavedReadableWidth() {
        let expanded = OverlayWindowLayout.expandedFrame(
            from: barFrame(), within: visible, width: 1_080, height: 580
        )
        XCTAssertEqual(expanded.width, 1_080)
    }
}
