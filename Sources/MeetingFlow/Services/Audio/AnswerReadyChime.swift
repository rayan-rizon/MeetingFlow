import AppKit
import Foundation

// MARK: - AnswerReadyChime

/// A short, quiet tone announcing that an answer is ready while the overlay is
/// collapsed.
///
/// Opt-in, and off by default. The sound plays through the user's output
/// device, which in a meeting is usually headphones — but "usually" is not good
/// enough when the failure mode is an unexplained noise in someone else's call.
/// The visual cue on the control bar carries the same signal and always runs.
@MainActor
enum AnswerReadyChime {

    /// Rate-limits repeats. A burst of answers should not produce a burst of
    /// tones.
    private static var lastPlayedAt: Date?
    private static let minimumInterval: TimeInterval = 4

    static func play() {
        let now = Date()
        if let lastPlayedAt, now.timeIntervalSince(lastPlayedAt) < minimumInterval {
            return
        }
        lastPlayedAt = now

        // A system sound rather than a bundled asset: it respects the user's
        // alert-volume setting and output-device routing without extra work.
        NSSound(named: "Tink")?.play()
    }
}
