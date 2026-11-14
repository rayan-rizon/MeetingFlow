import AppKit
import SwiftUI
import Carbon.HIToolbox
import Combine

/// The collapsed overlay is fixed to its visible control bar. Its expanded
/// transcript surface supports bounded native resizing and remembers the choice.
enum OverlayWindowInteraction {
    static let allowsNativeResize = true
    /// Dragging is supplied by the deliberately empty AppKit bridge embedded
    /// in the SwiftUI control bar. AppKit must not pre-empt a control click.
    static let usesExplicitAppKitDragLane = true
    static let interceptsControlMouseEvents = false

    /// A response that finishes after Stop Meeting is historical work, not a
    /// request to show a live transcript surface again.
    static func shouldRevealTranscriptForResponseCompletion(isMeetingActive: Bool) -> Bool {
        isMeetingActive
    }

    static func shouldRevealTranscriptForGenerationStart(isMeetingActive: Bool) -> Bool {
        isMeetingActive
    }

    /// The first real transcript content should reveal the surface that renders
    /// it. Do not reopen a panel after the meeting has ended.
    static func shouldRevealTranscriptForTranscriptActivity(
        isMeetingActive: Bool,
        hasTranscriptContent: Bool
    ) -> Bool {
        isMeetingActive && hasTranscriptContent
    }
}

/// SwiftUI renders this state; the window controller synchronously applies the
/// corresponding native frame. There is no mirrored view-local visibility flag.
@MainActor
final class OverlayPresentationState: ObservableObject {
    static let shared = OverlayPresentationState()

    @Published private(set) var isTranscriptVisible = false
    /// While the panel resizes, the window covers both the old and the new
    /// frame and this is the visible surface inside it (top-left origin).
    /// nil means the surface fills the window.
    @Published private(set) var surfaceRect: CGRect?

    private init() {}

    func setSurfaceRect(_ rect: CGRect?) {
        guard surfaceRect != rect else { return }
        surfaceRect = rect
    }

    func setTranscriptVisible(_ visible: Bool) {
        guard isTranscriptVisible != visible else { return }
        isTranscriptVisible = visible
    }
}

struct OverlayWindowRuntimeSnapshot {
    let frame: NSRect
    let isVisible: Bool
    let ignoresMouseEvents: Bool
    let isResizable: Bool
    let transcriptVisible: Bool
}

public final class UnifiedWindowController: NSWindowController, NSWindowDelegate {
    public static let shared = UnifiedWindowController()

    private var panel: UnifiedPanel?
    private let presentation = OverlayPresentationState.shared
    private var collapsedBarFrame: NSRect?
    private var isApplyingFrame = false
    private var frameAnimationGeneration = 0
    /// The frame an in-flight resize is heading to; nil when settled.
    private var surfaceTarget: NSRect?
    private var isBannerVisible = false
    private var isCodePanelVisible = false
    private var interactionEnabled = true
    /// Latest overflow reported by each scrolling column.
    private var columnOverflow: [OverlayColumn: CGFloat] = [:]
    private let overflowChanged = PassthroughSubject<Void, Never>()
    private var automaticHeight: CGFloat = 0
    /// The tallest the newest transcript lines have needed this meeting. The
    /// transcript only ever grows the panel: line lengths vary, and following
    /// them down as well bounced the window on every new line.
    private var transcriptPeakNeed: CGFloat = 0
    private var hadTranscriptContent = false
    /// Resets the automatic height once the conversation has stayed empty.
    private var contentClearTask: Task<Void, Never>?

    private var hotKeyRef1: EventHotKeyRef?
    /// The rebindable always-on shortcuts (read the screen, start/stop, …),
    /// re-registered whenever the user changes a key.
    private var alwaysOnHotKeyRefs: [EventHotKeyRef] = []
    /// ⌥⌘T, held only while the capture panel is open.
    private var capturePanelHotKeyRefs: [EventHotKeyRef] = []
    /// Capture, recapture, click-through and move: held while Meeting Flow is
    /// on screen or a meeting runs (see `wantsOnScreenHotkeys`).
    private var onScreenHotKeyRefs: [EventHotKeyRef] = []
    /// ⌥⌘J / ⌥⌘K: the answer in a meeting, the capture panel while it is open.
    private var scrollHotKeyRefs: [EventHotKeyRef] = []
    /// Esc, held only while an answer is being written.
    private var stopAnswerHotKeyRef: EventHotKeyRef?
    /// Refine, answer-browse and note shortcuts; only while a meeting runs.
    private var meetingHotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private var cancellables = Set<AnyCancellable>()
    /// Minimizing collapses the whole overlay to the pill. This remembers that
    /// the transcript should come back on expand — including when an answer
    /// arrived while minimized, which the pill signals with its orange dot.
    private var transcriptHiddenByMinimize = false

    private var isBarMinimized: Bool {
        UserDefaults.standard.bool(forKey: "isControlBarMinimized")
    }

    private init() {
        super.init(window: nil)
        subscribeToEvents()
        subscribeToSettings()
        subscribeToTranscriptRequests()
        subscribeToCodePanelToggle()
        subscribeToMinimize()
        subscribeToMeetingActivity()
        subscribeToPanelWidthSetting()
        subscribeToOverlayPresetSettings()
        subscribeToBannerVisibility()
        subscribeToReportPresentation()
        subscribeToContentSizeChanges()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private final class UnifiedPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }

        /// The floating control bar stays off screen until setup is finished. Setup
        /// has its own window and previews the bar itself; many paths (activation,
        /// transcript requests, shortcuts) order this panel front, so the rule lives
        /// here rather than at each caller.
        private var setupFinished: Bool { UserDefaults.standard.bool(forKey: "onboardingComplete") }

        override func orderFront(_ sender: Any?) {
            guard setupFinished else { return }
            super.orderFront(sender)
        }

        override func orderFrontRegardless() {
            guard setupFinished else { return }
            super.orderFrontRegardless()
        }

