import Foundation
import MeetingFlowCore

/// Finals already accepted on one socket's audio clock. Different words spoken
/// over the same audio window remain distinct; replayed copies do not commit again.
struct StreamedFinalLedger {
    private struct Entry {
        let text: String
        let window: ClosedRange<Double>

        func containsCopy(text incoming: String, window audio: ClosedRange<Double>) -> Bool {
            guard window.lowerBound <= audio.lowerBound, window.upperBound >= audio.upperBound else { return false }
            return text.caseInsensitiveCompare(incoming) == .orderedSame
                || MeetingFlowCore.isRepeatedCapture(existing: text, incoming: incoming)
        }
    }

    private var entries: [Entry] = []

    mutating func admit(text: String, window: ClosedRange<Double>) -> Bool {
        guard !entries.contains(where: { $0.containsCopy(text: text, window: window) }) else { return false }
        entries.append(Entry(text: text, window: window))
        if entries.count > 32 { entries.removeFirst(entries.count - 32) }
        return true
    }
}
