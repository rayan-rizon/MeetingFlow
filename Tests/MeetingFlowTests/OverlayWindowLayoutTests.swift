import AppKit
import XCTest
@testable import MeetingFlow

/// Regression coverage for the single unified overlay contract. Collapsing the
/// transcript must shrink the real native panel, not leave a tall click surface.
final class OverlayWindowLayoutTests: XCTestCase {
    func testScreenInsightDefaultPreservesLiveAnswerSpace() {
        XCTAssertEqual(CodePanelResizeBehavior.defaultHeight, 340)
        XCTAssertLessThan(
            OverlayWindowLayout.codeLoadingHeight,
            OverlayWindowLayout.codeOnlyHeight(contentHeight: Double(CodePanelResizeBehavior.defaultHeight))
        )
        XCTAssertLessThan(OverlayWindowLayout.codeLoadingWithTranscriptHeight, OverlayWindowLayout.codeExpandedHeight)
        XCTAssertEqual(OverlayWindowLayout.codeOnlyHeight(contentHeight: 340), 520)
        XCTAssertEqual(OverlayWindowLayout.codeOnlyHeight(contentHeight: 0), 520)
    }

    func testThePanelFitsItsContentInsteadOfAFixedHeight() {
        // A short reading is a compact card; a long solution gets all the room
        // it needs, past the old 700 cap, for the window to grow into.
        XCTAssertEqual(CodePanelResizeBehavior.fitted(60), CodePanelResizeBehavior.minimumFitHeight)
        XCTAssertEqual(CodePanelResizeBehavior.fitted(612.4), 613)
        XCTAssertGreaterThan(CodePanelResizeBehavior.fitted(820), CodePanelResizeBehavior.maximumHeight)
    }

    func testTheWindowGrowsToHostALongSolution() {
        // No transcript: the body plus the toolbar and header around it.
        XCTAssertEqual(OverlayWindowLayout.codeOnlyHeight(contentHeight: 600), 780)
        XCTAssertEqual(OverlayWindowLayout.codeOnlyHeight(contentHeight: 100), 330,
                       "a tiny reading still gets the compact minimum, not less")
        // With a transcript the conversation keeps its room, and only a body
        // that needs more than that grows the window.
        XCTAssertEqual(OverlayWindowLayout.codeWithTranscriptHeight(contentHeight: 400), OverlayWindowLayout.codeExpandedHeight)
        XCTAssertEqual(OverlayWindowLayout.codeWithTranscriptHeight(contentHeight: 700), 1_040)
    }

    func testScreenInsightResizeTracksEveryDragPointAndClampsAtReadableBounds() {
        XCTAssertEqual(
            CodePanelResizeBehavior.height(startHeight: 420, verticalTranslation: 60),
            360
        )
        XCTAssertEqual(
            CodePanelResizeBehavior.height(startHeight: 420, verticalTranslation: -80),
            500
        )
        XCTAssertEqual(
            CodePanelResizeBehavior.height(startHeight: 220, verticalTranslation: 100),
            CodePanelResizeBehavior.minimumHeight
        )
        XCTAssertEqual(
            CodePanelResizeBehavior.height(startHeight: 680, verticalTranslation: -100),
            CodePanelResizeBehavior.maximumHeight
        )
    }

    func testContentGrowthAfterManualResizeIsRelativeAndBounded() {
        XCTAssertEqual(OverlayWindowLayout.growingHeight(baselinePanel: 300, baselineContent: 500, content: 580), 380)
        XCTAssertEqual(OverlayWindowLayout.growingHeight(baselinePanel: 300, baselineContent: 500, content: 480), 300)
        XCTAssertEqual(OverlayWindowLayout.growingHeight(baselinePanel: 300, baselineContent: 500, content: 2500), 1000)
        XCTAssertEqual(OverlayWindowLayout.growingHeight(baselinePanel: 400, baselineContent: 580, content: 600), 420)
    }

    func testTranscriptOnlyAutomaticGrowthStopsBeforeTakingTheWholeScreen() {
        XCTAssertLessThan(OverlayWindowLayout.transcriptOnlyHeight, OverlayWindowLayout.defaultHeight)
        XCTAssertEqual(
            OverlayWindowLayout.boundedAutomaticHeight(900, hasResponse: false, hasScreenInsight: false),
            OverlayWindowLayout.transcriptOnlyMaximumHeight
        )
        XCTAssertEqual(
            OverlayWindowLayout.boundedAutomaticHeight(900, hasResponse: true, hasScreenInsight: false),
            900
        )
    }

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