        override func makeKeyAndOrderFront(_ sender: Any?) {
            guard setupFinished else { return }
            super.makeKeyAndOrderFront(sender)
        }
    }

    public func setup() {
        guard panel == nil else {
            show()
            return
        }

        let initialFrame = calculateInitialBarFrame()
        let hosting = NSHostingController(rootView: OverlayRootView())
        hosting.sizingOptions = []

        let panel = UnifiedPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel, .utilityWindow, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = hosting
        // NSHostingController can report 0×0 while its first SwiftUI render is
        // pending. Reapply the intended frame after installing it.
        panel.setFrame(initialFrame, display: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        panel.preservesContentDuringLiveResize = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.delegate = self
        panel.appearance = OverlayAppearance.current().nsAppearance
        applyPanelCornerMask(to: hosting.view)

        self.panel = panel
        self.window = panel
        self.collapsedBarFrame = initialFrame
        lockPanelSize(to: initialFrame.size)
        updateFromUserDefaults()
        setupGlobalHotkey()
        logWindowState("setup")
    }

    /// The user hid the whole app (menu bar › Hide Meeting Flow, ⌥⌘O). The bar
    /// and transcript stay off screen — meeting capture keeps running — until
    /// they show it again; automatic reveals such as an arriving answer wait.
    private(set) var isHiddenByUser = false {
        didSet { if oldValue != isHiddenByUser { refreshOnScreenHotkeys() } }
    }

    func setHiddenByUser(_ hidden: Bool) {
        guard isHiddenByUser != hidden else { return }
        isHiddenByUser = hidden
        guard let panel else { return }
        if hidden {
            panel.orderOut(nil)
            logWindowState("hidden-by-user")
        } else if interactionEnabled {
            show()
        }
    }

    /// Opening Settings by any route counts as showing the app again; the
    /// overlay itself stays off while Settings is up.
    func clearHiddenByUser() {
        guard isHiddenByUser else { return }
        isHiddenByUser = false
        StatusBarController.shared.updateAppVisibility(isHidden: false)
    }

    public func show() {
        guard let panel, !isHiddenByUser else { return }
        guard UserDefaults.standard.bool(forKey: "onboardingComplete") else { return }
        interactionEnabled = true
        reconcilePanelFrame()
        applyMouseTransparency()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.interactionEnabled, let panel = self.panel else { return }
            self.reconcilePanelFrame()
            panel.makeKeyAndOrderFront(nil)
            panel.orderFrontRegardless()
        }
        logWindowState("show")
    }

    /// `animated: false` is the global-hotkey path: the overlay appears and
    /// disappears at once, with no frame or content animation. Mouse clicks
    /// keep the 0.28s animation.
    public func toggleTranscript(animated: Bool = true) {
        // An explicit toggle is also the way back from a hidden app.
        if isHiddenByUser {
            (NSApp.delegate as? AppDelegate)?.toggleAppVisibility()
            return
        }
        // The transcript hotkey is also the way back from a minimized pill.
        if isBarMinimized {
            transcriptHiddenByMinimize = true
            setBarMinimized(false)
            return
        }
        setTranscriptVisible(!presentation.isTranscriptVisible, animated: animated)
    }

    private func setBarMinimized(_ minimized: Bool) {
        UserDefaults.standard.set(minimized, forKey: "isControlBarMinimized")
        NotificationCenter.default.post(name: .controlBarMinimized, object: minimized)
    }

    public func showTranscript() {
        setTranscriptVisible(true)
    }

    public func activateForSearch() {
        guard let panel, !isHiddenByUser else { return }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func setInteractionEnabled(_ enabled: Bool) {
        interactionEnabled = enabled
        guard let panel else { return }
        if enabled {
            show()
        } else {
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            logWindowState("interaction-disabled")
        }
    }

    /// Whether the user has turned on click-through, letting the pointer reach
    /// whatever sits under the overlay instead of the overlay itself.
    private var isClickThroughEnabled: Bool {
        UserDefaults.standard.bool(forKey: "isClickThrough")
    }

    /// Sets `ignoresMouseEvents` from the current state. Click-through makes the
    /// pointer pass through, but only while the overlay is meant to be
    /// interactive at all — when interaction is disabled the window already
    /// ignores the mouse and stays that way.
    private func applyMouseTransparency() {
        guard let panel else { return }
        panel.ignoresMouseEvents = interactionEnabled ? isClickThroughEnabled : true
    }

    /// Flips click-through and re-applies it live. Bound to a global hotkey so
    /// it can be turned back off even while the overlay is ignoring the pointer.
    public func toggleClickThrough() {
        let next = !isClickThroughEnabled
        UserDefaults.standard.set(next, forKey: "isClickThrough")
        applyMouseTransparency()
        logWindowState(next ? "click-through-on" : "click-through-off")
    }

    var runtimeSnapshot: OverlayWindowRuntimeSnapshot? {
        guard let panel else { return nil }
        return OverlayWindowRuntimeSnapshot(
            frame: visiblePanelFrame ?? panel.frame,
            isVisible: panel.isVisible,
            ignoresMouseEvents: panel.ignoresMouseEvents,
            isResizable: panel.styleMask.contains(.resizable),
            transcriptVisible: presentation.isTranscriptVisible
        )
    }

    // MARK: - Frame ownership

    // Native mouse dispatch intentionally remains untouched. A tiny AppKit
    // bridge is mounted only in ControlBarView's unoccupied centre lane, so
    // buttons, popovers, text fields, and scroll views retain their normal path.

    public func windowDidMove(_ notification: Notification) {
        guard notification.object as? NSPanel === panel, !isApplyingFrame, let panel else { return }
        collapsedBarFrame = OverlayWindowLayout.collapsedFrame(
            from: panel.frame,
            barHeight: currentBarHeight,
            barWidth: currentBarWidth,
            within: activeVisibleFrame(for: panel)
        )
        logWindowState("user-moved")
    }

    /// Clamp before AppKit lays the SwiftUI hierarchy out at the proposed size.
    /// Correcting in `windowDidResize` was one layout pass too late: when the
    /// user dragged the overlay shorter than its content, the transcript could
    /// momentarily paint underneath the control bar.
    public func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard sender === panel, let panel else {
            return frameSize
        }
        guard presentation.isTranscriptVisible else {
            return OverlayWindowLayout.constrainedCollapsedSize(
                frameSize,
                isMinimized: UserDefaults.standard.bool(forKey: "isControlBarMinimized"),
                hasBanner: bannerMayBeVisible,
                isLive: STTService.shared.isListening,
                within: activeVisibleFrame(for: panel),
                fixedWidth: expandedFixedWidth
            )
        }
        return OverlayWindowLayout.constrainedExpandedSize(
            NSSize(width: frameSize.width, height: max(frameSize.height, minimumExpandedHeight)),
            within: activeVisibleFrame(for: panel),
            fixedWidth: expandedFixedWidth
        )
    }

    public func windowDidResize(_ notification: Notification) {
        guard notification.object as? NSPanel === panel,
              !isApplyingFrame,
              let panel, panel.inLiveResize, NSEvent.pressedMouseButtons & 1 != 0 else { return }

        let visibleFrame = activeVisibleFrame(for: panel)
        if !presentation.isTranscriptVisible {
            let size = OverlayWindowLayout.constrainedCollapsedSize(
                panel.frame.size,
                isMinimized: UserDefaults.standard.bool(forKey: "isControlBarMinimized"),
                hasBanner: bannerMayBeVisible,
                isLive: STTService.shared.isListening,
                within: visibleFrame,
                fixedWidth: expandedFixedWidth
            )
            let fitted = OverlayWindowLayout.collapsedFrame(
                from: panel.frame,
                barHeight: size.height,
                barWidth: size.width,
                within: visibleFrame
            )
            if fitted != panel.frame {
                isApplyingFrame = true
                panel.setFrame(fitted, display: true)
                isApplyingFrame = false
            }
            if !UserDefaults.standard.bool(forKey: "isControlBarMinimized"), !usesSingleColumn {
                UserDefaults.standard.set(fitted.width, forKey: "overlayWidth")
            } else if !UserDefaults.standard.bool(forKey: "isControlBarMinimized"),
                      OverlayWindowLayout.refinedSingleColumnMinWidth != nil {
                UserDefaults.standard.set(fitted.width, forKey: "overlaySingleWidth")
            }
            collapsedBarFrame = fitted
            applyPanelSizeConstraints(for: fitted)
            logWindowState("user-resized-collapsed")
            return
        }

        let fitted = OverlayWindowLayout.constrainedExpandedFrame(panel.frame, within: visibleFrame, fixedWidth: expandedFixedWidth)
        if fitted != panel.frame {
            isApplyingFrame = true
            panel.setFrame(fitted, display: true)
            isApplyingFrame = false
        }
        // A one-column overlay has a fixed width; only the two-column width is the user's.
        if !usesSingleColumn { UserDefaults.standard.set(fitted.width, forKey: "overlayWidth") }
        else if OverlayWindowLayout.refinedSingleColumnMinWidth != nil {
            UserDefaults.standard.set(fitted.width, forKey: "overlaySingleWidth")
        }
        UserDefaults.standard.set(fitted.height, forKey: "overlayHeight")
        automaticHeight = fitted.height
        // The user's size is the new baseline; earlier lines must not grow it back.
        transcriptPeakNeed = 0
        collapsedBarFrame = OverlayWindowLayout.collapsedFrame(
            from: fitted,
            barHeight: currentBarHeight,
            barWidth: currentBarWidth,
            within: visibleFrame
        )
        logWindowState("user-resized")
    }

    /// `transcriptVisible` sizes for a visibility that is not committed yet;
    /// `onCovered` runs once the window covers the old and new frames (see
    /// `applyPanelFrame`).
    private func reconcilePanelFrame(
        animated: Bool = false,
        transcriptVisible: Bool? = nil,
        onCovered: (() -> Void)? = nil
    ) {
        guard let panel, let collapsedBarFrame else {
            onCovered?()
            return
        }
        let visibleFrame = activeVisibleFrame(for: panel)
        let desired: NSRect

        if OverlayWindowLayout.shouldExpand(
            transcriptVisible: transcriptVisible ?? presentation.isTranscriptVisible,
            hasReport: MeetingReportService.shared.currentReport != nil
        ) {
            desired = OverlayWindowLayout.expandedFrame(
                from: collapsedBarFrame,
                within: visibleFrame,
                width: preferredExpandedWidth,
                height: preferredExpandedHeight,
                minimumWidth: expandedFixedWidth ?? OverlayWindowLayout.minWidth
            )
        } else {
            desired = OverlayWindowLayout.collapsedFrame(
                from: collapsedBarFrame,
                barHeight: currentBarHeight,
                barWidth: currentBarWidth,
                within: visibleFrame
            )
        }

        applyPanelFrame(desired, animated: animated, onCovered: onCovered)
    }

    /// Where the visible surface is, or is heading, in screen coordinates.
    /// While a resize animates, the native panel is larger than what the user
    /// sees, so anything sizing the overlay must read this, not `panel.frame`.
    private var visiblePanelFrame: NSRect? {
        surfaceTarget ?? panel?.frame
    }

    /// Resizes the overlay.
    ///
    /// The native window is never animated. `NSWindow` frame animation keeps
    /// the content pinned to the window's bottom edge and redraws it late, so
    /// mid-animation the control bar was cut off and the panel showed a thin
    /// slice of the transcript (and, on Show, a shrunken ghost of the bar).
    /// Instead the panel jumps at once to a rectangle covering both the old and
    /// new frames, the SwiftUI surface animates between them inside it, and
    /// the panel settles on the final frame when the surface arrives.
    ///
    /// `onCovered` runs after the window has grown to the covering frame and
    /// before the surface starts moving. A content change made there animates
    /// inside an already-sized window; made earlier, SwiftUI folded the window
    /// growth into the content animation and the bar dropped, then slid back.
    private func applyPanelFrame(_ frame: NSRect, animated: Bool = false, onCovered: (() -> Void)? = nil) {
        guard let panel else {
            onCovered?()
            return
        }
        let current = visiblePanelFrame ?? panel.frame
        guard current != frame || panel.frame != frame else {
            onCovered?()
            return
        }

        frameAnimationGeneration += 1
        let generation = frameAnimationGeneration
        isApplyingFrame = true

        guard animated else {
            onCovered?()
            applyPanelSizeConstraints(for: frame)
            // Non-animated geometry changes remain atomic for settings,
            // banners, and screen changes. Invalidate any older animation first
            // so its completion cannot restore stale size constraints.
            surfaceTarget = nil
            setSurfaceRect(nil, animated: false)
            panel.setFrame(frame, display: true, animate: false)
            applyPanelCornerMask()
            isApplyingFrame = false
            return
        }

        // Exact collapsed constraints make AppKit refuse the covering frame.
        panel.minSize = NSSize(width: 1, height: 1)
        panel.maxSize = NSSize(width: 10_000, height: 10_000)

        let cover = panel.frame.union(current).union(frame)
        let startSurface = {
            // Retargets smoothly if an earlier resize is still running.
            self.setSurfaceRect(self.localRect(frame, in: cover), animated: true)
        }
        let wasSettled = surfaceTarget == nil
        surfaceTarget = frame
        if panel.frame != cover {
            // Pin the surface where it is, then grow the window around it in
            // one screen update. Resizing and letting SwiftUI catch up later
            // showed one frame of stale content with the bar pushed up.
            setSurfaceRect(localRect(current, in: cover), animated: false)
            resizeSynchronously(panel, to: cover)
            onCovered?()
            // Start moving on the next update, from the committed start.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.frameAnimationGeneration == generation else { return }
                startSurface()
            }
        } else {
            if wasSettled {
                setSurfaceRect(localRect(current, in: cover), animated: false)
            }
            onCovered?()
            startSurface()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + OverlayWindowLayout.frameAnimationDuration + 0.02) { [weak self] in
            guard let self, let panel = self.panel, self.frameAnimationGeneration == generation else { return }
            // The surface now fills exactly `frame`: shrink the window to it
            // and let the surface fill the window again — same pixels.
            self.surfaceTarget = nil
            self.setSurfaceRect(nil, animated: false)
            self.resizeSynchronously(panel, to: frame)
            self.applyPanelSizeConstraints(for: frame)
            self.applyPanelCornerMask()
            self.isApplyingFrame = false
        }
    }

    /// Resizes the window and redraws its SwiftUI content in the same Core
    /// Animation transaction, so the new size never appears with old pixels.
    private func resizeSynchronously(_ panel: NSPanel, to frame: NSRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(frame, display: false, animate: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        CATransaction.commit()
    }

    /// `rect` (screen coordinates) relative to the top-left of `container`.
    private func localRect(_ rect: NSRect, in container: NSRect) -> CGRect {
        CGRect(
            x: rect.minX - container.minX,
            y: container.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    private func setSurfaceRect(_ rect: CGRect?, animated: Bool) {
        var transaction = Transaction(
            animation: animated ? OverlayMotion.surface(OverlayWindowLayout.frameAnimationDuration) : nil
        )
        transaction.disablesAnimations = !animated
        withTransaction(transaction) {
            presentation.setSurfaceRect(rect)
        }
    }

    private func setTranscriptVisible(_ visible: Bool, animated: Bool = true) {
        // A minimized overlay stays a pill: automatic reveals (an answer
        // starting, a report) are deferred until the user expands it.
        if visible, isBarMinimized {
            transcriptHiddenByMinimize = true
            return
        }
        let shouldAnimate = animated && interactionEnabled && !prefersReducedMotion

        guard interactionEnabled else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                presentation.setTranscriptVisible(visible)
            }
            return
        }

        // Commit SwiftUI and native geometry together. The same duration is
        // used by the content transition and the AppKit frame animation, so
        // showing and hiding reads as one continuous surface change.
        var transaction = Transaction(
            animation: shouldAnimate
                ? OverlayMotion.surface(OverlayWindowLayout.frameAnimationDuration)
                : nil
        )
        transaction.disablesAnimations = !shouldAnimate
        // The window grows to cover both frames first; only then does the
        // content change, so the bar never rides along with the window resize.
        reconcilePanelFrame(animated: shouldAnimate, transcriptVisible: visible) { [weak self] in
            guard let self else { return }
            withTransaction(transaction) {
                self.presentation.setTranscriptVisible(visible)
            }
            self.applyPanelCornerMask(animated: shouldAnimate)
        }
        applyMouseTransparency()
        if !isHiddenByUser { panel?.orderFrontRegardless() }
        logWindowState(visible ? "transcript-shown" : "transcript-hidden")
    }

    private var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var currentBarHeight: CGFloat {
        OverlayWindowLayout.collapsedHeight(
            isMinimized: UserDefaults.standard.bool(forKey: "isControlBarMinimized"),
            hasBanner: bannerMayBeVisible
        )
    }

    /// A minimized bar must become a minimized *native panel* as well. Leaving
    /// the 900-point panel in place while only drawing a small SwiftUI pill
    /// created an invisible, click-blocking strip across other apps.
    private var currentBarWidth: CGFloat {
        if UserDefaults.standard.bool(forKey: "isControlBarMinimized") {
            return OverlayWindowLayout.minimizedWidth(isLive: STTService.shared.isListening)
        }
        // During a meeting the bar alone is the slim live bar: at the overlay's
        // width it left a wide empty gap before "···" and Stop.
        // Before a meeting the same: the bar alone is sized to its content
        // (labels and keycaps kept, see ControlBarView.densityWidth).
        // Same width as the expanded overlay in either layout, so showing or
        // hiding the answers never moves the bar's buttons sideways.
        // Clamped like the expanded frame, so a small screen cannot make the
        // two widths differ.
        let width = usesSingleColumn
            ? preferredExpandedWidth
            : max(preferredExpandedWidth, OverlayWindowLayout.liveBarOnlyWidth)
        guard let panel else { return width }
        return min(width, OverlayWindowLayout.availableWidth(within: activeVisibleFrame(for: panel)))
    }

    /// Whether the transcript/response area currently has anything to draw.
    /// Mirrors `OverlayView.hasAnyContent` — an idle or just-started session has
    /// only the empty state, which needs a fraction of the full panel.
    private var hasTranscriptContent: Bool {
        let context = ConversationContextManager.shared
        let stt = STTService.shared
        let responses = ResponseManager.shared
        return context.history.contains { $0.speaker == .candidate || $0.speaker == .interviewer }
            || !stt.partialTranscript.isEmpty
            || !stt.speakerPartialTranscript.isEmpty
            || !responses.streamingText.isEmpty
            || responses.isGenerating
            || !responses.responseHistory.isEmpty
    }

    private var hasResponseContent: Bool {
        let responses = ResponseManager.shared
        return !responses.streamingText.isEmpty
            || responses.isGenerating
            || !responses.responseHistory.isEmpty
    }

    /// Height follows content instead of always claiming the maximum.
    ///
    /// The panel used to be a flat 580 (or 860 with the code panel) whatever was
    /// in it, so an idle overlay was a mostly-blank rectangle over the user's
    /// meeting, and a capture with no transcript yet left roughly 400 points of
    /// void above the code panel with its content jammed against the bottom edge.
    private var currentExpandedHeight: CGFloat {
        let base: CGFloat
        if MeetingReportService.shared.currentReport != nil {
            base = ReportWindowLayout.preferredHeight
        } else if isCodePanelVisible {
            let hasCaptureResult = ScreenCaptureViewModel.shared.screenAnalysis?.hasInsight == true
                || ScreenCaptureViewModel.shared.solution != nil
            if !hasCaptureResult {
                // Capture and analysis use a short progress card. Reserving the
                // finished result's full height here leaves a huge empty slab
                // over the loading indicator.
                base = hasTranscriptContent
                    ? OverlayWindowLayout.codeLoadingWithTranscriptHeight
                    : OverlayWindowLayout.codeLoadingHeight
            } else {
                // The panel reports what its content needs; the window grows
                // to host all of it (up to the screen's limit) instead of
                // leaving a long solution half hidden behind a scroll bar.
                let wanted = Double(ScreenCaptureViewModel.shared.panelWantedHeight)
                base = hasTranscriptContent
                    ? OverlayWindowLayout.codeWithTranscriptHeight(contentHeight: wanted)
                    : OverlayWindowLayout.codeOnlyHeight(contentHeight: wanted)
            }
        } else if hasResponseContent || hasTranscriptContent {
            // Start compact; `subscribeToContentSizeChanges` grows the panel as
            // the transcript and the answer need room. A fixed 580pt floor the
            // moment an answer existed left most of the window empty.
            base = OverlayWindowLayout.transcriptOnlyHeight
        } else {
            base = OverlayWindowLayout.idleHeight
        }
        // A live meeting opens at the height its own layout needs (answer area,
        // chips and composer). Smaller, the panel grew by a line the moment the
        // first words arrived.
        let live = (!isCodePanelVisible && MeetingReportService.shared.currentReport == nil
                    && STTService.shared.isListening)
            ? max(base, OverlayWindowLayout.liveMeetingHeight) : base
        // Screenshots waiting in the composer add a thumbnail row on top of the
        // chips and the field. Without this room the pinned composer overflowed
        // the bottom of a short window (notably after resuming a paused meeting).
        let withAttachments = (!isCodePanelVisible && !AreaCaptureService.shared.attachments.isEmpty)
            ? max(live, OverlayWindowLayout.attachmentComposerHeight)
            : live
        return withAttachments + (bannerMayBeVisible ? OverlayWindowLayout.bannerHeight : 0)
    }

    /// The transcript folded into the answer's ticker: the overlay is one column.
    private var usesSingleColumn: Bool {
        UserDefaults.standard.string(forKey: "overlayTranscriptMode") != "column"
    }
    private var lastTranscriptMode: String?

    /// One column: the bar's width. Two columns (transcript beside the answer):
    /// the standard or the user's saved width.
    private var preferredExpandedWidth: CGFloat {
        if usesSingleColumn, OverlayWindowLayout.refinedSingleColumnMinWidth != nil {
            let saved = CGFloat(UserDefaults.standard.double(forKey: "overlaySingleWidth"))
            return min(max(saved, presetWidth), OverlayWindowLayout.maxWidth)
        }
        return usesSingleColumn
            ? presetWidth
            : OverlayWindowLayout.preferredWidth(saved: UserDefaults.standard.overlayWidth)
    }
    private var expandedFixedWidth: CGFloat? {
        usesSingleColumn && OverlayWindowLayout.refinedSingleColumnMinWidth == nil ? presetWidth : nil
    }
    /// The chosen size preset's width, resolved against the panel's screen.
    private var presetWidth: CGFloat {
        OverlaySizePreset.current(screen: panel?.screen).width
    }

    private var preferredExpandedHeight: CGFloat {
        let saved = OverlayWindowLayout.preferredHeight(
            saved: UserDefaults.standard.overlayHeight,
            fallback: currentExpandedHeight
        )
        // Banners live in the same native panel, below the toolbar. If a user
        // previously saved a compact height, returning that height here would
        // put the banner over the transcript or under the panel edge.
        let contentFloor = currentExpandedHeight
        return max(saved, automaticHeight, contentFloor)
    }

    /// The banner publisher is intentionally asynchronous because it originates
    /// in SwiftUI. Read the source state too so a stop warning cannot arrive one
    /// render after the native panel has already chosen its target height.
    private var bannerMayBeVisible: Bool {
        let stt = STTService.shared
        return isBannerVisible
            || stt.errorMessage != nil
            || stt.warningMessage != nil
            || ResponseManager.shared.lastErrorMessage != nil
            || (SystemAudioStatus.shared.state == .permissionRequired && stt.errorMessage == nil)
    }

    private func calculateInitialBarFrame() -> NSRect {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return NSRect(x: 100, y: 100, width: currentBarWidth, height: currentBarHeight)
        }
        return OverlayWindowLayout.initialBarFrame(
            within: screen.visibleFrame,
            width: currentBarWidth,
            height: currentBarHeight
        )
    }

    private func activeVisibleFrame(for panel: NSPanel) -> NSRect {
        (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1_440, height: 900)
    }

    private func lockPanelSize(to size: NSSize) {
        panel?.minSize = size
        panel?.maxSize = size
    }

    private var minimumExpandedHeight: CGFloat {
        isCodePanelVisible ? (hasTranscriptContent ? 520 : 360) : OverlayWindowLayout.minHeight
    }

    private func applyPanelSizeConstraints(for frame: NSRect) {
        guard let panel else { return }
        let visibleFrame = activeVisibleFrame(for: panel)
        let availableWidth = OverlayWindowLayout.availableWidth(within: visibleFrame)
        // The pill has a fixed size, so it must not be resizable at all: a
        // locked but `.resizable` panel still showed resize cursors at its
        // edges that did nothing when dragged.
        let isPill = !presentation.isTranscriptVisible
            && UserDefaults.standard.bool(forKey: "isControlBarMinimized")
        if isPill {
            panel.styleMask.remove(.resizable)
        } else {
            panel.styleMask.insert(.resizable)
        }
        guard presentation.isTranscriptVisible else {
            if isPill {
                lockPanelSize(to: frame.size)
                return
            }
            panel.minSize = NSSize(width: min(expandedFixedWidth ?? OverlayWindowLayout.minWidth, availableWidth), height: frame.height)
            panel.maxSize = NSSize(width: min(expandedFixedWidth ?? OverlayWindowLayout.maxWidth, availableWidth), height: frame.height)
            return
        }
        let availableHeight = OverlayWindowLayout.availableHeight(within: visibleFrame)
        panel.minSize = NSSize(
            width: min(expandedFixedWidth ?? OverlayWindowLayout.minWidth, availableWidth),
            height: min(minimumExpandedHeight, availableHeight)
        )
        panel.maxSize = NSSize(
            width: min(expandedFixedWidth ?? OverlayWindowLayout.maxWidth, availableWidth),
            height: OverlayWindowLayout.maximumHeight(within: visibleFrame)
        )
    }

    /// SwiftUI clips its pixels, but the hosting view remains a rectangular
    /// Core Animation surface during native live-resize. Mask the AppKit surface
    /// too so the desktop never appears as a square backdrop around the overlay.
    /// `animated` morphs the radius over the same duration and curve as the
    /// frame animation, so a bar → pill change does not snap its corners.
    #if DEBUG
    /// Which view takes a click at a few spots on the overlay (top-left origin,
    /// points). Used to check that empty bar/card space reaches the drag lane.
    func debugHitTestReport() -> String {
        guard let panel, let content = panel.contentView else { return "no panel" }
        let size = content.bounds.size
        let spots: [(String, CGFloat, CGFloat)] = [
            ("bar-left-empty", 24, 20), ("bar-center", size.width / 2, 20),
            ("bar-right-empty", size.width - 24, 20),
            ("card-top-gap", size.width / 2, 70), ("card-middle", size.width / 2, size.height * 0.6),
            ("card-bottom-gap", size.width / 2, size.height - 30),
        ]
        var lines = ["frame=\(panel.frame) content=\(size) flipped=\(content.isFlipped)"]
        for (name, x, yTop) in spots {
            let y = content.isFlipped ? yTop : size.height - yTop
            let hit = content.hitTest(NSPoint(x: x, y: y))
            let chain = sequence(first: hit, next: { $0?.superview }).prefix(3).map { String(describing: type(of: $0 as Any)) }
            lines.append("\(name) (\(Int(x)),\(Int(yTop))): \(hit.map { String(describing: type(of: $0)) } ?? "nil") <- \(chain.joined(separator: " < "))")
        }
        for yTop in [6.0, 20.0, 36.0, 60.0, 120.0, size.height * 0.6, size.height - 30] {
            var runs: [(String, CGFloat)] = []
            var x: CGFloat = 0
            while x < size.width {
                let y = content.isFlipped ? CGFloat(yTop) : size.height - CGFloat(yTop)
                let name = content.hitTest(NSPoint(x: x, y: y)).map { String(describing: type(of: $0)).replacingOccurrences(of: "NSHostingView<OverlayRootView>", with: "Host") } ?? "nil"
                if runs.last?.0 != name { runs.append((name, x)) }
                x += 4
            }
            lines.append("y=\(Int(yTop)): " + runs.map { "\($0.0)@\(Int($0.1))" }.joined(separator: " "))
        }
        return lines.joined(separator: "\n")
    }
    #endif

    private func applyPanelCornerMask(to view: NSView? = nil, animated: Bool = false) {
        guard let contentView = view ?? panel?.contentView else { return }
        contentView.wantsLayer = true
        guard let layer = contentView.layer else { return }
        let isMinimized = UserDefaults.standard.bool(forKey: "isControlBarMinimized")
        if OverlayLayoutStyle.current == .refined && !isMinimized {
            // Refined draws its own floating Capsule pill and chromed card corners in SwiftUI;
            // masking the NSPanel layer at barHeight/2 (18pt) clips 14pt standalone banner corners.
            layer.cornerRadius = 0
            layer.masksToBounds = false
            return
        }
        let radius = OverlayWindowLayout.cornerRadius(
            transcriptVisible: presentation.isTranscriptVisible,
            isMinimized: isMinimized
        )
        if animated, layer.cornerRadius != radius {
            let morph = CABasicAnimation(keyPath: "cornerRadius")
            morph.fromValue = layer.presentation()?.cornerRadius ?? layer.cornerRadius
            morph.toValue = radius
            morph.duration = OverlayWindowLayout.frameAnimationDuration
            morph.timingFunction = OverlayMotion.surfaceTimingFunction
            layer.add(morph, forKey: "cornerRadius")
        }
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
    }

    // MARK: - Subscriptions

    public func windowDidChangeScreen(_ notification: Notification) {
        guard notification.object as? NSPanel === panel, !isApplyingFrame else { return }
        reconcilePanelFrame()
    }

    private func subscribeToEvents() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.reconcilePanelFrame() }
            }
            .store(in: &cancellables)
        EventBus.shared.subscribe(filter: {
            switch $0 {
            case .overlayToggleRequested, .overlayShowRequested, .overlayHideRequested,
                 .responseGenerationStarted, .responseComplete:
                return true
            default:
                return false
            }
        }) { [weak self] event in
            Task { @MainActor in
                guard let self else { return }
                switch event {
                case .overlayToggleRequested: self.toggleTranscript()
                case .overlayShowRequested: self.setTranscriptVisible(true)
                case .responseGenerationStarted:
                    // Reveal the working state immediately. Waiting for
                    // responseComplete meant a failed or slow request never
                    // expanded the overlay at all.
                    guard OverlayWindowInteraction.shouldRevealTranscriptForGenerationStart(
                        isMeetingActive: STTService.shared.isListening
                    ) else { return }
                    self.setTranscriptVisible(true)
                case .responseComplete:
                    // A response task may finish just after Stop Meeting. It
                    // must never re-open a transcript-sized transparent panel
                    // over the desktop once the meeting is idle.
                    guard OverlayWindowInteraction.shouldRevealTranscriptForResponseCompletion(
                        isMeetingActive: STTService.shared.isListening
                    ) else { return }
                    self.setTranscriptVisible(true)
                case .overlayHideRequested: self.setTranscriptVisible(false)
                default: break
                }
            }
        }
        .store(in: &cancellables)
    }

    private func subscribeToTranscriptRequests() {
        NotificationCenter.default.publisher(for: .toggleTranscript)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.toggleTranscript() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .showTranscript)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.setTranscriptVisible(true) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .hideTranscript)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.setTranscriptVisible(false) }
            .store(in: &cancellables)
    }

    private func subscribeToSettings() {
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateFromUserDefaults() }
            .store(in: &cancellables)
    }

    private func updateFromUserDefaults() {
        guard let panel else { return }
        // The opacity setting tints the glass (`OverlaySurface`); it never fades
        // the window. Window alpha also faded the answer text, and laid a sharp,
        // unblurred copy of whatever was behind the panel over every card.
        panel.alphaValue = 1
        panel.sharingType = UserDefaults.standard.bool(forKey: "isStealthMode") ? .none : .readOnly
        applyMouseTransparency()
        // Folding or opening the transcript column changes how wide the overlay is.
        let mode = UserDefaults.standard.string(forKey: "overlayTranscriptMode")
        if mode != lastTranscriptMode {
            lastTranscriptMode = mode
            if presentation.isTranscriptVisible { reconcilePanelFrame(animated: !prefersReducedMotion) }
        }
    }

    private func subscribeToBannerVisibility() {
        NotificationCenter.default.publisher(for: .overlayBannerVisibilityChanged)
            .compactMap { $0.object as? Bool }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] visible in
                guard let self, self.isBannerVisible != visible else { return }
                self.isBannerVisible = visible
                if let collapsed = self.collapsedBarFrame, let panel = self.panel {
                    self.collapsedBarFrame = OverlayWindowLayout.collapsedFrame(
                        from: collapsed,
                        barHeight: self.currentBarHeight,
                        barWidth: self.currentBarWidth,
                        within: self.activeVisibleFrame(for: panel)
                    )
                }
                self.reconcilePanelFrame()
            }
            .store(in: &cancellables)
    }

    private func subscribeToMinimize() {
        NotificationCenter.default.publisher(for: .controlBarMinimized)
            .compactMap { $0.object as? Bool }
            .receive(on: RunLoop.main)
            .sink { [weak self] minimized in
                guard let self else { return }
                let animate = self.interactionEnabled && !self.prefersReducedMotion
                self.refreshCollapsedBarFrame()
                self.applyPanelCornerMask(animated: animate)
                if minimized {
                    // Leaving the transcript open under a tiny pill drew a wide,
                    // mostly empty panel. Minimize collapses everything.
                    if self.presentation.isTranscriptVisible {
                        self.transcriptHiddenByMinimize = true
                        self.setTranscriptVisible(false)
                        return
                    }
                } else if self.transcriptHiddenByMinimize {
                    self.transcriptHiddenByMinimize = false
                    self.setTranscriptVisible(true)
                    return
                }
                self.reconcilePanelFrame(animated: animate)
            }
            .store(in: &cancellables)
    }

    /// The live pill carries the timer and stop button, so it is wider than
    /// the idle pill; resize the native panel when a meeting starts or ends.
    /// Settings › Panel Width writes `overlayWidth`; re-fit the panel to it.
    private func subscribeToPanelWidthSetting() {
        NotificationCenter.default.publisher(for: .overlayWidthSettingChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshCollapsedBarFrame()
                self.reconcilePanelFrame(animated: !self.prefersReducedMotion)
            }
            .store(in: &cancellables)
    }

    /// Settings › Appearance › Overlay appearance / Overlay size. The panel's
    /// own appearance carries the dark scheme to popovers as well; the size
    /// preset re-fits the bar and the overlay.
    private func subscribeToOverlayPresetSettings() {
        let defaultsChanged = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
        defaultsChanged
            .map { _ in OverlayAppearance.current() }
            .removeDuplicates()
            .sink { [weak self] appearance in
                self?.panel?.appearance = appearance.nsAppearance
            }
            .store(in: &cancellables)
        defaultsChanged
            .map { [weak self] _ in self?.presetWidth ?? OverlayWindowLayout.standardWidth }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshCollapsedBarFrame()
                self.reconcilePanelFrame(animated: !self.prefersReducedMotion)
            }
            .store(in: &cancellables)
        defaultsChanged
            .map { _ in OverlayLayoutStyle.current }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.applyPanelCornerMask()
                self.refreshCollapsedBarFrame()
                self.reconcilePanelFrame(animated: !self.prefersReducedMotion)
            }
            .store(in: &cancellables)
    }

    private func subscribeToMeetingActivity() {
        STTService.shared.$isListening
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] listening in
                self?.setMeetingHotkeysRegistered(listening)
                self?.refreshOnScreenHotkeys()
                self?.refreshScrollHotkeys()
                // Resuming brings the chips and composer back: with screenshots
                // waiting, the window must already have room for all of it.
                if let self, listening, !AreaCaptureService.shared.attachments.isEmpty,
                   !self.isBarMinimized, self.presentation.isTranscriptVisible, !self.isCodePanelVisible {
                    self.reconcilePanelFrame(animated: !self.prefersReducedMotion)
                }
                guard let self, self.isBarMinimized || !self.presentation.isTranscriptVisible else { return }
                self.refreshCollapsedBarFrame()
                self.reconcilePanelFrame(animated: !self.prefersReducedMotion)
            }
            .store(in: &cancellables)

        // A captured area (or the reason it failed) belongs in the composer:
        // bring it up, also when ⌥⌘A was pressed with the overlay out of the way.
        AreaCaptureService.shared.$attachments.map { !$0.isEmpty }
            .merge(with: AreaCaptureService.shared.$errorMessage.map { $0 != nil })
            .filter { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.focusAnswerNote() }
            .store(in: &cancellables)

        // The window makes room for the screenshot row as it appears, and gives
        // it back once the last one is removed.
        AreaCaptureService.shared.$attachments.map { !$0.isEmpty }
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] hasAttachments in
                guard let self, self.presentation.isTranscriptVisible, !self.isCodePanelVisible,
                      let panel = self.panel, !panel.inLiveResize else { return }
                if !hasAttachments { self.automaticHeight = 0 }
                self.reconcilePanelFrame(animated: !self.prefersReducedMotion)
            }
            .store(in: &cancellables)
    }

    private func refreshCollapsedBarFrame() {
        guard let collapsed = collapsedBarFrame, let panel else { return }
        collapsedBarFrame = OverlayWindowLayout.collapsedFrame(
            from: collapsed,
            barHeight: currentBarHeight,
            barWidth: currentBarWidth,
            within: activeVisibleFrame(for: panel)
        )
    }

    private func subscribeToCodePanelToggle() {
        NotificationCenter.default.publisher(for: .codePanelToggled)
            .compactMap { $0.object as? Bool }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] visible in
                guard let self else { return }
                self.isCodePanelVisible = visible
                self.setCapturePanelHotkeysRegistered(visible)
                self.refreshScrollHotkeys()
                if visible { self.setTranscriptVisible(true) }
                if !visible {
                    // A tall capture must not leave the conversation window
                    // stretched after Screen insight is dismissed.
                    self.automaticHeight = 0
                    self.transcriptPeakNeed = 0
                }
                // Closing eases the window with the panel's exit; snapping it
                // left the content mid-fade over a window already resized.
                self.reconcilePanelFrame(animated: !visible && !self.prefersReducedMotion)
            }
            .store(in: &cancellables)

        ScreenCaptureViewModel.shared.$screenAnalysis
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isCodePanelVisible else { return }
                self.reconcilePanelFrame()
            }
            .store(in: &cancellables)

        // The panel grows with what it shows (a solution streaming in, a longer
        // reading) the way the window grows for a long answer: eased, and
        // after a short pause so streaming text does not resize it on every line.
        ScreenCaptureViewModel.shared.$panelWantedHeight
            .removeDuplicates()
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isCodePanelVisible, self.presentation.isTranscriptVisible,
                      let panel = self.panel, !panel.inLiveResize else { return }
                self.reconcilePanelFrame(animated: !self.prefersReducedMotion)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isCodePanelVisible else { return }
                self.reconcilePanelFrame()
            }
            .store(in: &cancellables)
    }

    private func subscribeToReportPresentation() {
        MeetingReportService.shared.$currentReport
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] presented in
                guard let self else { return }
                if presented { self.setTranscriptVisible(true) }
                self.reconcilePanelFrame()
            }
            .store(in: &cancellables)
    }

    /// Grow the panel out of its idle height the moment real content arrives,
    /// and shrink it back when a session is cleared. Each scrolling column
    /// reports how far its content overflows; the panel grows by the larger
    /// overflow (never shrinking mid-meeting, which would make rows jump),
    /// up to `OverlayWindowLayout.maximumHeight(within:)`, after which both
    /// columns scroll.
    private func subscribeToContentSizeChanges() {
        NotificationCenter.default.publisher(for: .overlayColumnOverflowChanged)
            .compactMap { $0.object as? OverlayColumnOverflow }
            .receive(on: RunLoop.main)
            .sink { [weak self] report in
                self?.columnOverflow[report.column] = report.delta
                self?.overflowChanged.send()
            }
            .store(in: &cancellables)

        // A finished answer may be shorter than the window it streamed into;
        // re-evaluate once generation ends so the window can settle back.
        ResponseManager.shared.$isGenerating
            .removeDuplicates()
            .sink { [weak self] _ in self?.overflowChanged.send() }
            .store(in: &cancellables)

        // Streaming text changes several times a second; resizing the native
        // window for each change would jitter.
        overflowChanged
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] in self?.growForOverflow() }
            .store(in: &cancellables)

        let transcriptActivity = Publishers.Merge(
            STTService.shared.$partialTranscript.map { _ in () },
            STTService.shared.$speakerPartialTranscript.map { _ in () }
        )
        let contentChanged = Publishers.Merge4(
            ConversationContextManager.shared.$history.map { _ in () },
            ResponseManager.shared.$responseHistory.map { _ in () },
            ResponseManager.shared.$isGenerating.map { _ in () },
            transcriptActivity
        )

        contentChanged
            .receive(on: RunLoop.main)
            .map { [weak self] _ in self?.hasTranscriptContent ?? false }
            .sink { [weak self] hasContent in
                guard let self else { return }
                let hadContent = self.hadTranscriptContent
                let isFirstContent = hasContent && !hadContent
                self.hadTranscriptContent = hasContent
                // Only when content goes away (a cleared session), not on every
                // empty partial before the first words. `@Published` fires on
                // each assignment, so a meeting's silent start reset the height
                // over and over: the panel snapped to its floor, then grew back
                // once the columns reported their overflow, and the composer and
                // chips at the bottom bounced up and down.
                if hasContent {
                    self.contentClearTask?.cancel()
                    self.contentClearTask = nil
                } else if hadContent {
                    self.scheduleContentClear()
                }
                let shouldReveal = OverlayWindowInteraction.shouldRevealTranscriptForTranscriptActivity(
                    isMeetingActive: STTService.shared.isListening,
                    hasTranscriptContent: hasContent
                )
                if !self.presentation.isTranscriptVisible, shouldReveal {
                    self.setTranscriptVisible(true)
                } else {
                    let needsGrowth = shouldReveal
                        && (self.visiblePanelFrame?.height ?? 0) < self.preferredExpandedHeight
                    // The first partial arrives while SwiftUI is inserting the
                    // transcript. Keep that layout change atomic; reserve the
                    // native frame animation for an explicit Show/Hide action.
                    self.reconcilePanelFrame(animated: needsGrowth && !isFirstContent && !self.prefersReducedMotion)
                }
            }
            .store(in: &cancellables)
    }

    /// A cleared session gives its height back, but only once the conversation
    /// has stayed empty. Right at the first commit the live words are cleared a
    /// beat before the committed turn is added, so "no content" was true for a
    /// few milliseconds: the reset snapped the panel to its floor and the next
    /// pass grew it again, and the composer and chips jumped up and down.
    private func scheduleContentClear() {
        contentClearTask?.cancel()
        contentClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self, !self.hasTranscriptContent else { return }
            self.contentClearTask = nil
            self.automaticHeight = 0
            self.transcriptPeakNeed = 0
            self.columnOverflow = [:]
            self.reconcilePanelFrame(animated: false)
        }
    }

    /// Size the panel to what the columns need.
    ///
    /// The transcript and ordinary answers stay within half the screen — the
    /// meeting underneath must stay visible — and only a long current answer
    /// may take the panel to the full cap. Growth is immediate; shrinking
    /// waits until an answer has finished streaming so rows never jump
    /// mid-read.
    private func growForOverflow() {
        // Answers also arrive outside a live meeting (typed or injected
        // questions, a paused or ended session still on screen); they must
        // grow the panel too instead of clipping at the bottom.
        guard STTService.shared.isListening || hasTranscriptContent,
              presentation.isTranscriptVisible,
              !isCodePanelVisible,
              let panel, !panel.inLiveResize else { return }
        let visibleFrame = activeVisibleFrame(for: panel)
        let height = (visiblePanelFrame ?? panel.frame).height
        let compactCap = OverlayWindowLayout.compactMaximumHeight(within: visibleFrame)
        let fullCap = OverlayWindowLayout.maximumHeight(within: visibleFrame)

        // The transcript reports only its newest lines (see
        // `TranscriptPanelView`), so this is what the current exchange needs,
        // not the whole meeting's history. Growth takes a line of headroom, so
        // a live line wrapping once more does not resize the window again.
        if let overflow = columnOverflow[.transcript], overflow > 2 {
            transcriptPeakNeed = max(
                transcriptPeakNeed,
                min(compactCap, height + overflow + OverlayWindowLayout.transcriptGrowthHeadroom)
            )
        }
        let transcriptNeed = min(compactCap, transcriptPeakNeed)
        let responseNeed = columnOverflow[.response].map { min(fullCap, height + $0 + 8) } ?? 0
        let floor = min(currentExpandedHeight, compactCap)
        let desired = max(transcriptNeed, responseNeed, floor).rounded()

        if desired > height + 2 {
            automaticHeight = desired
            reconcilePanelFrame(animated: !prefersReducedMotion)
        } else if desired < height - (STTService.shared.isListening ? 48 : 24),
                  !ResponseManager.shared.isGenerating {
            // Mid-meeting only a real gap (48pt or more under a short answer)
            // takes the window back: a small one is not worth moving the composer
            // and chips the user is looking at.
            automaticHeight = desired
            reconcilePanelFrame(animated: !prefersReducedMotion)
        }
    }

    /// Runs the action behind a Carbon hotkey id.
    func perform(_ id: UInt32) {
        switch id {
        case 1:
            // During setup the shortcut drives the onboarding preview instead of
            // an overlay that is not allowed to show yet.
            guard UserDefaults.standard.bool(forKey: "onboardingComplete") else {
                NotificationCenter.default.post(name: .onboardingShortcutPressed, object: nil)
                return
            }
            toggleTranscript(animated: false)
        case 3...6: moveOverlay(direction: id)
        case 7: EventBus.shared.publish(.screenCaptureRequested)
        case 8: toggleClickThrough()
        case 10: alternatesFromShortcut()
        case 11...15: runRefineShortcut(Int(id) - 11)
        case 18: focusAnswerNote()
        case 19:
            // With screenshots waiting in the stack, "go" means read them.
            if !AreaCaptureService.shared.attachments.isEmpty {
                ScreenCaptureViewModel.shared.analyzeStack()
            } else {
                ResponseManager.shared.answerLatestSpeech()
            }
        case 20: AreaCaptureService.shared.selectArea()
        case 21: ScreenCaptureViewModel.shared.recaptureLast()
        case 22: scrollFromShortcut(1)
        case 23: scrollFromShortcut(-1)
        case 24: focusCapturePanel()
        case 25: startOrStopMeetingFromShortcut()
        case 26: toggleShortcutCheatSheet()
        case 27: copyAnswerFromShortcut()
        case 28: togglePauseFromShortcut()
        case 29: toggleGlanceFromShortcut()
        case 30: (NSApp.delegate as? AppDelegate)?.toggleAppVisibility()
        case 31: stopAnswerFromShortcut()
        case 32: ScreenCaptureViewModel.shared.toggleLastReading()
        case 33: browseAnswerFromShortcut(-1)
        case 34: browseAnswerFromShortcut(1)
        case let id where CustomShortcutStore.slot(forHotKeyID: id) != nil:
            runCustomShortcut(slot: CustomShortcutStore.slot(forHotKeyID: id) ?? 0)
        default: break
        }
    }

    // MARK: - Hotkeys

    private func setupGlobalHotkey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return status }
            let id = hotKeyID.id
            Task { @MainActor in UnifiedWindowController.shared.perform(id) }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType, nil, &eventHandlerRef)

        // Every shortcut but the fixed groups is the user's to rebind, so they
        // are registered from their bindings (and again whenever one changes).
        // ⌥⌘P still fires while the overlay is ignoring the pointer, because it
        // is a global Carbon hotkey.
        registerRebindableHotkeys()
        refreshOnScreenHotkeys()
        NotificationCenter.default.publisher(for: .shortcutBindingsChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.registerRebindableHotkeys()
                self.registerToggleHotkey()
                self.refreshOnScreenHotkeys()
                self.setMeetingHotkeysRegistered(STTService.shared.isListening)
                self.refreshScrollHotkeys()
                self.setCapturePanelHotkeysRegistered(self.isCodePanelVisible)
                self.refreshStopAnswerHotkey()
            }
            .store(in: &cancellables)

        // ⌥↓/⌥↑ follow the answer on and off the screen.
        presentation.$isTranscriptVisible
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshScrollHotkeys() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .controlBarMinimized)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshScrollHotkeys() }
            .store(in: &cancellables)

        // Esc exists only for the seconds an answer is being written.
        ResponseManager.shared.$isGenerating
            .combineLatest(ResponseManager.shared.$isGeneratingIntent)
            .map { $0 || $1 }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStopAnswerHotkey() }
            .store(in: &cancellables)

        ShortcutStore.migrateLegacyToggle()
        registerToggleHotkey()
    }

    /// (Re-)register the show/hide shortcut from the user's current choice.
    ///
    /// The default, ⌥Space, is contested territory — Raycast, Alfred and several
    /// AI assistants claim it, and Carbon happily lets every one of them register
    /// it, so both handlers fire and the collision is invisible. Making the
    /// binding a setting is the only reliable fix: the OS will not tell us
    /// someone else got there first.
    func registerToggleHotkey() {
        if let existing = hotKeyRef1 {
            UnregisterEventHotKey(existing)
            hotKeyRef1 = nil
        }

        // Off, or recording a new key, nothing is registered.
        guard ShortcutStore.isEnabled(),
              let binding = ShortcutStore.binding(for: "toggle") else { return }
        let toggleID = EventHotKeyID(signature: 0x4D464831, id: 1)
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            toggleID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef1
        )

        if status == noErr {
            AppLogger.ui.info("Toggle hotkey registered: \(binding.label, privacy: .public)")
        } else {
            // A non-zero status means the combination is genuinely unavailable
            // (typically reserved by the system), which is worth surfacing —
            // unlike a silent double-registration, which is not detectable here.
            AppLogger.ui.error("Toggle hotkey \(binding.label, privacy: .public) rejected by the system (status \(status))")
            STTService.shared.warningMessage =
                "The \(binding.label) shortcut is unavailable — another app or macOS is using it. Pick a different one in Settings › Shortcuts."
        }
    }

    /// ⌥⌘S is Save All in code editors and ⌥⌘← → switch browser tabs, so
    /// capture, recapture, click-through and move are held only while there is
    /// an overlay to act on: Meeting Flow on screen, or a meeting running.
    private var wantsOnScreenHotkeys: Bool {
        !isHiddenByUser || STTService.shared.isListening
    }

    private func refreshOnScreenHotkeys() {
        // Key hints (hold ⌥⌘) only have buttons to draw on while the app shows.
        ShortcutHintState.shared.setActive(!isHiddenByUser && ShortcutStore.isEnabled())
        onScreenHotKeyRefs.forEach { UnregisterEventHotKey($0) }
        onScreenHotKeyRefs.removeAll()
        guard wantsOnScreenHotkeys, ShortcutStore.isEnabled(), !isRecordingShortcut else { return }
        var unavailable: [String] = []
        for entry in ShortcutCatalog.all where entry.scope == .onScreen && entry.isRebindable {
            guard let binding = entry.binding, let id = entry.hotKeyID else { continue }
            if let ref = registerHotKey(binding, id: id) {
                onScreenHotKeyRefs.append(ref)
            } else {
                unavailable.append(binding.label)
            }
        }
        // ⌥⌘ + arrows move the overlay: ← → ↑ ↓, in direction-id order 3…6.
        let modifiers = UInt32(optionKey | cmdKey)
        for (offset, keyCode) in MeetingShortcut.moveKeyCodes.enumerated() {
            if let ref = registerHotKey(ShortcutBinding(keyCode: keyCode, carbonModifiers: modifiers, keyLabel: ""),
                                        id: UInt32(3 + offset)) {
                onScreenHotKeyRefs.append(ref)
            }
        }
        if !unavailable.isEmpty {
            STTService.shared.warningMessage =
                "\(unavailable.joined(separator: ", ")) \(unavailable.count == 1 ? "is" : "are") in use by another app. Pick a different key in Settings › Shortcuts."
        }
    }

    /// ⌥⌘J / ⌥⌘K: scroll the answer during a meeting, or the capture panel
    /// whenever it is open.
    private func refreshScrollHotkeys() {
        scrollHotKeyRefs.forEach { UnregisterEventHotKey($0) }
        scrollHotKeyRefs.removeAll()
        // ⌥↑/⌥↓ jump by paragraph in text fields, so they are held only while
        // there is something of ours to scroll: the answer on screen in a
        // meeting, or the screen panel.
        let answerOnScreen = STTService.shared.isListening && presentation.isTranscriptVisible && !isBarMinimized
        guard answerOnScreen || isCodePanelVisible,
              ShortcutStore.isEnabled(), !isRecordingShortcut else { return }
        let modifiers = MeetingShortcut.scrollModifiers
        for (id, keyCode) in [(UInt32(22), MeetingShortcut.scrollDownKeyCode), (23, MeetingShortcut.scrollUpKeyCode)] {
            if let ref = registerHotKey(ShortcutBinding(keyCode: keyCode, carbonModifiers: modifiers, keyLabel: ""), id: id) {
                scrollHotKeyRefs.append(ref)
            }
        }
        // ⌥← / ⌥→ step through earlier answers. Only with the answer on
        // screen: the capture panel has its own ← → once it has the keyboard.
        guard answerOnScreen else { return }
        for (id, keyCode) in [(UInt32(33), MeetingShortcut.previousAnswerKeyCode), (34, MeetingShortcut.nextAnswerKeyCode)] {
            if let ref = registerHotKey(ShortcutBinding(keyCode: keyCode, carbonModifiers: modifiers, keyLabel: ""), id: id) {
                scrollHotKeyRefs.append(ref)
            }
        }
    }

    /// ⌥← / ⌥→: the earlier or newer answer, the same as the pager arrows.
    func browseAnswerFromShortcut(_ delta: Int) {
        revealOverlay()
        NotificationCenter.default.post(name: .answerBrowseRequested, object: delta)
    }

    /// Esc on its own would take the key from every app, so it is held only
    /// while an answer is being written.
    private func refreshStopAnswerHotkey() {
        if let ref = stopAnswerHotKeyRef { UnregisterEventHotKey(ref) }
        stopAnswerHotKeyRef = nil
        let response = ResponseManager.shared
        guard response.isGenerating || response.isGeneratingIntent,
              ShortcutStore.isEnabled(), !isRecordingShortcut,
              let binding = ShortcutStore.binding(for: "stopAnswer") else { return }
        stopAnswerHotKeyRef = registerHotKey(binding, id: 31)
    }

    /// ⌥⌘J / ⌥⌘K. The capture panel takes them while it is open; otherwise
    /// they page through the answer.
    func scrollFromShortcut(_ step: Int) {
        if isCodePanelVisible {
            ScreenCaptureViewModel.shared.scroll(by: step)
            return
        }
        revealOverlay()
        NotificationCenter.default.post(name: .answerScrollRequested, object: step)
    }

    /// Esc while an answer is being written.
    func stopAnswerFromShortcut() {
        if ResponseManager.shared.stopGenerating() {
            ShortcutFeedback.shared.show("Answer stopped", systemImage: "stop.circle.fill")
        }
    }

    /// True while Settings records a new key; nothing scoped re-registers then.
    private var isRecordingShortcut = false

    /// While Settings is recording a new shortcut every hotkey is released. A
    /// registered combination is taken by macOS before any window sees it, so
    /// pressing the key you are replacing would run it instead of recording it.
    func setShortcutRecording(_ recording: Bool) {
        isRecordingShortcut = recording
        if recording {
            alwaysOnHotKeyRefs.forEach { UnregisterEventHotKey($0) }
            alwaysOnHotKeyRefs.removeAll()
            meetingHotKeyRefs.forEach { UnregisterEventHotKey($0) }
            meetingHotKeyRefs.removeAll()
            capturePanelHotKeyRefs.forEach { UnregisterEventHotKey($0) }
            capturePanelHotKeyRefs.removeAll()
            refreshOnScreenHotkeys()
            refreshScrollHotkeys()
            refreshStopAnswerHotkey()
            [hotKeyRef1].compactMap { $0 }.forEach { UnregisterEventHotKey($0) }
            hotKeyRef1 = nil
        } else {
            registerRebindableHotkeys()
            setMeetingHotkeysRegistered(STTService.shared.isListening)
            setCapturePanelHotkeysRegistered(isCodePanelVisible)
            registerToggleHotkey()
            refreshOnScreenHotkeys()
            refreshScrollHotkeys()
            refreshStopAnswerHotkey()
        }
    }

    /// Registers one rebindable shortcut, or says why it could not be.
    private func registerHotKey(_ binding: ShortcutBinding, id: UInt32) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: 0x4D464D53, id: id)
        let status = RegisterEventHotKey(binding.keyCode, binding.carbonModifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        return status == noErr ? ref : nil
    }

    /// The always-on shortcuts the user can rebind, registered from their keys.
    private func registerRebindableHotkeys() {
        alwaysOnHotKeyRefs.forEach { UnregisterEventHotKey($0) }
        alwaysOnHotKeyRefs.removeAll()
        guard ShortcutStore.isEnabled() else { return }
        var unavailable: [String] = []
        // Show/hide has its own registration (`registerToggleHotkey`).
        for entry in ShortcutCatalog.all where entry.scope == .anytime && entry.isRebindable && entry.id != "toggle" {
            guard let binding = entry.binding, let id = entry.hotKeyID else { continue }
            if let ref = registerHotKey(binding, id: id) {
                alwaysOnHotKeyRefs.append(ref)
            } else {
                unavailable.append(binding.label)
            }
        }
        if !unavailable.isEmpty {
            // Another app owns the combination. Say so — otherwise the key just
            // does nothing and there is no way to tell why.
            STTService.shared.warningMessage =
                "\(unavailable.joined(separator: ", ")) \(unavailable.count == 1 ? "is" : "are") in use by another app. Pick a different key in Settings › Shortcuts."
        }
    }

    /// ⌥⌘1–5 and friends take keys from every other app while registered, so
    /// they exist only for the length of a meeting.
    private func setMeetingHotkeysRegistered(_ registered: Bool) {
        meetingHotKeyRefs.forEach { UnregisterEventHotKey($0) }
        meetingHotKeyRefs.removeAll()
        guard registered, ShortcutStore.isEnabled() else { return }
        let modifiers = UInt32(optionKey | cmdKey)
        var keys: [(UInt32, UInt32)] = MeetingShortcut.refineKeyCodes.enumerated().map { (UInt32(11 + $0.offset), $0.element) }
        keys.append((10, MeetingShortcut.alternatesKeyCode))
        for (id, keyCode) in keys {
            if let ref = registerHotKey(ShortcutBinding(keyCode: keyCode, carbonModifiers: modifiers, keyLabel: ""), id: id) {
                meetingHotKeyRefs.append(ref)
            }
        }
        // Answer now, note, copy, pause and glance follow the user's keys.
        for entry in ShortcutCatalog.all where entry.scope == .meeting && entry.isRebindable {
            guard let binding = entry.binding, let id = entry.hotKeyID,
                  let ref = registerHotKey(binding, id: id) else { continue }
            meetingHotKeyRefs.append(ref)
        }
        // The user's own shortcuts. A shortcut with no key, or whose key another
        // app owns, is skipped — the Settings row says which.
        for entry in ShortcutCatalog.all where entry.isCustom {
            guard let id = entry.hotKeyID, let binding = CustomShortcutStore.shortcut(id: entry.id)?.binding,
                  let ref = registerHotKey(binding, id: id) else { continue }
            meetingHotKeyRefs.append(ref)
        }
    }

    /// ⌥⌘T switches the capture panel's tab and gives it the keyboard —
    /// without leaving the editor the user is typing in. It takes the key from
    /// other apps, so it exists only while the panel is open. (⌥⌘J / ⌥⌘K, which
    /// scroll it, are `refreshScrollHotkeys`.)
    private func setCapturePanelHotkeysRegistered(_ registered: Bool) {
        capturePanelHotKeyRefs.forEach { UnregisterEventHotKey($0) }
        capturePanelHotKeyRefs.removeAll()
        guard registered, ShortcutStore.isEnabled() else { return }
        let modifiers = UInt32(optionKey | cmdKey)
        let keys: [(UInt32, UInt32)] = [(24, MeetingShortcut.panelTabKeyCode)]
        for (id, keyCode) in keys {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: 0x4D464D53, id: id)
            if RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                capturePanelHotKeyRefs.append(ref)
            }
        }
    }

    /// ⌥⌘G. Not in a meeting: opens the start check, and a second press starts
    /// it. In a meeting: asks to end it, and a second press inside three
    /// seconds does.
    func startOrStopMeetingFromShortcut() {
        guard STTService.shared.isListening else {
            StopMeetingConfirmation.shared.disarm()
            NotificationCenter.default.post(name: .startMeetingShortcutPressed, object: nil)
            return
        }
        if StopMeetingConfirmation.shared.request() {
            ShortcutFeedback.shared.show("Meeting ended", systemImage: "stop.circle.fill")
            (NSApp.delegate as? AppDelegate)?.meetingPipeline.finish()
            return
        }
        // The question is drawn in the overlay, so it has to be on screen.
        revealOverlay()
        ShortcutFeedback.shared.show("Press \(MeetingShortcut.startStopLabel) again to end the meeting",
                                     systemImage: "stop.circle", duration: StopMeetingConfirmation.window)
    }

    /// ⌥⌘/: opens or closes the cheat sheet inside the overlay.
    func toggleShortcutCheatSheet() {
        let sheet = ShortcutCheatSheetState.shared
        if !sheet.isPresented { revealOverlay() }
        sheet.isPresented.toggle()
    }

    /// Brings the transcript panel back, from a minimized pill or a hidden
    /// transcript, so a shortcut's answer has somewhere to be drawn.
    private func revealOverlay() {
        if isBarMinimized {
            transcriptHiddenByMinimize = true
            setBarMinimized(false)
        } else if !presentation.isTranscriptVisible {
            setTranscriptVisible(true)
        }
    }

    /// ⌥⌘C: copies the answer without touching the mouse, so it can be pasted
    /// into the meeting chat while the call stays in front.
    func copyAnswerFromShortcut() {
        if ResponseManager.shared.copyAnswerToPasteboard() {
            ShortcutFeedback.shared.show("Answer copied")
        } else {
            ShortcutFeedback.shared.show("No answer to copy yet", systemImage: "doc.on.doc")
        }
    }

    /// ⌥⌘B: key points instead of full answers. Same setting as the overlay's
    /// Glance button and Settings; they all read `isGlanceMode`.
    func toggleGlanceFromShortcut() {
        let defaults = UserDefaults.standard
        let enabled = !defaults.bool(forKey: "isGlanceMode")
        defaults.set(enabled, forKey: "isGlanceMode")
        ShortcutFeedback.shared.show(enabled ? "Glance mode on · key points only" : "Glance mode off",
                                     systemImage: "list.bullet.rectangle.fill")
    }

    /// ⌥⌘6: the next alternative answer, or asks for alternatives when there are none yet.
    func alternatesFromShortcut() {
        let response = ResponseManager.shared
        if !response.alternatives.isEmpty {
            response.cycleToNextAlternative()
        } else if response.canLoadAlternativesOnDemand {
            response.loadAlternativesForCurrentResponse()
            ShortcutFeedback.shared.show("Finding other answers", systemImage: "sparkles")
        } else {
            ShortcutFeedback.shared.show("No other answers for this one", systemImage: "square.stack.3d.up")
        }
    }

    /// ⌥⌘L: pause or resume listening.
    func togglePauseFromShortcut() {
        let stt = STTService.shared
        guard stt.isListening else { return }
        if stt.isPaused {
            stt.resumeListening()
            ShortcutFeedback.shared.show("Listening again", systemImage: "play.fill")
        } else {
            stt.pauseListening()
            ShortcutFeedback.shared.show("Paused · \(MeetingShortcut.pauseLabel) to resume", systemImage: "pause.fill")
        }
    }

    /// ⌥⌘T: gives the capture panel the keyboard, then switches its tab on
    /// later presses. The overlay is a non-activating panel, so the meeting
    /// app stays frontmost.
    func focusCapturePanel() {
        guard let panel, isCodePanelVisible else { return }
        if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
        ScreenCaptureViewModel.shared.cycleTab()
    }

    fileprivate func runRefineShortcut(_ index: Int) {
        let intents = InteractionIntent.available(for: ProfileManager.shared.activeProfile.meetingType)
        guard intents.indices.contains(index) else { return }
        ResponseManager.shared.generateIntentResponse(intent: intents[index])
    }

    /// A shortcut the user made: sends its prompt as a private note, which steers
    /// the answer on screen or asks a new question.
    func runCustomShortcut(slot: Int) {
        let list = CustomShortcutStore.all()
        guard list.indices.contains(slot) else { return }
        let shortcut = list[slot]
        let response = ResponseManager.shared
        guard response.canSendNote else {
            ShortcutFeedback.shared.show("“\(shortcut.name)” can’t run right now", systemImage: "exclamationmark.circle")
            return
        }
        revealOverlay()
        response.sendNote(shortcut.prompt)
        ShortcutFeedback.shared.show(shortcut.name, systemImage: "sparkles")
    }

    /// The panel is non-activating: it takes the keyboard without pulling the
    /// meeting app out of focus, so typing a note never shows on a shared screen.
    func focusAnswerNote() {
        guard let panel else { return }
        if isBarMinimized || !presentation.isTranscriptVisible { setTranscriptVisible(true) }
        panel.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .answerNoteFocusRequested, object: nil)
    }

    private func moveOverlay(direction: UInt32) {
        guard let panel, let collapsedBarFrame else { return }
        var frame = collapsedBarFrame
        let step: CGFloat = 40
        switch direction {
        case 3: frame.origin.x -= step
        case 4: frame.origin.x += step
        case 5: frame.origin.y += step
        case 6: frame.origin.y -= step
        default: return
        }
        self.collapsedBarFrame = OverlayWindowLayout.constrainedBarFrame(frame, within: activeVisibleFrame(for: panel))
        reconcilePanelFrame()
    }

    private func logWindowState(_ reason: String) {
        guard let panel else { return }
        let frame = NSStringFromRect(panel.frame)
        AppLogger.ui.info(
            "Unified overlay [\(reason, privacy: .public)] frame=\(frame, privacy: .public) transcriptVisible=\(self.presentation.isTranscriptVisible) ignoresMouse=\(panel.ignoresMouseEvents)"
        )
    }
}

