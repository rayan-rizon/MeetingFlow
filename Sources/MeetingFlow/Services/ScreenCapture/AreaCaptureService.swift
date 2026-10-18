import AppKit
import CoreText
import ScreenCaptureKit

/// "Select area": drag a rectangle anywhere on screen and attach just that
/// part to a question in the overlay's composer.
///
/// Window capture (⌥⌘S) reads a whole window the user chose earlier. This is
/// for the moment a question needs one chart, one error or one paragraph, not
/// the window around it. Only the dragged rectangle is captured, and the app's
/// own windows are excluded from it.
@MainActor
public final class AreaCaptureService: ObservableObject {
    public static let shared = AreaCaptureService()
    private init() {}

    public struct Attachment: Equatable, Identifiable {
        public let id = UUID()
        public let base64JPEG: String
        public let thumbnail: NSImage
        let image: CGImage

        public static func == (lhs: Attachment, rhs: Attachment) -> Bool { lhs.id == rhs.id }
    }

    /// Up to `maximumAttachments` captures go with the next question; they are
    /// sent as one numbered sheet (see `combinedImage`).
    public static let maximumAttachments = 4

    @Published public private(set) var attachments: [Attachment] = []
    /// The latest capture, for callers that show a single thumbnail.
    public var attachment: Attachment? { attachments.last }
    public var canAddAttachment: Bool { attachments.count < Self.maximumAttachments }
    @Published public private(set) var isSelecting = false
    @Published public private(set) var errorMessage: String?

    private var selector: AreaSelectionController?

    public func clear() {
        attachments = []
        errorMessage = nil
    }

