import AppKit
import Combine
import EventKit
import Foundation

/// Some steps of connecting a calendar happen in windows Meeting Flow cannot
/// hide from screen sharing: macOS's permission prompt, the Google / Microsoft
/// sign-in page and System Settings. While Stealth Mode is on they are not
/// opened, so nothing about the calendar can appear on a shared screen.
public enum CalendarStealth {
    /// Same default as every other stealth switch in the app: on.
    public static var isOn: Bool { UserDefaults.standard.object(forKey: "isStealthMode") as? Bool ?? true }

    public static let blockedMessage = "Turn off Stealth Mode to do this. The sign-in and permission windows can't be hidden from screen sharing. You can turn it back on right after."
}

/// Today's and tomorrow's meetings, from two optional sources:
/// - the calendars already set up on this Mac (Google, Outlook, iCloud… whatever
///   Calendar.app shows), through EventKit. Read-only and on-device;
/// - Google and Outlook accounts connected to the user's Meeting Flow account
///   (see `CloudCalendarService`), for people who don't keep them in Calendar.app.
@MainActor
public final class CalendarService: ObservableObject {
    public static let shared = CalendarService()

    public enum Access: Equatable {
        case notDetermined
        case granted
        case denied
        /// Parental controls or a device profile blocks it; the user cannot change it here.
        case restricted
    }

    @Published public private(set) var access: Access
    /// Meetings that have not finished yet, through the end of tomorrow, soonest first.
    @Published public private(set) var upcoming: [CalendarMeeting] = []
    @Published public private(set) var isRefreshing = false
    /// When a refresh last completed; `nil` until the first one does.
    @Published public private(set) var lastUpdated: Date?
    /// The last refresh could not reach a connected account. The list shown is
    /// then the last good one.
    @Published public private(set) var lastRefreshFailed = false
    /// Why the last "Connect" did nothing, for the screen to show.
    @Published public var notice: String?

    /// Hidden by the user; stays off until they turn it back on.
    private let enabledKey = "calendarTodayEnabled"
    private var cloudEvents: [CalendarMeeting] = []
    private var observers: [NSObjectProtocol] = []
    private var refreshTimer: Timer?
    private var refreshTask: Task<Void, Never>?

    private var authObservation: AnyCancellable?

    private init() {
        access = Self.access(from: EKEventStore.authorizationStatus(for: .event))
        // Meetings follow the signed-in account: reminders must work without the
        // Meetings page open, and nothing is read once the user signs out.
        authObservation = SupabaseService.shared.$isAuthenticated
            .removeDuplicates()
            .sink { [weak self] signedIn in
                Task { @MainActor in
                    guard let self else { return }
                    if signedIn {
                        self.start()
                    } else {
                        self.stopObserving()
                        self.cloudEvents = []
                        self.upcoming = []
                        self.lastUpdated = nil
                        self.lastRefreshFailed = false
                        CloudCalendarService.shared.reset()
                        CalendarMeetingTypeResolver.shared.reset()
                    }
                }
            }
    }

    public var hasLoaded: Bool { lastUpdated != nil }

    public var todayMeetings: [CalendarMeeting] { CalendarDay.partition(upcoming, now: Date()).today }
    public var tomorrowMeetings: [CalendarMeeting] { CalendarDay.partition(upcoming, now: Date()).tomorrow }

    /// What the strip should show right now.
    public var content: TodayContent {
        TodayContent.resolve(today: todayMeetings, tomorrow: tomorrowMeetings, hasLoaded: hasLoaded, lastRefreshFailed: lastRefreshFailed)
    }

    /// Whether anything can currently supply meetings.
    public var hasAnySource: Bool { access == .granted || CloudCalendarService.shared.hasConnections }