/// `overlaySizePreset`: the width of the single-column overlay and the bar.
enum OverlaySizePreset: String, CaseIterable, Identifiable {
    case standard, wide

    var id: String { rawValue }
    static let storageKey = "overlaySizePreset"

    var title: String {
        switch self {
        case .standard: "Standard"
        case .wide: "Wide"
        }
    }

    var width: CGFloat { OverlayWindowLayout.presetWidth(self) }

    /// Standard or Wide. Anything else, including a saved "compact" from an
    /// older version, is Standard.
    static func resolve(stored: String?, backingScaleFactor: CGFloat?) -> OverlaySizePreset {
        if let stored, let preset = OverlaySizePreset(rawValue: stored) { return preset }
        return .standard
    }

    static func current(defaults: UserDefaults = .standard, screen: NSScreen? = nil) -> OverlaySizePreset {
        resolve(
            stored: defaults.string(forKey: storageKey),
            backingScaleFactor: (screen ?? NSScreen.main)?.backingScaleFactor
        )
    }
}

enum OverlayWindowLayout {
    /// The bar's tallest row is the 36pt logo/settings-icon hit target, plus
    /// `ControlBarView`'s own 4pt top/bottom padding — 44pt total. The native
    /// panel is locked to exactly this height (`lockPanelSize`), and
    /// `UnifiedView` top-aligns its content, so any excess here is not
    /// absorbed anywhere — it shows up as visible empty glass below the row
    /// of buttons. This was previously 56, 12pt taller than the bar ever drew.
    static let barHeight: CGFloat = 36
    static let refinedPillHeight: CGFloat = 34
    static let refinedBarHeight: CGFloat = 40
    static let minimizedBarHeight: CGFloat = 36
    /// Idle pill: logo + expand, two 28 pt circles with 4 pt insets all round.
    /// It used to be 96, which left ~25 pt of empty glass around the two
    /// circles and made the pill read as an oval.
    static let minimizedWidth: CGFloat = 4 + 28 + 4 + 28 + 4
    /// Live pill: logo, recording dot, elapsed time (up to "1:23:45"), stop and
    /// expand. At the idle width these overflowed both edges — the logo was
    /// clipped and the expand button was pushed off the panel entirely, so a
    /// minimized meeting could not be brought back. Includes the pause button
    /// and the hairline divider before it.
    static let minimizedLiveWidth: CGFloat = 220