    #if DEBUG
    /// Adds a capture without the screen, for renders and tests.
    func debugAddAttachment(_ image: CGImage) {
        let base64 = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:])?.base64EncodedString() ?? ""
        attachments.append(Attachment(base64JPEG: base64, thumbnail: NSImage(cgImage: image, size: .zero), image: image))
    }
    #endif

    public func remove(_ id: Attachment.ID) {
        attachments.removeAll { $0.id == id }
    }

    private var isFull: Bool {
        guard canAddAttachment else {
            errorMessage = "Up to \(Self.maximumAttachments) screenshots per question. Remove one to add another."
            return true
        }
        return false
    }

    /// Let the user drag out an area, capture it and keep it as the composer's attachment.
    public func selectArea() {
        guard !isSelecting, !isFull else { return }
        if let reason = Self.blockReason() {
            errorMessage = reason
            return
        }
        errorMessage = nil
        isSelecting = true
        let previous = NSWorkspace.shared.frontmostApplication
        let selector = AreaSelectionController()
        self.selector = selector
        selector.begin { [weak self] selection in
            guard let self else { return }
            self.selector = nil
            // Give focus back to the meeting app the user was in.
            if let previous, previous.bundleIdentifier != Bundle.main.bundleIdentifier {
                previous.activate()
            }
            guard let selection else {
                self.isSelecting = false
                return
            }
            Task { @MainActor in
                defer { self.isSelecting = false }
                await self.capture(selection.rect, on: selection.screen)
            }
        }
    }

    /// Captures the whole screen the overlay is on (the phone's Capture button,
    /// which cannot drag out an area), leaving out this app's own windows.
    public func captureFullScreen() {
        guard !isSelecting, !isFull else { return }
        if let reason = Self.blockReason() {
            errorMessage = reason
            return
        }
        errorMessage = nil
        let screen = NSApp.windows.first(where: { $0.isVisible && $0.level == .floating })?.screen ?? NSScreen.main
        guard let screen else { return }
        isSelecting = true
        Task { @MainActor in
            defer { self.isSelecting = false }
            await self.capture(screen.frame, on: screen)
        }
    }

    /// Sends a composed question: about the attached area when there is one,
    /// otherwise as a note or question. Shared by the overlay's composer and
    /// the phone, so both behave the same.
    public func sendComposed(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !attachments.isEmpty, let combined = combinedBase64() {
            ResponseManager.shared.askAboutImage(trimmed, imageBase64: combined, imageCount: attachments.count)
            clear()
        } else if !trimmed.isEmpty {
            ResponseManager.shared.sendNote(trimmed)
        }
    }

    /// The same gates as window capture: vision tier, credits, cooldown, hourly cap.
    static func blockReason() -> String? {
        let subscription = SubscriptionService.shared
        if !subscription.canUseVision { return subscription.visionUnavailableReason }
        if !subscription.canStartBillableRequest { return subscription.outOfCreditsMessage }
        if !subscription.canCapture { return "Screen capture is cooling down. Try again in a few seconds." }
        if !subscription.canPerformAction("capture") { return "You've captured a lot this hour. Take a short break or upgrade." }
        return nil
    }

    private func capture(_ rect: CGRect, on screen: NSScreen) async {
        do {
            let image = try await Self.captureImage(rect, on: screen)
            guard let base64 = await ScreenCaptureService.shared.imageToBase64(image) else {
                errorMessage = "That area could not be prepared. Try again."
                return
            }
            SubscriptionService.shared.recordCapture()
            SubscriptionService.shared.recordAction("capture")
            attachments.append(Attachment(base64JPEG: base64, thumbnail: NSImage(cgImage: image, size: rect.size), image: image))
            AppLogger.ai.info("Area captured: \(Int(rect.width), privacy: .public)×\(Int(rect.height), privacy: .public)")
        } catch {
            errorMessage = "Couldn't capture that area. Check Screen Recording permission in System Settings."
            AppLogger.ai.error("Area capture failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// One image for the vision request. A single capture is sent as it is;
    /// several are stacked top to bottom on one sheet, each with its number,
    /// because the answer route takes one image per request.
    func combinedBase64() -> String? {
        guard attachments.count > 1 else { return attachments.first?.base64JPEG }
        guard let sheet = Self.combinedImage(attachments.map(\.image)) else { return nil }
        let rep = NSBitmapImageRep(cgImage: sheet)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.75])?.base64EncodedString()
    }

    nonisolated static func combinedImage(_ images: [CGImage], maxWidth: CGFloat = 1600, gap: CGFloat = 24) -> CGImage? {
        guard !images.isEmpty else { return nil }
        let width = min(maxWidth, CGFloat(images.map(\.width).max() ?? 1))
        let scaled = images.map { image -> CGSize in
            let scale = min(1, width / CGFloat(image.width))
            return CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        }
        let height = scaled.reduce(0) { $0 + $1.height } + gap * CGFloat(images.count + 1)
        guard let context = CGContext(data: nil, width: Int(width + gap * 2), height: Int(height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width + gap * 2, height: height))
        // CoreGraphics counts y from the bottom: draw the first capture on top.
        var top = height - gap
        for (index, image) in images.enumerated() {
            let size = scaled[index]
            let rect = CGRect(x: gap, y: top - size.height, width: size.width, height: size.height)
            context.draw(image, in: rect)
            // The capture's number, so the question can refer to "the second one".
            let badge = CGRect(x: rect.minX + 8, y: rect.maxY - 36, width: 28, height: 28)
            context.setFillColor(CGColor(red: 1, green: 0.33, blue: 0, alpha: 1))
            context.fillEllipse(in: badge)
            let label = NSAttributedString(string: "\(index + 1)", attributes: [
                .font: NSFont.systemFont(ofSize: 16, weight: .bold), .foregroundColor: NSColor.white])
            let line = CTLineCreateWithAttributedString(label)
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            context.textPosition = CGPoint(x: badge.midX - bounds.width / 2, y: badge.midY - bounds.height / 2 - bounds.minY)
            CTLineDraw(line, context)
            top -= size.height + gap
        }
        return context.makeImage()
    }

    /// Captures `rect` (global AppKit coordinates) from the display it sits on,
    /// leaving out every window of this app.
    static func captureImage(_ rect: CGRect, on screen: NSScreen) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw AreaCaptureError.noDisplay
        }
        let ownBundleID = Bundle.main.bundleIdentifier
        let ownWindows = content.windows.filter { $0.owningApplication?.bundleIdentifier == ownBundleID }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = displayLocalRect(rect, screenFrame: screen.frame)
        let scale = screen.backingScaleFactor
        configuration.width = max(1, Int(rect.width * scale))
        configuration.height = max(1, Int(rect.height * scale))
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// AppKit's global space counts y up from the bottom of the main screen;
    /// ScreenCaptureKit's source rect counts y down from the display's top.
    nonisolated static func displayLocalRect(_ rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(x: rect.minX - screenFrame.minX,
               y: screenFrame.maxY - rect.maxY,
               width: rect.width,
               height: rect.height)
    }
}

