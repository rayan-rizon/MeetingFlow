import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

// MARK: - ScreenCaptureService

/// Window capture and image encoding for the capture pipeline.
///
/// Holds no picker state any more: the window is chosen in the one capture
/// overlay (``CaptureSelectionController``) and passed in by id. Billing gates
/// live in ``CaptureBilling`` and apply to requests, not to grabbing pixels.
/// All captures exclude the app's own windows (stealth-safe).
@MainActor
public final class ScreenCaptureService: ObservableObject {

    public struct CaptureTarget: Identifiable, Equatable, Sendable {
        public let id: CGWindowID
        public let applicationName: String
        public let windowTitle: String
        public let bundleIdentifier: String
        public let windowSize: CGSize
        /// Set when another eligible window shares this one's display name, so
        /// two untitled windows of the same app don't both read as just the app
        /// name — which made the choice a coin flip.
        public var duplicateIndex: Int?

        public var displayName: String {
            windowTitle.isEmpty ? applicationName : windowTitle
        }

        /// Second line in the picker: the app, plus whatever it takes to tell
        /// this window apart from its siblings.
        public var detail: String {
            let dimensions = "\(Int(windowSize.width))×\(Int(windowSize.height))"
            guard let duplicateIndex else { return "\(applicationName) · \(dimensions)" }
            return "\(applicationName) · Window \(duplicateIndex) · \(dimensions)"
        }
    }

    // MARK: - Singleton

    public static let shared = ScreenCaptureService()
    private init() {}

    @Published public private(set) var errorMessage: String?

    // MARK: - Configuration

    // `nonisolated` because the encoding path that reads them runs off the main
    // actor; they are immutable constants, so there is nothing to isolate.

    /// Maximum uploaded image dimension. Captures are read for code, error
    /// text and small UI labels: at 1280px a Retina editor's 12pt code shrinks
    /// to ~7px glyphs and the model confuses `l`/`1` and `{`/`(`. 2048px keeps
    /// it legible; the proxy reserves and settles credits on the image the
    /// provider actually counted, so the larger image is billed for what it costs.
    nonisolated static let maxImageDimension: Int = 2048

    /// JPEG compression quality (0.0–1.0). Ringing at 0.6 smeared thin glyph
    /// strokes; image tokens depend on pixel size, not bytes, so the higher
    /// quality costs upload time only.
    nonisolated static let jpegQuality: CGFloat = 0.8

    // MARK: - Image Processing

    /// Resizes a CGImage to fit within maxDimension while preserving aspect ratio,
    /// then encodes as JPEG base64.
    ///
    /// Runs off the main actor. Encoding a full-resolution screenshot means a
    /// high-quality `CGContext` redraw of up to a few megapixels, a JPEG pass,
    /// then a base64 pass over the result — tens to hundreds of milliseconds,
    /// which on the main actor is a visible freeze in the overlay at exactly the
    /// moment the user is waiting on an answer. None of it touches actor state,
    /// so it belongs on a background executor.
    public func imageToBase64(_ image: CGImage, maxDimension: Int? = nil) async -> String? {
        let maxDim = maxDimension ?? Self.maxImageDimension
        return await Task.detached(priority: .userInitiated) {
            Self.encodeJPEGBase64(image, maxDimension: maxDim)
        }.value
    }

    /// The pure image work: resize, JPEG-encode, base64. No actor state, so it
    /// is `nonisolated` and safe to call from any executor.
    nonisolated static func encodeJPEGBase64(_ image: CGImage, maxDimension: Int) -> String? {
        let resized = resizeImage(image, maxDimension: maxDimension)

        let bitmapRep = NSBitmapImageRep(cgImage: resized)
        guard let jpegData = bitmapRep.representation(
            using: .jpeg,
            properties: [.compressionFactor: jpegQuality]
        ) else {
            AppLogger.ai.error("Failed to convert CGImage to JPEG")
            return nil
        }

        return jpegData.base64EncodedString()
    }

