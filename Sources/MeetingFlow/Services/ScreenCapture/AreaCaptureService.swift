import AppKit
import CoreText
import ScreenCaptureKit

/// The screenshot stack: captures kept for the next question or for one
/// combined reading.
///
/// Every capture — area, window or full screen — is picked in the one overlay
/// (``CaptureSelectionController``). A capture taken in "add to stack" mode
/// (⌥⌘A, or Space in the overlay) lands here instead of being read at once.
/// From the stack the user either types a question in the composer, or reads
/// the whole stack as one screen (⌥⌘↩ or Analyze) — which is how a long
/// problem scrolled in three pieces becomes one problem, not three.
///
/// Grabbing pixels is free. Credits, cooldown and the hourly cap are checked
/// when the stack is *sent*, by ``CaptureBilling`` — the old code charged the
/// capture cooldown per grab, so a second quick grab for the same question was
/// refused.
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

    /// Adds an already-captured image to the stack.
    @discardableResult
    func append(_ image: CGImage) async -> Bool {
        guard !isFull else { return false }
        guard let base64 = await ScreenCaptureService.shared.imageToBase64(image) else {
            errorMessage = "That capture could not be prepared. Try again."
            return false
        }
        errorMessage = nil
        attachments.append(Attachment(
            base64JPEG: base64,
            thumbnail: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)),
            image: image
        ))
        return true
    }

    /// Why a capture is refused with no meeting running; nil during one. A
    /// screenshot only means something to a meeting, so nothing is grabbed.
    static var noMeetingReason: String? {
        STTService.shared.isListening ? nil : "Start a meeting first. Screenshots work during a meeting."
    }

    /// The same refusal for the control bar, where there is room for a few
    /// words and a sentence would push the buttons around.
    static let noMeetingNotice = "Start a meeting first"

    /// Reports a failure from the capture overlay where the composer shows it.
    func report(_ message: String) {
        errorMessage = message
    }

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

    /// Opens the capture overlay in "add to stack" mode (⌥⌘A, the composer's
    /// Add screenshot and its + tile).
    public func selectArea() {
        guard !isSelecting, !isFull else { return }
        ScreenCaptureViewModel.shared.beginCapture(stackOnly: true)
    }

    /// Marks the overlay as open or closed, so the composer and the phone can
    /// show that a capture is in progress.
    func setSelecting(_ selecting: Bool) {
        isSelecting = selecting
    }

    /// Captures the whole screen the overlay is on (the phone's Capture button,
    /// which cannot drag out an area), leaving out this app's own windows.
    public func captureFullScreen() {
        guard !isSelecting, !isFull else { return }
        if let reason = Self.noMeetingReason {
            errorMessage = reason
            return
        }
        if let reason = SubscriptionService.shared.visionUnavailableReason {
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
            if let reason = CaptureBilling.blockReason(for: .vision) {
                errorMessage = reason
                return
            }
            // The stack is only cleared once the question is actually sent: an
            // answer already generating used to swallow the screenshots silently.
            // Name the actual reason: offline, plan and credits all used to
            // read "wait for the current answer", even with nothing generating.
            if let reason = ResponseManager.shared.imageQuestionBlockReason() {
                errorMessage = reason
                return
            }
            guard ResponseManager.shared.askAboutImage(trimmed, imageBase64: combined, imageCount: attachments.count) else {
                errorMessage = "Wait for the current answer to finish, then send again."
                return
            }
            CaptureBilling.record(.vision)
            clear()
        } else if !trimmed.isEmpty {
            ResponseManager.shared.sendNote(trimmed)
        }
    }

    #if DEBUG
    func debugSetError(_ message: String?) { errorMessage = message }
    #endif

    private func capture(_ rect: CGRect, on screen: NSScreen) async {
        do {
            let image = try await Self.captureImage(rect, on: screen)
            await append(image)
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