    static func minimizedWidth(isLive: Bool) -> CGFloat {
        isLive ? minimizedLiveWidth : minimizedWidth
    }
    static let bannerHeight: CGFloat = 50
    static let refinedBannerHeight: CGFloat = 44
    /// The full labelled toolbar needs room for the active Meeting state (the
    /// stop action and elapsed time are wider than its idle state). This is a
    /// comfortable default; smaller windows adapt their toolbar and columns.
    /// One standard width for the bar and the overlay: showing or hiding
    /// the transcript grows the panel downward only, and the bar keeps the
    /// same full labels in both states.
    static let defaultWidth: CGFloat = 880
    static let barOnlyWidth: CGFloat = defaultWidth
    /// The live bar with the transcript hidden: logo, status capsule, Answer,
    /// Screen, Hide, "···", Stop and collapse, measured at ~737pt with the
    /// default keys, plus room for a longer custom Hide key.
    static let liveBarOnlyWidth: CGFloat = standardWidth
    /// The overlay with one column (the transcript folded to a ticker): the
    /// answer alone needs no more than the bar's width. Two columns (the
    /// transcript beside the answer) take the standard width.
    static let singleColumnWidth: CGFloat = standardWidth
    /// Width presets (`overlaySizePreset`): the single-column overlay and the
    /// bar alone, idle or live, all take the same width, so showing or hiding
    /// the answer never moves the bar's buttons.
    static let compactWidth: CGFloat = 600
    static let standardWidth: CGFloat = 640
    static let wideWidth: CGFloat = 760
    /// The bar's tallest-needed content must fit this; see `ControlBarFitTests`.
    static let smallestPresetWidth: CGFloat = compactWidth

