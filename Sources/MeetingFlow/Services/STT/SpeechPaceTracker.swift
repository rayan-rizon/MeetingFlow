import Foundation
import MeetingFlowCore

/// Pace estimates use matching text/audio spans.
/// Cumulative drafts are reduced to a recent window; bounded batch drafts already
/// describe a window and must not be divided by the age of the whole segment.
///
/// The rules live in the shared core (`speech_pace.rs`), which Windows calls
/// too. Each tracker owns one core meter; it is not copied between lanes.
struct SpeechPaceTracker {
    struct Snapshot: Equatable {
        var wordsPerMinute: Double = 0
        var isTooFast = false
    }

    private var meter = SpeechPaceMeter()

    static func wordCount(_ text: String) -> Int {
        // STT separates words with whitespace. Apostrophes and internal hyphens
        // belong to the word; punctuation-only tokens are not spoken words.
        Int(MeetingFlowCore.speechPaceWordCount(text: text))
    }

    mutating func reset() {
        meter.reset()
    }

    /// Resume within a provider turn without counting its earlier words again.
    mutating func resume(at seconds: Double) {
        meter.resume(seconds: seconds)
    }

    mutating func clearFeedback() {
        meter.clearFeedback()
    }

    mutating func recordCumulative(text: String, seconds: Double, now: Date) -> Snapshot {
        Self.snapshot(meter.recordCumulative(text: text, seconds: seconds, nowS: now.timeIntervalSinceReferenceDate))
    }

    mutating func recordWindow(text: String, seconds: Double, now: Date) -> Snapshot {
        Self.snapshot(meter.recordWindow(text: text, seconds: seconds, nowS: now.timeIntervalSinceReferenceDate))
    }

    mutating func current(now: Date) -> Snapshot {
        Self.snapshot(meter.current(nowS: now.timeIntervalSinceReferenceDate))
    }

    private static func snapshot(_ core: SpeechPaceSnapshot) -> Snapshot {
        Snapshot(wordsPerMinute: core.wordsPerMinute, isTooFast: core.isTooFast)
    }
}
