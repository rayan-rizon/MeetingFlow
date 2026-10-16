import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

struct ScreenCapturePayload {
    let base64JPEG: String
    let signature: CaptureSignature?
}

// MARK: - ScreenCaptureService

/// Captures screen content for code detection and screen context reading.
/// All captures exclude the app's own overlay (stealth-safe).
/// Gated to paid users only via SubscriptionService.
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

    // MARK: - Published State

    @Published public private(set) var isCapturing: Bool = false
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var availableTargets: [CaptureTarget] = []
    @Published public private(set) var selectedTarget: CaptureTarget?

    // MARK: - Configuration

    // `nonisolated` because the encoding path that reads them runs off the main
    // actor; they are immutable constants, so there is nothing to isolate.

    /// Maximum uploaded image dimension for cost-effective Luna vision calls.
    private nonisolated static let maxImageDimension: Int = 1280

    /// JPEG compression quality (0.0–1.0). 0.6 balances quality and size.
    private nonisolated static let jpegQuality: CGFloat = 0.6

    // MARK: - Capture

    /// Captures only the window the user explicitly selected. There is no
    /// display-level fallback: losing the target fails closed instead of
    /// uploading unrelated windows, notifications, or desktop content.
    public func captureScreen() async -> String? {
        await captureScreenPayload()?.base64JPEG
    }

    /// Captures and fingerprints the selected window in one pass. The signature
    /// is made from the original CGImage before JPEG/base64 encoding.
    func captureScreenPayload() async -> ScreenCapturePayload? {
        // Re-entrancy gate. This function suspends at `captureImage`, and the
        // cooldown, hourly-cap and credit checks below are all read *before*
        // `recordCapture()` runs after it — so a second invocation arriving in
        // that window passed every gate on the first one's pre-capture counters
        // and charged the user twice for one intent.
        guard !isCapturing else {
            AppLogger.ai.info("Screen capture already in progress — ignoring re-entrant request.")
            return nil
        }

        // Multimodal gate. Reads the plan's vision tier rather than testing for
        // the free plan by name: the server gates on the tier, and two places
        // deciding this differently is how `gemini_vision` ended up reachable
        // from a free account while `openai_vision` was blocked.
        guard SubscriptionService.shared.canUseVision else {
            errorMessage = SubscriptionService.shared.visionUnavailableReason
            AppLogger.ai.warning("Screen capture blocked — plan has no multimodal access.")
            return nil
        }

        guard SubscriptionService.shared.canStartBillableRequest else {
            errorMessage = SubscriptionService.shared.outOfCreditsMessage
            AppLogger.ai.warning("Screen capture blocked — credit limit reached.")
            return nil
        }

        // Cooldown check — prevents rapid-fire captures
        guard SubscriptionService.shared.canCapture else {
            // Compute remaining time from the plan-based capture cooldown
            let planIdx = max(0, min(SubscriptionService.shared.currentPlan?.sort_order ?? 0, AppConfig.screenCaptureCooldowns.count - 1))
            let cooldown = AppConfig.screenCaptureCooldowns[planIdx]
            errorMessage = "Screen capture on cooldown — ready in \(Int(cooldown))s."
            AppLogger.ai.info("Screen capture cooldown active.")
            return nil
        }

        // Hourly cap check — catches sustained abuse
        guard SubscriptionService.shared.canPerformAction("capture") else {
            errorMessage = "You've captured a lot this hour. Take a short break or upgrade."
            AppLogger.ai.warning("Screen capture blocked — hourly cap reached.")
            return nil
        }

        isCapturing = true
        errorMessage = nil

        defer { isCapturing = false }

        guard let target = selectedTarget else {
            errorMessage = "Choose the window you want Meeting Flow to analyze."
            return nil
        }

        guard let screenImage = await captureImage(targetID: target.id) else {
            errorMessage = errorMessage ?? "The selected window is no longer available. Choose it again."
            AppLogger.ai.error("ScreenCaptureKit screenshot capture returned nil")
            return nil
        }

        let signature = CaptureSignature(image: screenImage)
        guard let base64 = await imageToBase64(screenImage) else {
            errorMessage = "The selected window could not be encoded."
            return nil
        }
        SubscriptionService.shared.recordCapture()
        SubscriptionService.shared.recordAction("capture")
        AppLogger.ai.info("Selected window captured: \(screenImage.width)×\(screenImage.height)")

        return ScreenCapturePayload(base64JPEG: base64, signature: signature)
    }

    /// Captures a specific region of the screen.
    public func captureRegion(_ rect: CGRect) async -> String? {
        guard !isCapturing else {
            AppLogger.ai.info("Screen capture already in progress — ignoring re-entrant request.")
            return nil
        }

        guard SubscriptionService.shared.canUseVision else {
            errorMessage = SubscriptionService.shared.visionUnavailableReason
            return nil
        }

        isCapturing = true
        errorMessage = nil
        defer { isCapturing = false }

        guard let target = selectedTarget,
              let fullImage = await captureImage(targetID: target.id) else {
            errorMessage = "Region capture failed."
            return nil
        }

        let imageBounds = CGRect(x: 0, y: 0, width: fullImage.width, height: fullImage.height)
        let safeRect = rect.integral.intersection(imageBounds)
        guard !safeRect.isNull, !safeRect.isEmpty,
              let screenImage = fullImage.cropping(to: safeRect) else {
            errorMessage = "The selected region is outside the chosen window."
            return nil
        }

        let base64 = await imageToBase64(screenImage)
        return base64
    }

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

    public func refreshAvailableTargets() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let ownBundleID = Bundle.main.bundleIdentifier ?? ""
            availableTargets = content.windows.compactMap { window in
                guard let app = window.owningApplication,
                      Self.isEligibleWindow(
                        frame: window.frame,
                        isOnScreen: window.isOnScreen,
                        ownerBundleIdentifier: app.bundleIdentifier,
                        currentBundleIdentifier: ownBundleID
                      ) else { return nil }
                return CaptureTarget(
                    id: window.windowID,
                    applicationName: app.applicationName,
                    windowTitle: window.title ?? "",
                    bundleIdentifier: app.bundleIdentifier,
                    windowSize: window.frame.size
                )
            }
            .sorted {
                if $0.applicationName == $1.applicationName {
                    return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
                }
                return $0.applicationName.localizedCaseInsensitiveCompare($1.applicationName) == .orderedAscending
            }

            availableTargets = Self.numberingDuplicates(in: availableTargets)

            if let selectedTarget,
               !availableTargets.contains(where: { $0.id == selectedTarget.id }) {
                self.selectedTarget = nil
            }
            errorMessage = availableTargets.isEmpty
                ? "No shareable windows are open. Open the meeting or coding window and try again."
                : nil
        } catch {
            availableTargets = []
            errorMessage = "Window list unavailable. Check Privacy & Security > Screen Recording."
            AppLogger.ai.error("ScreenCaptureKit window discovery failed: \(error.localizedDescription)")
        }
    }

    /// Number windows that share a display name, so the picker never shows two
    /// rows a user cannot tell apart. Windows with a unique name are untouched.
    nonisolated static func numberingDuplicates(in targets: [CaptureTarget]) -> [CaptureTarget] {
        var counts: [String: Int] = [:]
        for target in targets {
            counts[target.displayName, default: 0] += 1
        }

        var seen: [String: Int] = [:]
        return targets.map { target in
            guard counts[target.displayName, default: 0] > 1 else { return target }
            let next = seen[target.displayName, default: 0] + 1
            seen[target.displayName] = next
            var numbered = target
            numbered.duplicateIndex = next
            return numbered
        }
    }

    public func selectTarget(_ target: CaptureTarget) {
        guard availableTargets.contains(where: { $0.id == target.id }) else { return }
        selectedTarget = target
        errorMessage = nil
    }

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

    /// Resolves the selected id against a fresh shareable-content snapshot, so
    /// an id recycled after a window closes cannot capture a stale target.
    private func captureImage(targetID: CGWindowID) async -> CGImage? {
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
                selectedTarget = nil
                errorMessage = "The selected window closed or is no longer shareable."
                return nil
            }

            let filter = SCContentFilter(desktopIndependentWindow: window)

            let configuration = SCStreamConfiguration()
            configuration.capturesAudio = false
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = false
            // Bound the raw allocation as well as the encoded upload. A 6K
            // desktop-independent window should not create a short-lived
            // hundreds-of-megabytes bitmap before it is resized to 1280px.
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
        selectedTarget = nil
        availableTargets = []
        errorMessage = nil
    }
}