    static func presetWidth(_ preset: OverlaySizePreset) -> CGFloat {
        switch preset {
        case .standard: standardWidth
        case .wide: wideWidth
        }
    }
    /// The idle bar alone: logo, Start, Show Transcript, the profile chip
    /// (name capped at 96pt), settings and collapse, measured at ~738pt.
    /// The single-column overlay's width, so showing or hiding the answer
    /// panel never moves the bar's buttons.
    static let idleBarOnlyWidth: CGFloat = standardWidth
    static let defaultHeight: CGFloat = 580
    /// Floor when there is content: a transcript or a short answer should not
    /// claim an entire desktop-height overview. It grows from here as real
    /// rows accumulate (it used to be 360, which left a blank band).
    static let transcriptOnlyHeight: CGFloat = 220
    /// A live meeting's own layout: the bar, the empty-answer card or a short
    /// answer, the 22pt chips row and the composer measure about 282pt (logged
    /// from a real run with 26pt chips: 286). The panel opens at this so it never
    /// has to grow when speech starts.
    static let liveMeetingHeight: CGFloat = 292
    static let transcriptOnlyMaximumHeight: CGFloat = 520
    /// Extra room, about one line of transcript, added whenever the transcript
    /// grows the panel.
    static let transcriptGrowthHeadroom: CGFloat = 28
    static let codeExpandedHeight: CGFloat = 860
    static let codeLoadingWithTranscriptHeight: CGFloat = 540
    static let codeLoadingHeight: CGFloat = 320
    /// Transcript open but nothing said yet — enough for the empty state and no
    /// more, so an idle overlay isn't a large blank pane over the user's meeting.
    static let idleHeight: CGFloat = 220
    /// Bar, transcript header, one live line, the action chips, and the
    /// composer with its screenshot row: the least that shows all of it.
    static let attachmentComposerHeight: CGFloat = 440
    /// Code panel with no transcript above it.
    /// Toolbar, resize handle, result header and breathing room around the
    /// user's chosen Screen insight content height.
    static func codeOnlyHeight(contentHeight: Double) -> CGFloat {
        let preferred = contentHeight > 0
            ? CGFloat(contentHeight)
            : CodePanelResizeBehavior.defaultHeight
        return max(preferred, CodePanelResizeBehavior.minimumFitHeight) + codeOnlyChrome
    }
    /// Toolbar, handle and header around the panel body when there is no transcript.
    static let codeOnlyChrome: CGFloat = 180
    /// With a transcript above, the conversation keeps room for itself: the
    /// window is at least `codeExpandedHeight`, and grows past it only when
    /// the panel's content needs more than the room that leaves.
    static let codeWithTranscriptChrome: CGFloat = 340
    static func codeWithTranscriptHeight(contentHeight: Double) -> CGFloat {
        max(codeExpandedHeight, CGFloat(contentHeight) + codeWithTranscriptChrome)
    }
    /// Below 900pt the toolbar keeps the primary action labelled and renders
    /// secondary actions as accessible icons. Content columns stack below 600pt.
    static var minWidth: CGFloat {
        // Refined, one column: the width is the user's to drag, from the size
        // preset (the old fixed width) up to `maxWidth`.
        if let resizable = refinedSingleColumnMinWidth { return min(resizable, 880) }
        return 880
    }

