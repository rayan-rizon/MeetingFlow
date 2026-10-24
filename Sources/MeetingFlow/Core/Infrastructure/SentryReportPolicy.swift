import Foundation

// MARK: - SentryReportPolicy

/// Decides which failures are worth a Sentry issue.
///
/// Sentry is for defects. Almost everything `AppLogger.logError` sees is the
/// app working as designed on a bad day: the user cancelled a request, the
/// network dropped, the session expired, the microphone is unplugged, the
/// offline model is not installed. Each of those already has authored UI and
/// an os_log line; reporting them buried the real defects (the open issues were
/// ~90% cancellations, timeouts and 140-event copies of one missing model) and
/// made the issue list useless for telling whether a release was healthy.
public enum SentryReportPolicy {

    /// Connectivity failures — `URLSession` reports these for a flaky network,
    /// not for anything the app did.
    private static let connectivityCodes: Set<Int> = [
        NSURLErrorTimedOut,
        NSURLErrorNotConnectedToInternet,
        NSURLErrorNetworkConnectionLost,
        NSURLErrorCannotFindHost,
        NSURLErrorCannotConnectToHost,
        NSURLErrorDNSLookupFailed,
        NSURLErrorInternationalRoamingOff,
        NSURLErrorDataNotAllowed,
    ]

    /// `true` when the failure is a defect to investigate; `false` when it is an
    /// expected condition that is recorded as a breadcrumb instead.
    public static func shouldReport(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        // Authored for the UI ("Open Audio & Models to retry…"): a state the
        // user is told how to leave, not something the app got wrong.
        if error is RecoveryError { return false }

        if let appError = error as? AppError {
            return shouldReport(appError)
        }
        if let supabaseError = error as? SupabaseError {
            switch supabaseError {
            // A signed-out or expired session is a state, not a failure.
            case .notAuthenticated, .noRefreshToken: return false
            case .authFailed, .invalidURL, .networkError, .apiError: return true
            }
        }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            if nsError.code == NSURLErrorCancelled { return false }
            if connectivityCodes.contains(nsError.code) { return false }
        }
        return true
    }

    private static func shouldReport(_ error: AppError) -> Bool {
        switch error {
        // Connectivity, pacing and account state: the response is a message to
        // the user, never a code change.
        case .networkUnavailable, .timeout,
             .rateLimitExceeded, .modelOverloaded,
             .invalidAPIKey, .emailVerificationRequired, .planUpgradeRequired,
             .audioInputUnavailable, .audioPermissionDenied:
            return false
        // HTTP 0 is a transport failure (the same rule `requiresOfflineFallback`
        // uses); a real status code is the server saying something unexpected.
        case .requestFailed(let statusCode, _):
            return statusCode > 0
        // An on-device model that is missing or failed is the user's setup, and
        // is surfaced in Audio & Models.
        case .modelNotFound:
            return false
        case .transcriptionFailed, .contextWindowExceeded, .safetyFiltered,
             .apiResponseMalformed, .keychainAccessFailed, .databaseError,
             .cacheCorrupted, .hotkeyRegistrationFailed, .overlayCreationFailed:
            return true
        }
    }
}

// MARK: - SentryReportThrottle

/// Collapses a burst of the same failure into one report.
///
/// A retry loop reports every iteration: one missing Whisper model produced 140
/// events in three minutes, each one a separate capture. Keyed on the error
/// itself rather than on the call site, because the same failure is often
/// logged where it happens *and* again by the global `.errorOccurred` handler,
/// and those two reports are one defect.
public final class SentryReportThrottle: @unchecked Sendable {

    public static let shared = SentryReportThrottle()

    private let lock = NSLock()
    private var lastReported: [String: Date] = [:]
    private var suppressed: [String: Int] = [:]
    private let window: TimeInterval
    private let maxKeys: Int

    public init(window: TimeInterval = 60, maxKeys: Int = 64) {
        self.window = window
        self.maxKeys = maxKeys
    }

    /// Stable identity for an error: type, code and rendered description. The
    /// description is included because every `AppError` case with a payload
    /// shares a domain and several share an index.
    static func key(for error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain)|\(nsError.code)|\(error.localizedDescription)"
    }

    /// `nil` when this report should be dropped; otherwise the number of
    /// identical reports dropped since the last one that went out.
    public func admit(_ error: Error, now: Date = Date()) -> Int? {
        let key = Self.key(for: error)
        lock.lock()
        defer { lock.unlock() }

        if let last = lastReported[key], now.timeIntervalSince(last) < window {
            suppressed[key, default: 0] += 1
            return nil
        }

        if lastReported.count >= maxKeys {
            // Bounded: forget what has aged out, and if that frees nothing the
            // oldest entry goes. A leak here would be a slow one, in a
            // long-running menu-bar app.
            lastReported = lastReported.filter { now.timeIntervalSince($0.value) < window }
            if lastReported.count >= maxKeys, let oldest = lastReported.min(by: { $0.value < $1.value })?.key {
                lastReported[oldest] = nil
                suppressed[oldest] = nil
            }
            suppressed = suppressed.filter { lastReported[$0.key] != nil }
        }

        lastReported[key] = now
        return suppressed.removeValue(forKey: key) ?? 0
    }
}
