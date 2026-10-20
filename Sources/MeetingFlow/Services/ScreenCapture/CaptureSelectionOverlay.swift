import AppKit

// MARK: - Selection result

/// What the user picked in the capture overlay.
struct CaptureSelection {
    enum Target {
        /// A dragged rectangle, in global AppKit coordinates.
        case area(CGRect, NSScreen)
        /// One window, captured on its own even if something later covers it.
        case window(CGWindowID, name: String)
        /// The whole display.
        case fullScreen(NSScreen)
    }

    let target: Target
    /// Keep the shot for the next question instead of reading it now.
    let stackOnly: Bool
}

/// A window the pointer or Tab can land on.
struct CaptureCandidateWindow: Equatable {
    let id: CGWindowID
    /// Global AppKit coordinates (origin bottom-left of the main screen).
    let frame: CGRect
    let appName: String
    let title: String

    var displayName: String {
        title.isEmpty ? appName : "\(appName) — \(title)"
    }

    /// Windows that can be captured, frontmost first.
    ///
    /// `CGWindowListCopyWindowInfo` is the source because it returns windows in
    /// z-order, which is what makes "the window under the pointer" the one the
    /// user sees. Eligibility mirrors ``ScreenCaptureService/isEligibleWindow``:
    /// never this app's own windows, never system chrome, nothing tiny.
    static func onScreen() -> [CaptureCandidateWindow] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let mainHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let ownBundle = Bundle.main.bundleIdentifier ?? ""
        return info.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let number = entry[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { return nil }
            let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
            guard ScreenCaptureService.isEligibleWindow(
                frame: bounds, isOnScreen: true,
                ownerBundleIdentifier: bundle, currentBundleIdentifier: ownBundle
            ) else { return nil }
            let frame = CGRect(x: bounds.minX, y: mainHeight - bounds.maxY, width: bounds.width, height: bounds.height)
            return CaptureCandidateWindow(
                id: number,
                frame: frame,
                appName: entry[kCGWindowOwnerName as String] as? String ?? "Window",
                title: entry[kCGWindowName as String] as? String ?? ""
            )
        }
    }
}

// MARK: - Controller

/// The single capture picker: drag for an area, click for a window, or use the
/// keyboard for everything.
///
/// It replaced two pickers that did overlapping jobs — a window list in a
/// popover for ⌥⌘S and a drag overlay for ⌥⌘A — and that sent their results to
/// two different places. One dimmed, borderless window covers each screen; the
/// windows are hidden from screen sharing, so nobody in the meeting sees it.
///
/// Keys: Return captures the highlighted window (or the screen when none is
/// highlighted), F the full screen, Tab / ⇧Tab move between windows, Space
/// switches between "read now" and "add to stack", Esc cancels. Holding ⇧ when
/// you click or press Return also adds to the stack.
@MainActor
final class CaptureSelectionController {
    private var overlays: [CaptureSelectionView] = []
    private var windows: [NSWindow] = []
    private var completion: ((CaptureSelection?) -> Void)?

    private(set) var candidates: [CaptureCandidateWindow] = []
    var highlighted: CaptureCandidateWindow? { didSet { if oldValue != highlighted { redraw() } } }
    var stackOnly: Bool { didSet { redraw() } }
    /// Set by Tab so the pointer no longer moves the highlight until it moves.
    private var keyboardOwnsHighlight = false

    init(stackOnly: Bool) {
        self.stackOnly = stackOnly
    }

    func begin(_ completion: @escaping (CaptureSelection?) -> Void) {
        self.completion = completion
        candidates = CaptureCandidateWindow.onScreen()
        for screen in NSScreen.screens {
            let window = CaptureSelectionWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.setFrame(screen.frame, display: false)
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.sharingType = .none
            window.hasShadow = false
            window.ignoresMouseEvents = false
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = CaptureSelectionView(frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, controller: self)
            window.contentView = view
            windows.append(window)
            overlays.append(view)
        }
        NSApp.activate(ignoringOtherApps: true)
        for window in windows { window.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        (windows.first { $0.frame.contains(mouse) } ?? windows.first)?.makeKey()
        pointerMoved(to: mouse)
        NSCursor.crosshair.push()
        AppLogger.ui.info("Capture overlay opened: \(self.candidates.count) windows, \(NSScreen.screens.count) screens, stack=\(self.stackOnly)")
    }

    #if DEBUG
    /// `meetingflow://debug/capture-pick?target=window|full|area|cancel`.
    func debugFinish(_ target: String) {
        guard let screen = NSScreen.main else { return cancel() }
        switch target {
        case "window":
            highlighted = candidates.first
            finishWithHighlightedWindow(shift: false, fallbackScreen: screen)
        case "full":
            finishWithFullScreen(screen, shift: false)
        case "area":
            let frame = screen.frame
            finishWithArea(CGRect(x: frame.midX - 200, y: frame.midY - 120, width: 400, height: 240), on: screen, shift: false)
        default:
            cancel()
        }
    }
    #endif

    // MARK: Input

    func pointerMoved(to globalPoint: CGPoint) {
        keyboardOwnsHighlight = false
        highlighted = candidates.first { $0.frame.contains(globalPoint) }
    }

    func cycleWindows(backwards: Bool) {
        guard !candidates.isEmpty else { return }
        keyboardOwnsHighlight = true
        let current = highlighted.flatMap { window in candidates.firstIndex(of: window) }
        let next: Int
        if let current {
            next = (current + (backwards ? -1 : 1) + candidates.count) % candidates.count
        } else {
            next = backwards ? candidates.count - 1 : 0
        }
        highlighted = candidates[next]
    }

    func finishWithArea(_ rect: CGRect, on screen: NSScreen, shift: Bool) {
        finish(CaptureSelection(target: .area(rect, screen), stackOnly: stackOnly || shift))
    }

    func finishWithHighlightedWindow(shift: Bool, fallbackScreen: NSScreen) {
        if let window = highlighted {
            finish(CaptureSelection(target: .window(window.id, name: window.displayName), stackOnly: stackOnly || shift))
        } else {
            finish(CaptureSelection(target: .fullScreen(fallbackScreen), stackOnly: stackOnly || shift))
        }
    }

    func finishWithFullScreen(_ screen: NSScreen, shift: Bool) {
        finish(CaptureSelection(target: .fullScreen(screen), stackOnly: stackOnly || shift))
    }

    func cancel() { finish(nil) }

    private func finish(_ selection: CaptureSelection?) {
        guard let completion else { return }
        self.completion = nil
        NSCursor.pop()
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        overlays.removeAll()
        completion(selection)
    }

    private func redraw() {
        overlays.forEach { $0.needsDisplay = true }
    }
}

private final class CaptureSelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

// MARK: - View

final class CaptureSelectionView: NSView {
    private let screen: NSScreen
    /// Weak: the controller is released when the picker closes, and a late
    /// mouse or key event to a window on its way out must not reach it.
    private weak var controller: CaptureSelectionController?
    private var start: CGPoint?
    private var current: CGPoint?
    private var trackingArea: NSTrackingArea?