    /// The preset width when the overlay is Refined and one column, else nil.
    static var refinedSingleColumnMinWidth: CGFloat? {
        let defaults = UserDefaults.standard
        guard OverlayLayoutStyle.current == .refined,
              defaults.string(forKey: "overlayTranscriptMode") != "column" else { return nil }
        return OverlaySizePreset.current().width
    }
    /// The standard width is also the smallest; users may widen it a little,
    /// by dragging the edge or with Settings › Panel Width. Far wider only
    /// stretched the bar with empty space.
    static let maxWidth: CGFloat = 1_040
    /// Smallest safe expanded surface: 44pt control bar + 200pt overlay body
    /// + 16pt breathing room. Keeping this below the actual SwiftUI content
    /// minimum let the body draw under the bar during a live resize.
    static let minHeight: CGFloat = 260
    /// Absolute ceiling for very tall displays. The practical limit is
    /// `maximumHeight(within:)`: a share of the screen, so the overlay leaves
    /// the call visible on a laptop without being cramped on a large monitor.
    static let maxHeight: CGFloat = 1_000
    /// Share of the screen's usable height the overlay may grow to. Both
    /// columns scroll, so past this the window stops growing.
    static let maxScreenHeightFraction: CGFloat = 0.9
    static let screenMargin: CGFloat = 20
    /// Shared duration for the native panel resize and SwiftUI content
    /// transition when transcript visibility changes.
    static let frameAnimationDuration: TimeInterval = 0.28