    /// Resizes image to fit within maxDimension, preserving aspect ratio.
    private nonisolated static func resizeImage(_ image: CGImage, maxDimension: Int) -> CGImage {
        let width = image.width
        let height = image.height

        // Skip resize if already within bounds
        guard width > maxDimension || height > maxDimension else { return image }

        let scale: CGFloat
        if width > height {
            scale = CGFloat(maxDimension) / CGFloat(width)
        } else {
            scale = CGFloat(maxDimension) / CGFloat(height)
        }

        let newWidth = Int(CGFloat(width) * scale)
        let newHeight = Int(CGFloat(height) * scale)

        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image // Fallback to original
        }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))

        return context.makeImage() ?? image
    }

    // MARK: - ScreenCaptureKit

    /// System chrome that is never a useful capture target. The Dock in
    /// particular passes the size test and showed up in the picker alongside
    /// real windows.
    nonisolated static let excludedBundleIdentifiers: Set<String> = [
        "com.apple.dock",
        "com.apple.notificationcenterui",
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.Spotlight",
        "com.apple.wallpaper.agent",
        "com.apple.WindowManager",
        "com.apple.screencaptureui"
    ]

    nonisolated static func isEligibleWindow(
        frame: CGRect,
        isOnScreen: Bool,
        ownerBundleIdentifier: String,
        currentBundleIdentifier: String
    ) -> Bool {
        isOnScreen
            && ownerBundleIdentifier != currentBundleIdentifier
            && !excludedBundleIdentifiers.contains(ownerBundleIdentifier)
            && frame.width >= 240
            && frame.height >= 160
    }

    /// Captures one window by id, resolved against a fresh shareable-content
    /// snapshot so an id recycled after a window closes cannot capture a stale
    /// target. The window is captured on its own: something dragged over it
    /// later is not in the picture.
    func captureWindowImage(id targetID: CGWindowID) async -> CGImage? {
        errorMessage = nil
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let ownBundleID = Bundle.main.bundleIdentifier ?? ""
            guard let window = content.windows.first(where: {
                $0.windowID == targetID
                    && Self.isEligibleWindow(
                        frame: $0.frame,
                        isOnScreen: $0.isOnScreen,
                        ownerBundleIdentifier: $0.owningApplication?.bundleIdentifier ?? "",
                        currentBundleIdentifier: ownBundleID
                    )
            }) else {
                errorMessage = "That window closed or is no longer shareable. Capture again."
                return nil
            }

            let filter = SCContentFilter(desktopIndependentWindow: window)

            let configuration = SCStreamConfiguration()
            configuration.capturesAudio = false
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = false
            // Bound the raw allocation as well as the encoded upload. A 6K
            // desktop-independent window should not create a short-lived
            // hundreds-of-megabytes bitmap before it is resized to the upload size.
            let requestedWidth = max(1, Int(window.frame.width * 2))
            let requestedHeight = max(1, Int(window.frame.height * 2))
            let rawScale = min(1.0, Double(Self.maxImageDimension) / Double(max(requestedWidth, requestedHeight)))
            configuration.width = max(1, Int(Double(requestedWidth) * rawScale))
            configuration.height = max(1, Int(Double(requestedHeight) * rawScale))

            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )
        } catch {
            AppLogger.ai.error("ScreenCaptureKit capture failed: \(error.localizedDescription)")
            
            // Provide user-friendly errors for common ScreenCaptureKit failures
            let nsError = error as NSError
            if nsError.domain == "com.apple.ScreenCaptureKit" {
                errorMessage = "Screen sharing is restricted. Please check Privacy & Security > Screen Recording."
            } else {
                errorMessage = ErrorPresentation.message(for: error, fallback: "Couldn’t capture the screen. Check Screen Recording access in System Settings, then try again.")
            }
            
            return nil
        }
    }

    // MARK: - Permissions

    /// Checks if the app has Screen Recording permission.
    public var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Resets capture state.
    public func clearCapture() {
        errorMessage = nil
    }

    public func clearSensitiveState() {
        errorMessage = nil
    }
}
