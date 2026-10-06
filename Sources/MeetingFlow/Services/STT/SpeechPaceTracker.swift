import Foundation

/// Pace estimates use matching text/audio spans.
/// Cumulative drafts are reduced to a recent window; bounded batch drafts already
/// describe a window and must not be divided by the age of the whole segment.
struct SpeechPaceTracker {
    struct Snapshot: Equatable {
        var wordsPerMinute: Double = 0
        var isTooFast = false
    }

    private struct Sample {
        let seconds: Double
        let words: Double
    }

    private var samples = [Sample(seconds: 0, words: 0)]
    private var pendingFast: (time: Date, text: String)?
    private var lastUpdate: Date?
    private var snapshot = Snapshot()

    static func wordCount(_ text: String) -> Int {
        // STT separates words with whitespace. Apostrophes and internal hyphens
        // belong to the word; punctuation-only tokens are not spoken words.
        text.split(whereSeparator: \.isWhitespace).filter {
            $0.contains { $0.isLetter || $0.isNumber }
        }.count
    }

    mutating func reset() {
        self = Self()
    }

    /// Resume within a provider turn without counting its earlier words again.
    mutating func resume(at seconds: Double) {
        let words = samples.last?.words ?? 0
        samples = [Sample(seconds: seconds, words: words)]
        clearFeedback()
    }

    mutating func clearFeedback() {
        pendingFast = nil
        lastUpdate = nil
        snapshot = Snapshot()
    }

    mutating func recordCumulative(text: String, seconds: Double, now: Date) -> Snapshot {
        guard seconds.isFinite, seconds > 0 else {
            clearFeedback()
            return snapshot
        }
        if let last = samples.last, seconds < last.seconds {
            reset()
        }
        let words = Double(Self.wordCount(text))
        if samples.last?.seconds == seconds { samples.removeLast() }
        samples.append(Sample(seconds: seconds, words: words))

        let cutoff = max(0, seconds - AppConfig.metronomePaceWindow)
        while samples.count > 2, samples[1].seconds <= cutoff {
            samples.removeFirst()
        }
        let first = samples[0]
        var baselineWords = first.words
        let baselineSeconds = max(first.seconds, cutoff)
        if first.seconds < cutoff, samples.count > 1 {
            let next = samples[1]
            let fraction = (cutoff - first.seconds) / (next.seconds - first.seconds)
            baselineWords += (next.words - first.words) * fraction
        }
        return assess(
            words: max(0, words - baselineWords), seconds: seconds - baselineSeconds,
            text: text, now: now
        )
    }

    mutating func recordWindow(text: String, seconds: Double, now: Date) -> Snapshot {
        assess(words: Double(Self.wordCount(text)), seconds: seconds, text: text, now: now)
    }

    mutating func current(now: Date) -> Snapshot {
        if let lastUpdate, now.timeIntervalSince(lastUpdate) > AppConfig.metronomePaceFreshness {
            clearFeedback()
        }
        return snapshot
    }

    private mutating func assess(words: Double, seconds: Double, text: String, now: Date) -> Snapshot {
        _ = current(now: now)
        guard seconds.isFinite, seconds >= AppConfig.metronomePaceMinimumSeconds,
              words >= Double(AppConfig.metronomePaceMinimumWords) else {
            clearFeedback()
            return snapshot
        }
        let wpm = words / seconds * 60
        snapshot.wordsPerMinute = wpm
        lastUpdate = now

        if snapshot.isTooFast {
            // A small recovery margin prevents flickering around the threshold.
            snapshot.isTooFast = wpm > AppConfig.metronomeMaxWPM - 10
            pendingFast = nil
        } else if wpm > AppConfig.metronomeMaxWPM {
            if let pendingFast {
                if text != pendingFast.text,
                   now.timeIntervalSince(pendingFast.time) >= AppConfig.metronomePaceConfirmationSeconds {
                    snapshot.isTooFast = true
                }
            } else {
                pendingFast = (now, text)
            }
        } else {
            pendingFast = nil
        }
        return snapshot
    }
}