    static func availableWidth(within visibleFrame: NSRect) -> CGFloat {
        max(1, visibleFrame.width - screenMargin * 2)
    }

    static func availableHeight(within visibleFrame: NSRect) -> CGFloat {
        max(1, visibleFrame.height - screenMargin * 2)
    }

    /// Ceiling for the transcript and ordinary answers: half the screen, and
    /// never more than 520, so the call underneath stays in view. Only a long
    /// current answer uses `maximumHeight(within:)`.
    static let compactMaximumCeiling: CGFloat = 520
    static func compactMaximumHeight(within visibleFrame: NSRect) -> CGFloat {
        min(
            maximumHeight(within: visibleFrame),
            compactMaximumCeiling,
            max(minHeight, (visibleFrame.height * 0.5).rounded(.down))
        )
    }

    static func maximumHeight(within visibleFrame: NSRect) -> CGFloat {
        min(
            maxHeight,
            (visibleFrame.height * maxScreenHeightFraction).rounded(.down),
            availableHeight(within: visibleFrame)
        )
    }

    /// A manual resize establishes a new baseline. Only subsequent content
    /// adds height; shorter partial revisions must not make the window jump.
    static func growingHeight(baselinePanel: CGFloat, baselineContent: CGFloat, content: CGFloat) -> CGFloat {
        min(maxHeight, baselinePanel + max(0, content - baselineContent))
    }