    func testGenerationStartRevealsWorkingStateOnlyDuringAMeeting() {
        XCTAssertFalse(
            OverlayWindowInteraction.shouldRevealTranscriptForGenerationStart(isMeetingActive: false)
        )
        XCTAssertTrue(
            OverlayWindowInteraction.shouldRevealTranscriptForGenerationStart(isMeetingActive: true)
        )
    }

    func testTranscriptActivityRevealsTheSurfaceOnlyForLiveMeetingContent() {
        XCTAssertFalse(
            OverlayWindowInteraction.shouldRevealTranscriptForTranscriptActivity(
                isMeetingActive: false,
                hasTranscriptContent: true
            )
        )
        XCTAssertFalse(
            OverlayWindowInteraction.shouldRevealTranscriptForTranscriptActivity(
                isMeetingActive: true,
                hasTranscriptContent: false
            )
        )
        XCTAssertTrue(
            OverlayWindowInteraction.shouldRevealTranscriptForTranscriptActivity(
                isMeetingActive: true,
                hasTranscriptContent: true
            )
        )
    }

    func testMinimumWidthSupportsCompactToolbar() {
        // The standard width is also the minimum (see testStandardWidthKeepsFullToolbarLabels).
        XCTAssertLessThanOrEqual(OverlayWindowLayout.minWidth, OverlayWindowLayout.defaultWidth)
        XCTAssertGreaterThanOrEqual(OverlayWindowLayout.minWidth, 560)
    }

    func testCollapsedPanelResizesWithinItsRangeAndKeepsItsAuthoredHeight() {
        let resized = OverlayWindowLayout.constrainedCollapsedSize(
            NSSize(width: 960, height: 400),
            isMinimized: false,
            banner: .none,
            within: visible
        )
        XCTAssertEqual(resized.width, 960)
        XCTAssertEqual(resized.height, OverlayWindowLayout.barHeight)

        let clipped = OverlayWindowLayout.constrainedCollapsedSize(
            NSSize(width: 500, height: 1),
            isMinimized: false,
            banner: .full,
            within: visible
        )
        XCTAssertEqual(clipped.width, OverlayWindowLayout.minWidth)
        XCTAssertEqual(
            clipped.height,
            OverlayWindowLayout.barHeight + OverlayWindowLayout.bannerHeight
        )
    }

    func testMinimizedPanelRemainsAnExactPillDuringResize() {
        XCTAssertEqual(
            OverlayWindowLayout.constrainedCollapsedSize(
                NSSize(width: 700, height: 700),
                isMinimized: true,
                banner: .none,
                within: visible
            ),
            NSSize(
                width: OverlayWindowLayout.minimizedWidth,
                height: OverlayWindowLayout.minimizedBarHeight
            )
        )
    }

    func testCollapsedPanelCannotBeResizedIntoClippedControls() {
        XCTAssertEqual(
            OverlayWindowLayout.collapsedSize(isMinimized: false, banner: .none),
            NSSize(width: OverlayWindowLayout.defaultWidth, height: OverlayWindowLayout.barHeight)
        )
        XCTAssertEqual(
            OverlayWindowLayout.collapsedSize(isMinimized: false, banner: .full),
            NSSize(
                width: OverlayWindowLayout.defaultWidth,
                height: OverlayWindowLayout.barHeight + OverlayWindowLayout.bannerHeight
            )
        )
        XCTAssertEqual(
            OverlayWindowLayout.collapsedSize(isMinimized: true, banner: .none),
            NSSize(width: OverlayWindowLayout.minimizedWidth, height: OverlayWindowLayout.minimizedBarHeight)
        )
    }

