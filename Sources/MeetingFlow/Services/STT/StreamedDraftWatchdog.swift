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

    mutating func hear(_ draft: String, at now: Date) {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != text else { return }
        text = trimmed
        changedAt = trimmed.isEmpty ? nil : now
    }

    mutating func clear() {
        text = ""
        changedAt = nil
    }

    /// The hypothesis, once it has stood unchanged for `staleAfter`.
    func staleDraft(at now: Date) -> String? {
        guard !text.isEmpty, let changedAt, now.timeIntervalSince(changedAt) >= Self.staleAfter else { return nil }
        return text
    }
}