    static func boundedAutomaticHeight(_ proposed: CGFloat, hasResponse: Bool, hasScreenInsight: Bool) -> CGFloat {
        hasResponse || hasScreenInsight ? proposed : min(proposed, transcriptOnlyMaximumHeight)
    }

    static func cornerRadius(transcriptVisible: Bool, isMinimized: Bool) -> CGFloat {
        if !transcriptVisible {
            return isMinimized ? minimizedBarHeight / 2 : barHeight / 2
        }
        return isMinimized ? minimizedBarHeight / 2 : panelCornerRadius
    }

    /// One surface: the rounded panel itself, no nested card inside it.
    static let panelCornerRadius: CGFloat = 18

    static func visibleBarHeight(isMinimized: Bool, isRefined: Bool = OverlayLayoutStyle.current == .refined) -> CGFloat {
        if isMinimized { return minimizedBarHeight }
        return isRefined ? refinedBarHeight : barHeight
    }

    static func collapsedSize(isMinimized: Bool, hasBanner: Bool, isLive: Bool = false) -> NSSize {
        NSSize(
            width: isMinimized ? minimizedWidth(isLive: isLive) : defaultWidth,
            height: collapsedHeight(isMinimized: isMinimized, hasBanner: hasBanner)
        )
    }

    static func constrainedCollapsedSize(
        _ proposed: NSSize,
        isMinimized: Bool,
        hasBanner: Bool,
        isLive: Bool = false,
        within visibleFrame: NSRect,
        fixedWidth: CGFloat? = nil
    ) -> NSSize {
        if isMinimized {
            return collapsedSize(isMinimized: true, hasBanner: hasBanner, isLive: isLive)
        }
        return NSSize(
            width: fixedWidth.map { min($0, availableWidth(within: visibleFrame)) }
                ?? min(max(proposed.width, minWidth), min(maxWidth, availableWidth(within: visibleFrame))),
            height: collapsedHeight(isMinimized: false, hasBanner: hasBanner)
        )
    }

    static func collapsedHeight(isMinimized: Bool, hasBanner: Bool, isRefined: Bool = OverlayLayoutStyle.current == .refined) -> CGFloat {
        // The minimized pill has no room for a banner; it shows an attention
        // badge instead, so no banner height is reserved while collapsed.
        let banner = isRefined ? refinedBannerHeight : bannerHeight
        return visibleBarHeight(isMinimized: isMinimized, isRefined: isRefined) + (hasBanner && !isMinimized ? banner : 0)
    }

    /// The panel may never be taller than what `UnifiedView` actually draws, and
    /// `UnifiedView` draws the expanded surface only while the transcript is
    /// visible — a report included, since it renders inside `OverlayView`.
    ///
    /// Expanding on `hasReport` alone is what produced the invisible window: stop
    /// the meeting and the report publisher and `MeetingPipeline.stop`'s hide request
    /// both land on the main run loop, so the hide could win. SwiftUI then drew
    /// only the 56pt bar while the panel stayed 640pt tall, and every click in the
    /// transparent remainder was swallowed instead of reaching the app below.
    static func shouldExpand(transcriptVisible: Bool, hasReport: Bool) -> Bool {
        transcriptVisible
    }

    /// The width older builds wrote when settings were reset. It was never a
    /// choice the user made, so it is read as "no saved width" instead of
    /// pinning the bar to a size too narrow for its labels.
    static let legacyResetWidth: CGFloat = 820

    static func preferredWidth(saved: Double) -> CGFloat {
        let width = CGFloat(saved)
        guard width >= minWidth, width <= maxWidth, width != legacyResetWidth else { return defaultWidth }
        return width
    }

    static func preferredHeight(saved: Double, fallback: CGFloat) -> CGFloat {
        let height = CGFloat(saved)
        guard height >= minHeight, height <= maxHeight else { return fallback }
        return height
    }

    /// `fixedWidth`: one-column overlays keep one width; only the height resizes.
    static func constrainedExpandedSize(_ proposed: NSSize, within visibleFrame: NSRect, fixedWidth: CGFloat? = nil) -> NSSize {
        NSSize(
            width: fixedWidth.map { min($0, availableWidth(within: visibleFrame)) }
                ?? min(max(proposed.width, minWidth), min(maxWidth, availableWidth(within: visibleFrame))),
            height: min(
                max(proposed.height, minHeight),
                maximumHeight(within: visibleFrame)
            )
        )
    }

    static func initialBarFrame(within visibleFrame: NSRect, width: CGFloat, height: CGFloat) -> NSRect {
        // A compact bar is a real small panel, while the normal bar retains the
        // wider readable-control minimum. This prevents transparent side areas.
        let fittedWidth = min(
            width < minWidth ? width : max(width, minWidth),
            availableWidth(within: visibleFrame)
        )
        return NSRect(
            x: visibleFrame.midX - fittedWidth / 2,
            y: visibleFrame.maxY - height - screenMargin,
            width: fittedWidth,
            height: height
        )
    }

    static func expandedFrame(from barFrame: NSRect, within visibleFrame: NSRect, width: CGFloat = defaultWidth, height: CGFloat,
                              minimumWidth: CGFloat = minWidth) -> NSRect {
        let maximumHeight = maximumHeight(within: visibleFrame)
        let fittedHeight = min(max(height, minHeight), maximumHeight)
        let width = min(max(width, minimumWidth), min(maxWidth, availableWidth(within: visibleFrame)))
        let top = min(barFrame.maxY, visibleFrame.maxY - screenMargin)
        let originY = max(visibleFrame.minY + screenMargin, top - fittedHeight)
        // Centre on the bar rather than pinning its leading edge. Now that the
        // collapsed pill is narrower than the expanded panel, left-anchoring made
        // the transcript unfold sideways off one edge of the bar; `collapsedFrame`
        // already preserves the centre, so matching it here keeps expand and
        // collapse symmetric. Identical to the old behaviour at equal widths.
        let originX = min(
            max(barFrame.midX - width / 2, visibleFrame.minX + screenMargin),
            visibleFrame.maxX - screenMargin - width
        )
        return NSRect(x: originX, y: originY, width: width, height: fittedHeight)
    }

    static func constrainedExpandedFrame(_ frame: NSRect, within visibleFrame: NSRect, fixedWidth: CGFloat? = nil) -> NSRect {
        let size = constrainedExpandedSize(frame.size, within: visibleFrame, fixedWidth: fixedWidth)
        let width = size.width
        let height = size.height
        let top = min(frame.maxY, visibleFrame.maxY - screenMargin)
        let originY = max(visibleFrame.minY + screenMargin, top - height)
        let originX = min(
            max(frame.midX - width / 2, visibleFrame.minX + screenMargin),
            visibleFrame.maxX - screenMargin - width
        )
        return NSRect(x: originX, y: originY, width: width, height: height)
    }

    static func collapsedFrame(
        from currentFrame: NSRect,
        barHeight: CGFloat,
        barWidth: CGFloat? = nil,
        within visibleFrame: NSRect? = nil
    ) -> NSRect {
        let width = barWidth ?? currentFrame.width
        var collapsed = NSRect(
            x: currentFrame.midX - width / 2,
            y: currentFrame.maxY - barHeight,
            width: width,
            height: barHeight
        )
        if let visibleFrame {
            collapsed = constrainedBarFrame(collapsed, within: visibleFrame)
        }
        return collapsed
    }

    static func constrainedBarFrame(_ frame: NSRect, within visibleFrame: NSRect) -> NSRect {
        var result = frame
        result.origin.x = min(
            max(result.origin.x, visibleFrame.minX + screenMargin),
            visibleFrame.maxX - screenMargin - result.width
        )
        result.origin.y = min(
            max(result.origin.y, visibleFrame.minY + screenMargin),
            visibleFrame.maxY - screenMargin - result.height
        )
        return result
    }
}

enum ReportWindowLayout {
    static let preferredHeight: CGFloat = 640

    static func expandedFrame(from currentFrame: NSRect, within visibleFrame: NSRect) -> NSRect {
        let maximumHeight = max(OverlayWindowLayout.barHeight, visibleFrame.height - OverlayWindowLayout.screenMargin * 2)
        let targetHeight = min(max(currentFrame.height, preferredHeight), maximumHeight)
        let anchoredTop = min(currentFrame.maxY, visibleFrame.maxY - OverlayWindowLayout.screenMargin)
        var frame = currentFrame
        frame.size.height = targetHeight
        frame.origin.y = max(visibleFrame.minY + OverlayWindowLayout.screenMargin, anchoredTop - targetHeight)
        return frame
    }
}

extension UserDefaults {
    @objc dynamic var overlayWidth: Double { double(forKey: "overlayWidth") }
    @objc dynamic var overlayHeight: Double { double(forKey: "overlayHeight") }
    @objc dynamic var overlayOpacity: Double {
        let storedOpacity = object(forKey: "overlayOpacity") as? Double ?? OverlaySurface.defaultOpacity
        return min(max(storedOpacity, OverlaySurface.opacityRange.lowerBound), OverlaySurface.opacityRange.upperBound)
    }
    @objc dynamic var isStealthMode: Bool { bool(forKey: "isStealthMode") }
}