    func testNativeAndSwiftUIChromeUseTheSameRoundedCornerContract() {
        XCTAssertEqual(
            OverlayWindowLayout.cornerRadius(transcriptVisible: false, isMinimized: false),
            OverlayWindowLayout.barHeight / 2
        )
        XCTAssertEqual(
            OverlayWindowLayout.cornerRadius(transcriptVisible: true, isMinimized: false),
            18,
            "one surface: the panel is 18pt, not 28"
        )
        XCTAssertEqual(
            OverlayWindowLayout.cornerRadius(transcriptVisible: true, isMinimized: true),
            OverlayWindowLayout.minimizedBarHeight / 2
        )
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
            barHeight: OverlayWindowLayout.collapsedHeight(isMinimized: false, banner: .full)
        )
        XCTAssertEqual(withBanner.maxY, bare.maxY)
        XCTAssertEqual(withBanner.height, OverlayWindowLayout.barHeight + OverlayWindowLayout.bannerHeight)
    }

    func testBarMovementIsClampedToVisibleDesktop() {
        let outside = NSRect(x: -900, y: 2_000, width: 900, height: 56)
        let adjusted = OverlayWindowLayout.constrainedBarFrame(outside, within: visible)
        XCTAssertGreaterThanOrEqual(adjusted.minX, visible.minX + OverlayWindowLayout.screenMargin)
        XCTAssertLessThanOrEqual(adjusted.maxX, visible.maxX - OverlayWindowLayout.screenMargin)
        XCTAssertGreaterThanOrEqual(adjusted.minY, visible.minY + OverlayWindowLayout.screenMargin)
        XCTAssertLessThanOrEqual(adjusted.maxY, visible.maxY - OverlayWindowLayout.screenMargin)
    }

    func testConstrainedDisplayKeepsNativeEdgesVisibleOnEverySide() {
        // Keep this display narrower than the toolbar so the fixture exercises
        // screen-edge clamping even when the default toolbar width changes.
        let displayWidth = OverlayWindowLayout.minWidth - 100
        let compactDisplay = NSRect(x: -displayWidth, y: 80, width: displayWidth, height: 640)
        let bar = OverlayWindowLayout.initialBarFrame(
            within: compactDisplay,
            width: OverlayWindowLayout.defaultWidth,
            height: OverlayWindowLayout.barHeight
        )
        let expanded = OverlayWindowLayout.expandedFrame(
            from: bar,
            within: compactDisplay,
            height: OverlayWindowLayout.codeExpandedHeight
        )

        for frame in [bar, expanded] {
            XCTAssertGreaterThanOrEqual(frame.minX, compactDisplay.minX + OverlayWindowLayout.screenMargin)
            XCTAssertLessThanOrEqual(frame.maxX, compactDisplay.maxX - OverlayWindowLayout.screenMargin)
            XCTAssertGreaterThanOrEqual(frame.minY, compactDisplay.minY + OverlayWindowLayout.screenMargin)
            XCTAssertLessThanOrEqual(frame.maxY, compactDisplay.maxY - OverlayWindowLayout.screenMargin)
        }
        XCTAssertEqual(expanded.width, compactDisplay.width - OverlayWindowLayout.screenMargin * 2)
        XCTAssertEqual(expanded.height, OverlayWindowLayout.maximumHeight(within: compactDisplay))
    }

    func testSavedWidthRejectsClippingValues() {
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 0), OverlayWindowLayout.defaultWidth)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 320), OverlayWindowLayout.defaultWidth)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 1_000), 1_000)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 1_080), OverlayWindowLayout.defaultWidth)
        XCTAssertEqual(OverlayWindowLayout.preferredWidth(saved: 9_999), OverlayWindowLayout.defaultWidth)
    }

    @MainActor
    func testPresentationStateIsTheSingleVisibilitySource() {
        let state = OverlayPresentationState.shared
        state.setTranscriptVisible(false)
        XCTAssertFalse(state.isTranscriptVisible)
        state.setTranscriptVisible(true)
        XCTAssertTrue(state.isTranscriptVisible)
        state.setTranscriptVisible(false)
    }

    @MainActor
    private func clearBannerState() {
        // Other suites exercise these shared services. This fixture measures
        // the toolbar alone; a retained warning adds the banner's 64pt height.
        STTService.shared.errorMessage = nil
        STTService.shared.warningMessage = nil
        ResponseManager.shared.dismissError()
        SystemAudioStatus.shared.setIdle()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    }

    /// The snapshot tests assert the Standard width; an unset preset resolves to
    /// Compact on a low-density screen, so pin the choice for the test.
    private func pinStandardPreset() {
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: OverlaySizePreset.storageKey)
        defaults.set(OverlaySizePreset.standard.rawValue, forKey: OverlaySizePreset.storageKey)
        addTeardownBlock {
            if let saved { UserDefaults.standard.set(saved, forKey: OverlaySizePreset.storageKey) }
            else { UserDefaults.standard.removeObject(forKey: OverlaySizePreset.storageKey) }
        }
    }

    @MainActor
    func testInstallingSwiftUIHostRetainsTheRealCollapsedPanelFrame() {
        pinStandardPreset()
        clearBannerState()
        // The bar alone is sized to its content, not the overlay's width:
        // at 880pt it left a wide empty gap in the middle of the bar.
        OverlayPresentationState.shared.setTranscriptVisible(false)
        UnifiedWindowController.shared.setup()
        guard let snapshot = UnifiedWindowController.shared.runtimeSnapshot else {
            return XCTFail("Expected unified native overlay panel")
        }
        // Classic hugs its buttons (2026-12-06): never wider than the overlay, never a stub.
        XCTAssertLessThan(snapshot.frame.width, OverlayWindowLayout.idleBarOnlyWidth)
        XCTAssertGreaterThanOrEqual(snapshot.frame.width, OverlayWindowLayout.classicBarMinWidth)
        XCTAssertEqual(snapshot.frame.height, OverlayWindowLayout.barHeight)
        XCTAssertFalse(snapshot.transcriptVisible)
        // The bar alone has a fixed height: no resize edges or cursors.
        XCTAssertFalse(snapshot.isResizable)
    }

    @MainActor
    func testShowingAndHidingTranscriptSettlesTheSinglePanelFrame() {
        pinStandardPreset()
        clearBannerState()
        let controller = UnifiedWindowController.shared
        controller.setup()
        controller.showTranscript()
        settleFrameAnimation()
        guard let shown = controller.runtimeSnapshot else {
            return XCTFail("Expected runtime overlay state")
        }
        XCTAssertTrue(shown.transcriptVisible)
        XCTAssertGreaterThan(shown.frame.height, OverlayWindowLayout.barHeight)
        // One column (the transcript folded to a ticker) is the bar's width;
        // two columns take the standard width or more.
        if UserDefaults.standard.string(forKey: "overlayTranscriptMode") == "column" {
            XCTAssertGreaterThanOrEqual(shown.frame.width, OverlayWindowLayout.minWidth)
            XCTAssertLessThanOrEqual(shown.frame.width, OverlayWindowLayout.maxWidth)
        } else {
            XCTAssertEqual(shown.frame.width, OverlayWindowLayout.singleColumnWidth)
        }

        controller.toggleTranscript()
        settleFrameAnimation()
        guard let hidden = controller.runtimeSnapshot else {
            return XCTFail("Expected collapsed runtime overlay state")
        }
        XCTAssertFalse(hidden.transcriptVisible)
        XCTAssertEqual(hidden.frame.height, OverlayWindowLayout.barHeight)
        // Collapsing narrows the Classic panel to the bar's own buttons (2026-12-06, both layouts' widths).
        XCTAssertLessThan(hidden.frame.width, OverlayWindowLayout.idleBarOnlyWidth)
        XCTAssertGreaterThanOrEqual(hidden.frame.width, OverlayWindowLayout.classicBarMinWidth)
        XCTAssertLessThanOrEqual(hidden.frame.width, shown.frame.width)
        XCTAssertFalse(hidden.ignoresMouseEvents)
    }

    @MainActor
    func testBarOnlyWidthLeavesRoomForTheFullToolbarContent() {
        // The default bar retains its full labels at the standard width.
        XCTAssertEqual(OverlayWindowLayout.barOnlyWidth, OverlayWindowLayout.defaultWidth)
        XCTAssertGreaterThanOrEqual(OverlayWindowLayout.barOnlyWidth, OverlayWindowLayout.minWidth)
        XCTAssertGreaterThan(OverlayWindowLayout.barOnlyWidth, OverlayWindowLayout.minimizedWidth * 4)
    }

    @MainActor
    func testCaptureExpandsBeyondSavedCompactHeightAndProtectsResize() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "overlayHeight")
        let capture = ScreenCaptureViewModel.shared
        let wasVisible = capture.showCodePanel
        let controller = UnifiedWindowController.shared
        defer {
            capture.showCodePanel = wasVisible
            if let saved { defaults.set(saved, forKey: "overlayHeight") }
            else { defaults.removeObject(forKey: "overlayHeight") }
            if controller.runtimeSnapshot?.transcriptVisible == true { controller.toggleTranscript() }
            settleFrameAnimation()
        }
        controller.setup()
        settleFrameAnimation()
        defaults.set(300, forKey: "overlayHeight")
        capture.showCodePanel = true
        settleFrameAnimation()
        guard let snapshot = controller.runtimeSnapshot, let window = controller.window else {
            return XCTFail("Expected capture panel")
        }
        XCTAssertGreaterThan(snapshot.frame.height, 300)
        XCTAssertGreaterThanOrEqual(controller.windowWillResize(window, to: NSSize(width: 900, height: 260)).height, 360)
        XCTAssertEqual(defaults.double(forKey: "overlayHeight"), 300, "Automatic growth must preserve the manual preference")
    }

    func testSavedHeightRejectsClippingValues() {
        XCTAssertEqual(OverlayWindowLayout.preferredHeight(saved: 0, fallback: 580), 580)
        XCTAssertEqual(OverlayWindowLayout.preferredHeight(saved: 720, fallback: 580), 720)
        XCTAssertEqual(OverlayWindowLayout.preferredHeight(saved: 9_999, fallback: 580), 580)
    }

    func testExpandedResizeNeverUndercutsTheControlBarAndOverlayBody() {
        let clamped = OverlayWindowLayout.constrainedExpandedSize(
            NSSize(width: OverlayWindowLayout.minWidth - 100, height: 120),
            within: visible
        )
        XCTAssertEqual(clamped.width, OverlayWindowLayout.minWidth)
        XCTAssertEqual(clamped.height, OverlayWindowLayout.minHeight)
        XCTAssertGreaterThan(
            clamped.height,
            OverlayWindowLayout.barHeight + 200,
            "The panel must have room for both the control bar and OverlayView's minimum body"
        )
    }

    /// A little larger than the standard is allowed, never more.
    func testExpandedFrameAllowsALittleLargerThanStandard() {
        let expanded = OverlayWindowLayout.expandedFrame(
            from: barFrame(), within: visible, width: 1_080, height: 580
        )
        XCTAssertEqual(expanded.width, OverlayWindowLayout.maxWidth)
        XCTAssertEqual(OverlayWindowLayout.maxWidth, 1_040)
    }

    func testLivePillIsWideEnoughForTimerStopAndExpand() {
        // logo 28 + dot 6 + "1:23:45" ~58 + pause 28 + stop 28 + expand 28 + 5×4 spacing + 8 padding
        XCTAssertGreaterThanOrEqual(OverlayWindowLayout.minimizedWidth(isLive: true), 205)
        XCTAssertEqual(OverlayWindowLayout.minimizedWidth(isLive: false), OverlayWindowLayout.minimizedWidth)
        XCTAssertEqual(
            OverlayWindowLayout.constrainedCollapsedSize(
                NSSize(width: 700, height: 700),
                isMinimized: true,
                banner: .none,
                isLive: true,
                within: visible
            ).width,
            OverlayWindowLayout.minimizedLiveWidth
        )
    }

    func testMaximumHeightIsAShareOfTheScreen() {
        let laptop = NSRect(x: 0, y: 0, width: 1_512, height: 945)
        XCTAssertEqual(OverlayWindowLayout.maximumHeight(within: laptop), 850)
        let monitor = NSRect(x: 0, y: 0, width: 2_560, height: 1_415)
        XCTAssertEqual(OverlayWindowLayout.maximumHeight(within: monitor), OverlayWindowLayout.maxHeight)
        let expanded = OverlayWindowLayout.expandedFrame(
            from: NSRect(x: 200, y: 900, width: 1_040, height: 44), within: laptop, height: 2_000
        )
        XCTAssertEqual(expanded.height, 850)
    }
}