enum AreaCaptureError: Error { case noDisplay }

// MARK: - Selection overlay

/// One dimmed, borderless window per screen. Drag to select; Escape or a
/// click without a drag cancels. The windows are hidden from screen sharing,
/// so people in the meeting never see the selection.
@MainActor
final class AreaSelectionController {
    struct Selection {
        let rect: CGRect
        let screen: NSScreen
    }

    private var windows: [NSWindow] = []
    private var completion: ((Selection?) -> Void)?

    func begin(_ completion: @escaping (Selection?) -> Void) {
        self.completion = completion
        for screen in NSScreen.screens {
            let window = SelectionWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.setFrame(screen.frame, display: false)
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.sharingType = .none
            window.hasShadow = false
            window.ignoresMouseEvents = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.onFinish = { [weak self, weak window] localRect in
                guard let self else { return }
                guard let localRect, let window else { return self.finish(nil) }
                self.finish(Selection(rect: window.convertToScreen(localRect), screen: screen))
            }
            window.contentView = view
            windows.append(window)
        }
        NSApp.activate(ignoringOtherApps: true)
        for window in windows { window.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        (windows.first { $0.frame.contains(mouse) } ?? windows.first)?.makeKey()
        NSCursor.crosshair.push()
    }

    private func finish(_ selection: Selection?) {
        guard let completion else { return }
        self.completion = nil
        NSCursor.pop()
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        completion(selection)
    }
}

private final class SelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    private var start: CGPoint?
    private var current: CGPoint?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }

    private var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y))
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
        // A click without a real drag is a cancel, not a 1×1 screenshot.
        guard let rect = selection, rect.width >= 12, rect.height >= 12 else { return onFinish?(nil) ?? () }
        onFinish?(rect)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } else { super.keyDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.32).setFill()
        bounds.fill()
        if let rect = selection {
            NSColor.clear.setFill()
            rect.fill(using: .copy)
            let border = NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 1.5
            NSColor(calibratedRed: 1, green: 0.333, blue: 0, alpha: 1).setStroke()
            border.stroke()
            drawLabel("\(Int(rect.width)) × \(Int(rect.height))", below: rect)
        } else {
            drawHint()
        }
    }

    private func drawHint() {
        let text = "Drag to select the area to ask about  ·  Esc to cancel" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        let pill = CGRect(x: bounds.midX - size.width / 2 - 18, y: bounds.maxY - 120, width: size.width + 36, height: size.height + 18)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        text.draw(at: CGPoint(x: pill.minX + 18, y: pill.minY + 9), withAttributes: attributes)
    }

    private func drawLabel(_ string: String, below rect: CGRect) {
        let text = string as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        let y = rect.minY - size.height - 12 > 0 ? rect.minY - size.height - 10 : rect.maxY + 6
        let pill = CGRect(x: rect.minX, y: y, width: size.width + 12, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        text.draw(at: CGPoint(x: pill.minX + 6, y: pill.minY + 2), withAttributes: attributes)
    }
}
