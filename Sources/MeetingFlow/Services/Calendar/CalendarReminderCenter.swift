import Combine
import Foundation

/// Decides, minute by minute, whether the overlay should offer to start an
/// upcoming meeting. The reminder is drawn inside the overlay, which Stealth
/// Mode already hides from screen sharing; a system notification banner would
/// be visible to everyone watching a shared screen.
@MainActor
public final class CalendarReminderCenter: ObservableObject {
    public static let shared = CalendarReminderCenter()

    static let enabledKey = "calendarRemindersEnabled"

    @Published public private(set) var current: CalendarMeeting?
    @Published public private(set) var message = ""

    public var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            update()
            objectWillChange.send()
        }
    }

    private var dismissed: Set<String> = []
    private var cancellables: Set<AnyCancellable> = []
    private var timer: Timer?

    private init() {
        CalendarService.shared.$upcoming
            .sink { [weak self] _ in Task { @MainActor in self?.update() } }
            .store(in: &cancellables)
        STTService.shared.$isListening
            .removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.update() } }
            .store(in: &cancellables)
        // The wording ("starts in 4 min") and the window both move with time.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
    }

    public func dismiss() {
        if let id = current?.id { dismissed.insert(id) }
        update()
    }

    public func startCurrent() {
        guard let meeting = current else { return }
        dismissed.insert(meeting.id)
        CalendarMeetingStarter.start(meeting)
        update()
    }

    func update(now: Date = Date()) {
        // Once a meeting is running the reminder has done its job.
        guard isEnabled, CalendarService.shared.isEnabled, !STTService.shared.isListening else {
            clear()
            return
        }
        guard let meeting = CalendarReminder.next(in: CalendarService.shared.upcoming, now: now, dismissed: dismissed) else {
            clear()
            return
        }
        let text = CalendarReminder.message(for: meeting, now: now)
        if current?.id != meeting.id { current = meeting }
        if message != text { message = text }
    }

    private func clear() {
        if current != nil { current = nil }
        if !message.isEmpty { message = "" }
    }
}