extension OverlayWindowLayoutTests {
    /// One standard width: the bar shows full labels at the overlay's
    /// smallest width, so hiding or showing the transcript never flips them.
    func testStandardWidthKeepsFullToolbarLabels() {
        XCTAssertEqual(OverlayWindowLayout.defaultWidth, OverlayWindowLayout.minWidth)
        XCTAssertTrue(ControlBarDensity(width: OverlayWindowLayout.minWidth).showsActionLabels)
        XCTAssertTrue(ControlBarDensity(width: OverlayWindowLayout.minWidth).showsProfileName)
    }

    // MARK: - Width presets, height and radius (2026-11-12)

    func testWidthPresetsAreSixHundredSixHundredFortyAndSevenSixty() {
        XCTAssertEqual(OverlaySizePreset.standard.width, 640)
        XCTAssertEqual(OverlaySizePreset.wide.width, 760)
        XCTAssertEqual(OverlaySizePreset.allCases.map(\.rawValue), ["standard", "wide"])
    }

    func testBarAloneAndSingleColumnShareTheStandardWidthSoButtonsNeverMove() {
        XCTAssertEqual(OverlayWindowLayout.singleColumnWidth, OverlayWindowLayout.standardWidth)
        XCTAssertEqual(OverlayWindowLayout.idleBarOnlyWidth, OverlayWindowLayout.singleColumnWidth)
        XCTAssertEqual(OverlayWindowLayout.liveBarOnlyWidth, OverlayWindowLayout.singleColumnWidth)
    }

