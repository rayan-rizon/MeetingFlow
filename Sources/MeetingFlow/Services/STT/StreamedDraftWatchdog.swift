import Foundation

/// A live lane's hypothesis that has stopped changing.
///
/// A provider that hears fan noise can show a one-word hypothesis and never end
/// the turn: it waits for a silence the noise never gives it. The row stayed
/// under LISTENING and nothing was committed. Real speech moves the hypothesis
/// every second or so, so one that has not changed for `staleAfter` is over.
struct StreamedDraftWatchdog {
    static let staleAfter: TimeInterval = 4

    private var text = ""
    private var changedAt: Date?
    /// Where the hypothesis's words lie on the stream's audio clock, when the provider times draft words.
    private(set) var window: ClosedRange<Double>?

    /// Returns whether the hypothesis changed. A provider repeats an unchanged
    /// hypothesis many times a second; a repeat is not news and must not move
    /// the deadline (2026-11-13: Flux repeated "no" until the next reply).
    @discardableResult
    mutating func hear(_ draft: String, window: ClosedRange<Double>? = nil, at now: Date) -> Bool {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != text else {
            if let window { self.window = window }
            return false
        }
        text = trimmed
        changedAt = trimmed.isEmpty ? nil : now
        self.window = trimmed.isEmpty ? nil : window
        return true
    }

    mutating func clear() {
        text = ""
        changedAt = nil
        window = nil
    }

    /// When the current hypothesis was first heard.
    var heardAt: Date? { changedAt }

    /// When the current hypothesis goes stale.
    var deadline: Date? { changedAt?.addingTimeInterval(Self.staleAfter) }

    /// The hypothesis, once it has stood unchanged for `staleAfter`.
    func staleDraft(at now: Date) -> String? {
        guard !text.isEmpty, let changedAt, now.timeIntervalSince(changedAt) >= Self.staleAfter else { return nil }
        return text
    }
}

/// A turn committed from a stale hypothesis, kept so the provider's own end of
/// the same turn does not commit it again.
struct ForcedStreamEnd {
    let text: String
    let at: Date
    /// The hypothesis's words on the stream clock, when the provider timed them.
    let window: ClosedRange<Double>?
    /// When the hypothesis was first shown.
    let heardAt: Date

    /// Whether words at `final` (stream clock) are the audio this hypothesis
    /// already committed. Identical text is not enough: two identical short
    /// replies are two turns. With both word windows known, the final repeats
    /// the hypothesis only if it starts before the hypothesis's words ended.
    /// Without draft word times (relayed providers), `earliestWallStart` — the
    /// earliest the final's words can have begun, from the lane's clock — decides:
    /// a hypothesis shows only words already spoken, so a final whose words began
    /// after the hypothesis was shown is new speech. With neither, text decides,
    /// as before; that errs towards dropping a repeat, never towards a double.
    func coversSameAudio(as final: ClosedRange<Double>?, earliestWallStart: Date?) -> Bool {
        if let final, let window { return final.lowerBound <= window.upperBound }
        if let earliestWallStart { return earliestWallStart <= heardAt }
        return true
    }
}