    init(frame: CGRect, screen: NSScreen, controller: CaptureSelectionController) {
        self.screen = screen
        self.controller = controller
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    private var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    /// A drag shorter than this is a click.
    private var isDragging: Bool {
        guard let rect = selection else { return false }
        return rect.width >= 12 && rect.height >= 12
    }

    override func mouseMoved(with event: NSEvent) {
        window?.makeKey()
        controller?.pointerMoved(to: NSEvent.mouseLocation)
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        let shift = event.modifierFlags.contains(.shift)
        if isDragging, let rect = selection, let window {
            controller?.finishWithArea(window.convertToScreen(rect), on: screen, shift: shift)
        } else if controller?.highlighted != nil {
            // A click on a window captures that window.
            controller?.finishWithHighlightedWindow(shift: shift, fallbackScreen: screen)
        } else {
            start = nil
            current = nil
            needsDisplay = true
        }
    }

    override func keyDown(with event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 53: controller?.cancel()                                                     // Esc
        case 36, 76: controller?.finishWithHighlightedWindow(shift: shift, fallbackScreen: screen) // Return / Enter
        case 48: controller?.cycleWindows(backwards: shift)                               // Tab
        case 49: controller?.stackOnly.toggle()                                           // Space
        case 3: controller?.finishWithFullScreen(screen, shift: shift)                    // F
        default: super.keyDown(with: event)
        }
    }

    // MARK: Drawing

    private static let accent = NSColor(calibratedRed: 1, green: 0.333, blue: 0, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.32).setFill()
        bounds.fill()

        if let rect = selection, isDragging {
            punch(rect)
            drawLabel("\(Int(rect.width)) × \(Int(rect.height))", near: rect)
        } else if let highlighted = controller?.highlighted, let window {
            let local = window.convertFromScreen(highlighted.frame)
            if local.intersects(bounds) {
                punch(local)
                drawLabel(highlighted.displayName, near: local)
            }
        }
        drawHint()
    }

    private func punch(_ rect: CGRect) {
        NSColor.clear.setFill()
        rect.fill(using: .copy)
        let border = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
        border.lineWidth = 2
        Self.accent.setStroke()
        border.stroke()
    }

    private func drawHint() {
        let mode = controller?.stackOnly == true ? "Add to stack" : "Read now"
        let text = "\(mode)   ·   Drag an area · Click a window · Tab windows · F full screen · Space switch mode · Esc" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        let pill = CGRect(x: bounds.midX - size.width / 2 - 18, y: bounds.maxY - 120, width: size.width + 36, height: size.height + 18)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        // The mode is the one thing that changes what happens next, so it is coloured.
        let modeRange = NSRange(location: 0, length: (mode as NSString).length)
        let attributed = NSMutableAttributedString(string: text as String, attributes: attributes)
        attributed.addAttribute(.foregroundColor, value: Self.accent, range: modeRange)
        attributed.draw(at: CGPoint(x: pill.minX + 18, y: pill.minY + 9))
    }

    private func drawLabel(_ string: String, near rect: CGRect) {
        let text = string as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        let y = rect.minY - size.height - 12 > 0 ? rect.minY - size.height - 10 : rect.maxY + 6
        let x = min(max(rect.minX, bounds.minX + 4), bounds.maxX - size.width - 16)
        let pill = CGRect(x: x, y: y, width: size.width + 12, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.78).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        text.draw(at: CGPoint(x: pill.minX + 6, y: pill.minY + 2), withAttributes: attributes)
    }
}
