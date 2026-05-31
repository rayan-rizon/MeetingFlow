import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

// MARK: - ScreenCaptureService

/// Captures screen content for code detection and screen context reading.
/// All captures exclude the app's own overlay (stealth-safe).
/// Gated to paid users only via SubscriptionService.
@MainActor
public final class ScreenCaptureService: ObservableObject {

    // MARK: - Singleton

    public static let shared = ScreenCaptureService()
    private init() {}

    // MARK: - Published State

    @Published public private(set) var isCapturing: Bool = false
    @Published public private(set) var lastCaptureBase64: String?
    @Published public private(set) var errorMessage: String?

    // MARK: - Configuration

    /// Maximum image dimension for cost-effective Gemini Vision calls.
    /// 1280px keeps quality high while limiting token cost (~260 tokens for a 1280×720 JPEG).
    private static let maxImageDimension: Int = 1280

    /// JPEG compression quality (0.0–1.0). 0.6 balances quality and size.
    private static let jpegQuality: CGFloat = 0.6

    // MARK: - Capture

    /// Captures the full screen, excluding the app's own overlay window.
    /// Returns a base64-encoded JPEG string, or nil if capture fails or user is on free plan.
    public func captureScreen() async -> String? {
        // Premium gate
        guard !SubscriptionService.shared.isFreePlan else {
            errorMessage = "Screen capture is available on Starter plan and above."
            AppLogger.ai.warning("Screen capture blocked — free plan user.")
            return nil
        }

        guard SubscriptionService.shared.canStartBillableRequest else {
            errorMessage = "Monthly AI credits exhausted. Upgrade to continue."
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

        // Deduct credits and record action immediately (optimistic)
        SubscriptionService.shared.addPendingCredits(Double(AppConfig.creditCostVision))
        SubscriptionService.shared.recordCapture()
        SubscriptionService.shared.recordAction("capture")

        guard let screenImage = await captureImage(rect: nil) else {
            errorMessage = "Screen capture failed. Check Screen Recording permissions."
            AppLogger.ai.error("ScreenCaptureKit screenshot capture returned nil")
            return nil
        }

        let base64 = imageToBase64(screenImage)
        lastCaptureBase64 = base64

        AppLogger.ai.info("Screen captured: \(screenImage.width)×\(screenImage.height) → base64 length: \(base64?.count ?? 0)")

        return base64
    }

    /// Captures a specific region of the screen.
    public func captureRegion(_ rect: CGRect) async -> String? {
        guard !SubscriptionService.shared.isFreePlan else {
            errorMessage = "Screen capture is available on Starter plan and above."
            return nil
        }

        isCapturing = true
        errorMessage = nil
        defer { isCapturing = false }

        guard let screenImage = await captureImage(rect: rect) else {
            errorMessage = "Region capture failed."
            return nil
        }

        let base64 = imageToBase64(screenImage)
        lastCaptureBase64 = base64
        return base64
    }

    // MARK: - Image Processing

    /// Resizes a CGImage to fit within maxDimension while preserving aspect ratio,
    /// then encodes as JPEG base64.
    public func imageToBase64(_ image: CGImage, maxDimension: Int? = nil) -> String? {
        let maxDim = maxDimension ?? Self.maxImageDimension
        let resized = resizeImage(image, maxDimension: maxDim)

        let bitmapRep = NSBitmapImageRep(cgImage: resized)
        guard let jpegData = bitmapRep.representation(
            using: .jpeg,
            properties: [.compressionFactor: Self.jpegQuality]
        ) else {
            AppLogger.ai.error("Failed to convert CGImage to JPEG")
            return nil
        }

        return jpegData.base64EncodedString()
    }

    /// Resizes image to fit within maxDimension, preserving aspect ratio.
    private func resizeImage(_ image: CGImage, maxDimension: Int) -> CGImage {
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

    /// Captures a screenshot using ScreenCaptureKit.
    /// If `rect` is provided, captures the intersecting region on the best matching display.
    private func captureImage(rect: CGRect?) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = targetDisplay(from: content.displays, for: rect) else {
                AppLogger.ai.error("ScreenCaptureKit found no capture display")
                return nil
            }

            let excludedApps = content.applications.filter { app in
                app.bundleIdentifier == Bundle.main.bundleIdentifier
            }
            let filter = SCContentFilter(
                display: display,
                excludingApplications: excludedApps,
                exceptingWindows: []
            )

            let configuration = SCStreamConfiguration()
            configuration.capturesAudio = false

            let displayBounds = CGDisplayBounds(display.displayID)
            if let rect {
                let captureRect = rect.intersection(displayBounds)
                guard !captureRect.isNull, !captureRect.isEmpty else {
                    AppLogger.ai.warning("Requested region does not intersect any display")
                    return nil
                }

                configuration.sourceRect = CGRect(
                    x: captureRect.origin.x - displayBounds.origin.x,
                    y: captureRect.origin.y - displayBounds.origin.y,
                    width: captureRect.width,
                    height: captureRect.height
                )
                configuration.width = max(1, Int(captureRect.width))
                configuration.height = max(1, Int(captureRect.height))
            } else {
                configuration.width = max(1, Int(displayBounds.width))
                configuration.height = max(1, Int(displayBounds.height))
            }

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
                errorMessage = "Capture failed: \(error.localizedDescription)"
            }
            
            return nil
        }
    }

    private func targetDisplay(from displays: [SCDisplay], for rect: CGRect?) -> SCDisplay? {
        guard !displays.isEmpty else { return nil }

        guard let rect else {
            if let mainScreen = NSScreen.main,
               let screenNumber = mainScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               let matching = displays.first(where: { $0.displayID == CGDirectDisplayID(screenNumber.uint32Value) }) {
                return matching
            }
            return displays.first
        }

        return displays.max { lhs, rhs in
            intersectionArea(rect, CGDisplayBounds(lhs.displayID)) < intersectionArea(rect, CGDisplayBounds(rhs.displayID))
        }
    }

    private func intersectionArea(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull, !intersection.isEmpty else { return 0 }
        return intersection.width * intersection.height
    }

    // MARK: - Permissions

    /// Checks if the app has Screen Recording permission.
    public var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Resets capture state.
    public func clearCapture() {
        lastCaptureBase64 = nil
        errorMessage = nil
    }
}
