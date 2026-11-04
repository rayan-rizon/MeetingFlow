import Foundation

/// Decides when live audio is *persistently* arriving late, so the overlay can
/// say so once, quietly, and take it back when the device recovers.
///
/// Capture-to-processing lag is noisy on a healthy machine: one chunk of
/// scheduling jitter, a Spotlight burst or a page-in is normal. Only a backlog
/// that stays is worth a user's attention, and it must never flicker while the
/// user is mid-sentence. So:
///
/// - lag is judged per 5 s window by its *peak*;
/// - the hint appears only after 3 windows in a row exceed the threshold
///   (about 15 s of sustained lag);
/// - it clears only after 2 healthy windows in a row (about 10 s), so a machine
///   hovering around the threshold does not blink the chip on and off.
///
/// Windows mirrors this in `PipelineLagMonitor.cs`; keep the constants and the
/// state machine identical.
struct PipelineLagMonitor: Equatable, Sendable {
    /// Length of one judging window.
    static let windowSeconds: TimeInterval = 5
    /// Peak lag above which a window counts as behind real time. One chunk of
    /// jitter is normal; a backlog is not.
    static let behindLagSeconds: TimeInterval = AppConfig.audioPipelineLagWarningSeconds
    /// Consecutive behind windows before the hint shows.
    static let windowsToShow = 3
    /// Consecutive healthy windows before the hint clears.
    static let windowsToClear = 2

    /// What one finished window decided.
    struct Window: Equatable, Sendable {
        /// Worst lag seen in the window.
        let peak: TimeInterval
        /// Whether the window was behind real time.
        let isBehind: Bool
        /// Whether the hint turned on or off because of this window.
        let visibilityChanged: Bool
    }

    /// Whether the user should currently be told the device is falling behind.
    private(set) var isShowingHint = false

    private var windowStart: Date?
    private var windowPeak: TimeInterval = 0
    private var behindWindows = 0
    private var healthyWindows = 0

    /// Feed one chunk's capture-to-processing lag. Returns a verdict when this
    /// chunk closes a window, otherwise nil.
    mutating func record(lag: TimeInterval, at now: Date) -> Window? {
        guard let start = windowStart else {
            windowStart = now
            windowPeak = max(0, lag)
            return nil
        }

        let elapsed = now.timeIntervalSince(start)
        // Audio stopped for a while (pause, device switch). The old window says
        // nothing about now, and a stale peak must not count against the device.
        if elapsed >= Self.windowSeconds * 2 {
            windowStart = now
            windowPeak = max(0, lag)
            return nil
        }

        windowPeak = max(windowPeak, lag)
        guard elapsed >= Self.windowSeconds else { return nil }

        let peak = windowPeak
        let isBehind = peak > Self.behindLagSeconds
        windowStart = now
        windowPeak = 0

        let wasShowing = isShowingHint
        if isBehind {
            behindWindows += 1
            healthyWindows = 0
            if behindWindows >= Self.windowsToShow { isShowingHint = true }
        } else {
            healthyWindows += 1
            behindWindows = 0
            if healthyWindows >= Self.windowsToClear { isShowingHint = false }
        }
        return Window(peak: peak, isBehind: isBehind, visibilityChanged: wasShowing != isShowingHint)
    }

    /// A new meeting, a pause or a stop: nothing measured before applies.
    mutating func reset() {
        self = PipelineLagMonitor()
    }
}