    func testUnsetOrRetiredPresetIsStandard() {
        XCTAssertEqual(OverlaySizePreset.resolve(stored: nil, backingScaleFactor: 1), .standard)
        XCTAssertEqual(OverlaySizePreset.resolve(stored: "", backingScaleFactor: 2), .standard)
        // The retired Compact choice falls back to Standard.
        XCTAssertEqual(OverlaySizePreset.resolve(stored: "compact", backingScaleFactor: 2), .standard)
        XCTAssertEqual(OverlaySizePreset.resolve(stored: "wide", backingScaleFactor: 1), .wide)
    }

    func testBarAloneKeepsThePresetWidthInsteadOfClampingToTheTwoColumnMinimum() {
        let fixed = OverlayWindowLayout.constrainedCollapsedSize(
            NSSize(width: 500, height: 1), isMinimized: false, banner: .none,
            within: visible, fixedWidth: OverlayWindowLayout.compactWidth
        )
        XCTAssertEqual(fixed.width, 600)
        XCTAssertEqual(fixed.height, OverlayWindowLayout.barHeight)
        let expanded = OverlayWindowLayout.expandedFrame(
            from: NSRect(x: 420, y: 856, width: 600, height: OverlayWindowLayout.barHeight),
            within: visible, width: 600, height: 300, minimumWidth: 600
        )
        XCTAssertEqual(expanded.width, 600)
    }

