import Foundation
import os.log
import Sentry

// MARK: - AppLogger

/// Privacy-safe structured logger using Apple's unified logging system.
/// Conversation content is NEVER logged — only metadata and operational events.
///
/// Thread safety rationale for `@unchecked Sendable`:
/// This type is stateless — it only holds `static let` logger instances which are
/// immutable after initialization. Apple's `Logger` is itself thread-safe.
public final class AppLogger: @unchecked Sendable {

    // MARK: - Subsystems

    public static let audio    = Logger(subsystem: AppConfig.bundleIdentifier, category: "Audio")
    public static let stt      = Logger(subsystem: AppConfig.bundleIdentifier, category: "STT")
    public static let ai       = Logger(subsystem: AppConfig.bundleIdentifier, category: "AI")
    public static let cache    = Logger(subsystem: AppConfig.bundleIdentifier, category: "Cache")
    public static let ui       = Logger(subsystem: AppConfig.bundleIdentifier, category: "UI")
    public static let security = Logger(subsystem: AppConfig.bundleIdentifier, category: "Security")
    public static let network  = Logger(subsystem: AppConfig.bundleIdentifier, category: "Network")
    public static let app      = Logger(subsystem: AppConfig.bundleIdentifier, category: "App")

    // MARK: - Trace IDs

    /// Generate a short trace ID for correlating log lines across a single request pipeline.
    public static func newTraceId() -> String {
        String(UUID().uuidString.prefix(8))
    }

    // MARK: - Convenience Logging

    /// Log an error and optionally post an in-app notification.
    public static func logError(
        _ error: Error,
        context: String,
        logger: Logger = AppLogger.app,
        file: String = #file,
        line: Int = #line
    ) {
        // NEVER log: API keys, conversation text, user identifiers
        let safeMessage = "\(context): \(error.localizedDescription)"
        logger.error("\(safeMessage, privacy: .public) [\(file.split(separator: "/").last ?? "", privacy: .public):\(line, privacy: .public)]")
        
        // Expected conditions (cancellation, connectivity, expired session,
        // missing offline model…) leave a breadcrumb so a later real defect
        // still shows what led up to it, but do not open an issue.
        guard SentryReportPolicy.shouldReport(error) else {
            let breadcrumb = Breadcrumb(level: .warning, category: "expected-error")
            breadcrumb.message = safeMessage
            SentrySDK.addBreadcrumb(breadcrumb)
            return
        }
        // One report per distinct failure per minute; the count of copies that
        // were dropped rides along on the one that goes out.
        guard let suppressedCopies = SentryReportThrottle.shared.admit(error) else { return }

        SentrySDK.capture(error: error) { scope in
            scope.setTag(value: context, key: "context")
            scope.setTag(value: String(file.split(separator: "/").last ?? ""), key: "file")
            scope.setTag(value: "\(line)", key: "line")
            scope.setExtra(value: safeMessage, key: "message")
            if suppressedCopies > 0 {
                scope.setExtra(value: suppressedCopies, key: "suppressed_duplicates")
            }
        }
    }

    /// Log a network request (without logging API keys or request body content).
    public static func logNetworkRequest(
        endpoint: String,
        statusCode: Int,
        durationMs: Int
    ) {
        AppLogger.network.info(
            "Request to \(endpoint, privacy: .public) → \(statusCode, privacy: .public) in \(durationMs, privacy: .public)ms"
        )
    }

    /// Log STT transcription metadata (not the actual transcript text).
    public static func logTranscription(
        latencyMs: Int,
        confidence: Float,
        language: String,
        isFinal: Bool
    ) {
        AppLogger.stt.debug(
            "Transcription: latency=\(latencyMs, privacy: .public)ms confidence=\(confidence, privacy: .public) lang=\(language, privacy: .public) final=\(isFinal, privacy: .public)"
        )
    }

    /// Log cache operations (key hash, not actual question text).
    public static func logCache(hit: Bool, keyHash: Int, latencyMs: Int) {
        AppLogger.cache.debug(
            "Cache \(hit ? "HIT" : "MISS", privacy: .public) key=\(keyHash, privacy: .public) latency=\(latencyMs, privacy: .public)ms"
        )
    }
}
