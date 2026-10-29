import Foundation

/// Ending a meeting is the one click that cannot be taken back: the lanes close
/// and the rest of the interview goes unheard. So every stop control asks twice.
/// The first press arms this, the control says "End now?" and drains a short
/// countdown, and a second press inside the window ends the meeting. Left alone
/// it disarms itself and nothing has happened.
///
/// One shared state, so the bar button, the minimized pill and ⌥⌘G all agree on
/// what is armed — arming with the keyboard shows on the button, and vice versa.
@MainActor
final class StopMeetingConfirmation: ObservableObject {
    static let shared = StopMeetingConfirmation()

    /// How long a first press waits for its second.
    static let window: TimeInterval = 3

    /// A second press this soon after the first is the same accidental
    /// double-click, not a decision, so it neither confirms nor re-arms.
    static let pointerSettle: TimeInterval = 0.35

    @Published private(set) var armedAt: Date?
    private var expiry: Task<Void, Never>?

    var isArmed: Bool { armedAt != nil }

    /// Registers a press. Returns true when it confirms an armed stop.
    func request(settle: TimeInterval = 0) -> Bool {
        if let armedAt {
            guard Date().timeIntervalSince(armedAt) >= settle else { return false }
            disarm()
            return true
        }
        arm()
        return false
    }

    func disarm() {
        expiry?.cancel()
        expiry = nil
        armedAt = nil
    }

    private func arm() {
        armedAt = Date()
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.window))
            guard !Task.isCancelled else { return }
            self?.armedAt = nil
        }
    }
}