    func testBarHeightIsThirtyFourTheRefinedBarFortyAndTheMinimizedPillThirtySix() {
        XCTAssertEqual(OverlayWindowLayout.barHeight, 34)
        XCTAssertEqual(OverlayWindowLayout.barHeight, OverlayWindowLayout.refinedPillHeight)
        XCTAssertEqual(OverlayWindowLayout.refinedBarHeight, 40)
        XCTAssertEqual(OverlayWindowLayout.minimizedBarHeight, 36)
    }

    func testHeightFollowsContentWithATwoHundredTwentyFloor() {
        XCTAssertEqual(OverlayWindowLayout.transcriptOnlyHeight, 220)
        XCTAssertLessThanOrEqual(OverlayWindowLayout.idleHeight, 240)
        // Half the screen, never more than 520.
        let tall = NSRect(x: 0, y: 0, width: 2_560, height: 1_440)
        XCTAssertEqual(OverlayWindowLayout.compactMaximumHeight(within: tall), 520)
        let laptop = NSRect(x: 0, y: 0, width: 1_440, height: 900)
        XCTAssertEqual(OverlayWindowLayout.compactMaximumHeight(within: laptop), 450)
        XCTAssertGreaterThan(OverlayWindowLayout.maximumHeight(within: laptop), 450,
                             "a long answer may still use the full cap")
    }

    func testClassicBarHugWidthMatchesWindows() {
        // Same numbers as Windows OverlayLayoutPolicy.ClassicBarHugWidth.
        XCTAssertEqual(OverlayWindowLayout.classicBarHugWidth(need: 687, overlayWidth: 880), 691)
        XCTAssertEqual(OverlayWindowLayout.classicBarHugWidth(need: 950, overlayWidth: 880), 880)
        XCTAssertEqual(OverlayWindowLayout.classicBarHugWidth(need: 120, overlayWidth: 880), 360)
    }
}