    public var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if newValue { startObserving(); refresh() } else { stopObserving(); upcoming = []; lastUpdated = nil }
            objectWillChange.send()
        }
    }

    // MARK: - Lifecycle

    /// Call when the surface that shows meetings appears. Never prompts: macOS
    /// asks only after the user presses "Connect".
    public func start() {
        access = Self.access(from: EKEventStore.authorizationStatus(for: .event))
        guard isEnabled else { return }
        Task {
            await CloudCalendarService.shared.refreshConnections()
            guard hasAnySource else { return }
            startObserving()
            refresh()
        }
    }

    public func requestAccess() async {
        guard !CalendarStealth.isOn else {
            notice = CalendarStealth.blockedMessage
            return
        }
        notice = nil
        do {
            let granted = try await EKEventStore().requestFullAccessToEvents()
            access = granted ? .granted : .denied
        } catch {
            AppLogger.logError(error, context: "Calendar access request", logger: AppLogger.app)
            access = Self.access(from: EKEventStore.authorizationStatus(for: .event))
        }
        if access == .granted {
            startObserving()
            refresh()
        }
        objectWillChange.send()
    }

    public static func openPrivacySettings() {
        guard !CalendarStealth.isOn else {
            shared.notice = CalendarStealth.blockedMessage
            return
        }
        shared.notice = nil
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Loading

    #if DEBUG
    /// QA only (`meetingflow://debug/seed-calendar`): stands in for the real
    /// calendars until `/clear-calendar`, so the cards can be checked without
    /// touching anyone's events.
    private var debugMeetings: [CalendarMeeting]?

    /// `kind`: `today` (default), `tomorrow` (nothing left today, two tomorrow),
    /// `empty` (nothing for two days), `loading` (first load never finishes).
    public func debugSeedSampleMeetings(kind: String = "today", now: Date = Date()) {
        func attendee(_ name: String, _ email: String, me: Bool = false) -> CalendarMeeting.Attendee {
            .init(name: name, email: email, isCurrentUser: me)
        }
        let me = attendee("Me", "me@mycorp.com", me: true)
        debugMeetings = [
            CalendarMeeting(id: "dbg-1", title: "Technical interview: Staff Engineer",
                            start: now.addingTimeInterval(-12 * 60), end: now.addingTimeInterval(33 * 60),
                            attendees: [me, attendee("Priya Nair", "priya@acme-corp.com"), attendee("Tom Becker", "tom@acme-corp.com")],
                            location: "https://acme.zoom.us/j/123", source: .google),
            CalendarMeeting(id: "dbg-2", title: "Q4 scope review with the client",
                            start: now.addingTimeInterval(4 * 60), end: now.addingTimeInterval(64 * 60),
                            attendees: [me, attendee("Ana Ruiz", "ana@globex.io"), attendee("Lee", "lee@globex.io"),
                                        attendee("Sam", "sam@globex.io"), attendee("Kim", "kim@globex.io")],
                            notes: "https://meet.google.com/abc-defg-hij", source: .microsoft),
            CalendarMeeting(id: "dbg-3", title: "Weekly team sync",
                            start: now.addingTimeInterval(95 * 60), end: now.addingTimeInterval(125 * 60),
                            attendees: [me, attendee("Sam Lee", "sam@mycorp.com")],
                            location: "https://teams.microsoft.com/l/meetup-join/x"),
            CalendarMeeting(id: "dbg-4", title: "Focus: write the proposal and review all the open comments before sending it out",
                            start: now.addingTimeInterval(3 * 3_600), end: now.addingTimeInterval(5 * 3_600)),
            CalendarMeeting(id: "dbg-5", title: "Lunch",
                            start: now.addingTimeInterval(6 * 3_600), end: now.addingTimeInterval(6.5 * 3_600))
        ]
        let calendar = Calendar.current
        let tomorrow9 = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!.addingTimeInterval(9.5 * 3_600)
        switch kind {
        case "tomorrow":
            debugMeetings = [
                CalendarMeeting(id: "dbg-t1", title: "Technical interview: Staff Engineer",
                                start: tomorrow9, end: tomorrow9.addingTimeInterval(3_600),
                                attendees: [me, attendee("Priya Nair", "priya@acme-corp.com")], source: .google),
                CalendarMeeting(id: "dbg-t2", title: "Weekly team sync",
                                start: tomorrow9.addingTimeInterval(4 * 3_600), end: tomorrow9.addingTimeInterval(4.5 * 3_600),
                                attendees: [me, attendee("Sam Lee", "sam@mycorp.com")])
            ]
        case "unclear":
            // Titles the keyword rules cannot read: the AI fallback's test bed.
            debugMeetings = [
                CalendarMeeting(id: "dbg-u1", title: "Chat with Sam",
                                start: now.addingTimeInterval(40 * 60), end: now.addingTimeInterval(70 * 60),
                                attendees: [me, attendee("Sam Roe", "sam@globex.io")], source: .google),
                CalendarMeeting(id: "dbg-u2", title: "সাপ্তাহিক বৈঠক",
                                start: now.addingTimeInterval(95 * 60), end: now.addingTimeInterval(125 * 60),
                                attendees: [me, attendee("Kim", "kim@mycorp.com")], source: .microsoft),
                CalendarMeeting(id: "dbg-u3", title: "Primera ronda con el equipo de Acme",
                                start: now.addingTimeInterval(3 * 3_600), end: now.addingTimeInterval(4 * 3_600),
                                attendees: [me, attendee("Priya", "priya@acme-corp.com")], source: .google)
            ]
        case "empty":
            debugMeetings = []
        case "loading":
            debugMeetings = []
            access = .granted
            upcoming = []
            lastUpdated = nil
            isRefreshing = true
            return
        default:
            break
        }
        access = .granted
        refresh()
    }

    public func debugClearSampleMeetings() {
        debugMeetings = nil
        refresh()
    }

    private var debugStashedProfile: UserProfile?

    /// `/debug/calendar-start?id=dbg-2`: press Start on a sample meeting. The
    /// real profile is stashed first because Start writes to it;
    /// `debugRestoreProfile` puts it back.
    public func debugStartSample(id: String) {
        guard let meeting = debugMeetings?.first(where: { $0.id == id }) else { return }
        if debugStashedProfile == nil { debugStashedProfile = ProfileManager.shared.activeProfile }
        CalendarMeetingStarter.start(meeting)
    }

    public func debugRestoreProfile() {
        guard let original = debugStashedProfile else { return }
        ProfileManager.shared.saveProfile(original)
        debugStashedProfile = nil
    }
    #endif

    /// The refresh button. Ignored while one is running; the server also allows
    /// one cloud call per 5 seconds, which `fetchMeetings` treats as "just updated".
    public func refreshNow() {
        guard !isRefreshing else { return }
        #if DEBUG
        // Seeded meetings never touch the network, so give the refresh the
        // time a real one takes; otherwise the button's motion can't be seen.
        if debugMeetings != nil {
            isRefreshing = true
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                self?.refresh()
            }
            return
        }
        #endif
        refresh()
    }

    public func refresh() {
        #if DEBUG
        if let debugMeetings {
            upcoming = debugMeetings
            lastUpdated = Date()
            lastRefreshFailed = false
            isRefreshing = false
            return
        }
        #endif
        guard isEnabled else { return }
        let readsDevice = access == .granted
        let window = CalendarDay.window(now: Date())
        isRefreshing = true
        // EventKit queries are synchronous and can touch every calendar source,
        // so run them off the main actor and publish only the result.
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            async let device: [CalendarMeeting] = readsDevice
                ? Task.detached(priority: .utility) { Self.loadMeetings(in: window) }.value
                : []
            // A failed or skipped cloud fetch keeps the last good list, so a
            // dropped connection doesn't empty the screen mid-day.
            let fetched = await CloudCalendarService.shared.fetchMeetings(in: window)
            let deviceMeetings = await device
            guard !Task.isCancelled, let self else { return }
            var failed = false
            switch fetched {
            case .fetched(let meetings): self.cloudEvents = meetings
            case .failed: failed = true
            case .skipped, .throttled: break
            }
            let now = Date()
            let cloud = CloudCalendarService.shared.hasConnections ? self.cloudEvents.filter { $0.end > now } : []
            self.upcoming = CalendarMerge.merge(device: deviceMeetings, cloud: cloud)
            self.lastRefreshFailed = failed
            self.lastUpdated = now
            self.isRefreshing = false
            // Unclear kinds get a second opinion when the user asked for one.
            CalendarMeetingTypeResolver.shared.resolve(self.upcoming)
        }
    }

    nonisolated private static func loadMeetings(in window: DateInterval) -> [CalendarMeeting] {
        // A store of its own: EKEventStore is not Sendable, and a fresh one
        // always sees the current sources.
        let store = EKEventStore()
        let now = window.start
        let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: nil)
        return store.events(matching: predicate)
            .filter { event in
                !event.isAllDay
                    && event.status != .canceled
                    && event.endDate > now
                    && !isDeclined(event)
            }
            .sorted { $0.startDate < $1.startDate }
            .prefix(20)
            .map(meeting(from:))
    }

    nonisolated private static func isDeclined(_ event: EKEvent) -> Bool {
        event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
    }

    nonisolated private static func meeting(from event: EKEvent) -> CalendarMeeting {
        let attendees = (event.attendees ?? []).map { participant -> CalendarMeeting.Attendee in
            let email = participant.url.absoluteString
            return CalendarMeeting.Attendee(
                name: participant.name ?? "",
                email: email.hasPrefix("mailto:") ? String(email.dropFirst("mailto:".count)) : email,
                isCurrentUser: participant.isCurrentUser
            )
        }
        return CalendarMeeting(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: event.title ?? "",
            start: event.startDate,
            end: event.endDate,
            attendees: attendees,
            // Only the link is needed from the body, and the prefill never uses
            // it, so it is bounded rather than carried whole.
            notes: String((event.notes ?? "").prefix(2_000)),
            location: event.location ?? "",
            calendarName: event.calendar?.title ?? ""
        )
    }

    // MARK: - Observing

    private func startObserving() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // Calendar.app, a sync or another app changed something.
        observers.append(center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        // The list also has to drop a meeting once it ends.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func stopObserving() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        refreshTimer?.invalidate()
        refreshTimer = nil
        refreshTask?.cancel()
        isRefreshing = false
    }

    nonisolated private static func access(from status: EKAuthorizationStatus) -> Access {
        switch status {
        case .fullAccess: return .granted
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        // Write-only access cannot read events, so it is no use here.
        case .denied, .writeOnly: return .denied
        @unknown default: return .denied
        }
    }
}
