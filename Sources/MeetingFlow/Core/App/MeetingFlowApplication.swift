import AppKit
import Sentry

/// Records Objective-C exceptions before AppKit turns them into a crash.
///
/// macOS 27 terminates the process for any exception raised in the display cycle
/// (`-[NSApplication _crashOnException:]`), and the resulting crash report has no
/// message, so a layout crash could not be diagnosed from Sentry. The Objective-C
/// runtime lets us look at every exception at the moment it is thrown; the
/// name, reason and call stack are written to disk, and the next launch reports
/// them to Sentry. Most throws are caught and handled by the frameworks, so only
/// the latest few are kept.
enum ExceptionRecorder {

    private typealias Preprocessor = @convention(c) (AnyObject) -> AnyObject

    @_silgen_name("objc_setExceptionPreprocessor")
    private static func setPreprocessor(_ preprocessor: Preprocessor?) -> Preprocessor?

    private static let maxEntries = 6
    private static let lock = NSLock()
    nonisolated(unsafe) private static var recent: [String] = []

    /// Call once, before the application object is created.
    static func install() {
        _ = setPreprocessor { thrown in
            if let exception = thrown as? NSException { ExceptionRecorder.record(exception) }
            return thrown
        }
    }

    private static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MeetingFlow", isDirectory: true)
            .appendingPathComponent("recent-exceptions.txt")
    }

    private static func record(_ exception: NSException) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let frames = exception.callStackSymbols.prefix(14).joined(separator: "\n")
        let entry = "[\(stamp)] \(exception.name.rawValue): \(exception.reason ?? "no reason")\n\(frames)"
        lock.lock()
        recent.append(entry)
        if recent.count > maxEntries { recent.removeFirst(recent.count - maxEntries) }
        let text = recent.joined(separator: "\n\n")
        lock.unlock()
        guard let fileURL else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// Called on a normal quit: the throws recorded this run were handled.
    static func markCleanExit() {
        guard let fileURL else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Reports and clears what the previous run recorded. A run that quit normally
    /// removed its file, so a file still here means the app died after those throws.
    static func reportPreviousRun() {
        guard let fileURL, let text = try? String(contentsOf: fileURL, encoding: .utf8), !text.isEmpty else { return }
        try? FileManager.default.removeItem(at: fileURL)
        AppLogger.app.error("Previous run ended abnormally after exceptions: \(text.prefix(1500), privacy: .public)")
        guard SentrySDK.isEnabled else { return }
        let event = Event(level: .error)
        event.message = SentryMessage(formatted: "Previous run ended abnormally; last Objective-C exceptions")
        event.extra = ["exceptions": String(text.prefix(6000))]
        event.fingerprint = ["previous-run-exceptions", String(text.split(separator: "\n").first?.prefix(120) ?? "")]
        SentrySDK.capture(event: event)
    }
}
