import Foundation

/// Where a live lane's audio clock stands against the wall clock.
///
/// A provider says where a turn's words lie on its own audio clock, and tells
/// us when the turn ended some while after its last word. That wait is never
/// negative, so the quickest answer seen so far bounds the clock's offset from
/// above, and each turn that ends tightens it. Local voice-detector bursts
/// cannot be trusted for this: room noise or the speaker's echo holds them open
/// back to the start of the meeting.
struct StreamClock {
    /// Turns needed before the offset is trusted to a second rather than to the
    /// provider's worst plausible delay.
    static let settledAfter = 3
    static let settledSlack: TimeInterval = 1
    static let settledSpanSlack: TimeInterval = 2
    /// How long after its last word a provider usually reports a turn.
    static let typicalLag: TimeInterval = 1.2

    private var offset: TimeInterval?
    private var samples = 0

    /// A turn ending at `streamEnd` on the provider's clock reached us at `arrivedAt`.
    mutating func observe(arrivedAt: Date, streamEnd: Double) {
        let candidate = arrivedAt.timeIntervalSinceReferenceDate - streamEnd
        offset = min(offset ?? candidate, candidate)
        samples += 1
    }

    /// When the provider's `second` happened: no later than this.
    func wallTime(ofStreamSecond second: Double) -> Date? {
        guard let offset else { return nil }
        let slack = samples >= Self.settledAfter ? Self.settledSlack : AttributionArbiter.streamedOnsetLagAllowance
        return Date(timeIntervalSinceReferenceDate: offset + second - slack)
    }

    /// When the provider's `second` most likely happened.
    func bestGuess(ofStreamSecond second: Double) -> Date? {
        offset.map { Date(timeIntervalSinceReferenceDate: $0 + second - Self.typicalLag) }
    }

    /// Where a window of the provider's clock lay: wide enough to hold it.
    func wallSpan(of window: ClosedRange<Double>) -> ClosedRange<Date>? {
        guard let offset else { return nil }
        // The true clock offset is no later than `offset` and no earlier than the
        // provider's report delay before it.
        let delay = samples >= Self.settledAfter ? Self.settledSpanSlack : AttributionArbiter.streamedOnsetLagAllowance
        return Date(timeIntervalSinceReferenceDate: offset + window.lowerBound - delay)...Date(timeIntervalSinceReferenceDate: offset + window.upperBound)
    }

    /// The stream restarted: its clock began again at zero.
    mutating func reset() {
        offset = nil
        samples = 0
    }
}
