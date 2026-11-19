import AuthenticationServices
import Foundation

public enum CloudCalendarProvider: String, CaseIterable, Identifiable, Sendable {
    case google, microsoft

    public var id: String { rawValue }
    public var displayName: String { self == .google ? "Google Calendar" : "Outlook" }
}

public struct CloudCalendarConnection: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    public let provider: String
    public let accountEmail: String
    public let status: String

    // The server speaks snake_case and `callEdgeFunction` decodes with a plain
    // `JSONDecoder`, so the key is mapped here.
    private enum CodingKeys: String, CodingKey {
        case id, provider, status
        case accountEmail = "account_email"
    }

    public var needsReconnect: Bool { status == "needs_reauth" }
    public var providerKind: CloudCalendarProvider? { CloudCalendarProvider(rawValue: provider) }
}

/// The server's wire shapes. Kept apart from the app model so a change to
/// either side is a visible, one-place edit.
struct CloudCalendarWire {
    struct ListResponse: Decodable {
        let connections: [CloudCalendarConnection]
        let available: [String]
    }

    struct EventsResponse: Decodable {
        struct Event: Decodable {
            struct Attendee: Decodable { let name: String; let email: String; let `self`: Bool }
            let id: String
            let title: String
            let start: String
            let end: String
            let attendees: [Attendee]
            let location: String
            let notes: String
            let source: String
        }
        struct ConnectionState: Decodable { let id: String; let provider: String; let account: String; let status: String }
        let events: [Event]
        let connections: [ConnectionState]
    }

    struct StartResponse: Decodable { let url: String }
    struct OKResponse: Decodable { let ok: Bool }

    // `Date.ISO8601FormatStyle` is Sendable, unlike `ISO8601DateFormatter`.
    static func date(_ text: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
    }

    static func string(from date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    static func meetings(from events: [EventsResponse.Event]) -> [CalendarMeeting] {
        events.compactMap { event in
            guard let start = date(event.start), let end = date(event.end) else { return nil }
            return CalendarMeeting(
                id: event.id,
                title: event.title,
                start: start,
                end: end,
                attendees: event.attendees.map {
                    CalendarMeeting.Attendee(name: $0.name, email: $0.email, isCurrentUser: $0.`self`)
                },
                notes: event.notes,
                location: event.location,
                calendarName: "",
                source: CalendarMeeting.Source(rawValue: event.source) ?? .google
            )
        }
    }
}

/// Google Calendar and Outlook accounts connected to the user's Meeting Flow
/// account. Provider tokens live on the server; this only asks the
/// `calendar-oauth` and `calendar-events` functions.
@MainActor
public final class CloudCalendarService: ObservableObject {
    public static let shared = CloudCalendarService()

    @Published public private(set) var connections: [CloudCalendarConnection] = []
    /// Providers the server is configured for; others are not offered.
    @Published public private(set) var available: Set<CloudCalendarProvider> = []
    @Published public private(set) var isBusy = false
    /// The provider whose sign-in is in progress, so only its tile spins.
    @Published public private(set) var connectingProvider: CloudCalendarProvider?
    @Published public var lastError: String?

    public var hasConnections: Bool { !connections.isEmpty }
    public var needingReconnect: [CloudCalendarConnection] { connections.filter(\.needsReconnect) }

    private var authSession: ASWebAuthenticationSession?
    private var presentationContext: AuthPresentationContext?

    private init() {}

    // MARK: Connections

    public func refreshConnections() async {
        #if DEBUG
        if debugPinned { return }
        #endif
        guard SupabaseService.shared.isAuthenticated else { reset(); return }
        do {
            let response: CloudCalendarWire.ListResponse = try await SupabaseService.shared.callEdgeFunction(
                name: "calendar-oauth", body: ["action": "list"]
            )
            connections = response.connections
            available = Set(response.available.compactMap(CloudCalendarProvider.init(rawValue:)))
        } catch {
            // Offline or the functions are not deployed yet: keep what was shown.
            AppLogger.network.error("Calendar connections unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    #if DEBUG
    private var debugPinned = false

    /// QA and previews only: fills the published state without a server.
    public func debugPreview(connections: [CloudCalendarConnection], available: Set<CloudCalendarProvider>) {
        debugPinned = true
        self.connections = connections
        self.available = available
    }
    #endif

    public func reset() {
        connections = []
        available = []
        lastError = nil
    }

    /// Whether to show a button for this provider. A release build waits until
    /// the server says it is set up; a debug build always shows it so the flow
    /// can be tried (and says plainly if the server isn't ready).
    public func offers(_ provider: CloudCalendarProvider) -> Bool {
        #if DEBUG
        return true
        #else
        return available.contains(provider)
        #endif
    }

    public func connect(_ provider: CloudCalendarProvider) async {
        guard !CalendarStealth.isOn else {
            lastError = CalendarStealth.blockedMessage
            return
        }
        guard !isBusy else { return }
        isBusy = true
        connectingProvider = provider
        lastError = nil
        defer { isBusy = false; connectingProvider = nil }

        do {
            let start: CloudCalendarWire.StartResponse = try await SupabaseService.shared.callEdgeFunction(
                name: "calendar-oauth", body: ["action": "start", "provider": provider.rawValue, "flow": 2]
            )
            guard let url = URL(string: start.url) else { throw SupabaseError.invalidURL }
            let callback = try await authenticate(url)
            var outcome = Self.outcome(of: callback)
            // The server parks the tokens under a one-time ticket; only this signed-in
            // app can claim it, so a calendar approved for someone else's link is
            // never attached to this account by a third party.
            if case .ready(let ticket) = outcome {
                outcome = await claim(ticket: ticket)
            }
            switch outcome {
            case .connected:
                AppLogger.network.info("Cloud calendar connected provider=\(provider.rawValue, privacy: .public)")
                await refreshConnections()
                CalendarService.shared.refresh()
            case .cancelled, .ready:
                break
            case .failed(let message):
                AppLogger.network.error("Cloud calendar connect failed provider=\(provider.rawValue, privacy: .public) message=\(message, privacy: .public)")
                lastError = message
            }
        } catch {
            if (error as NSError).code == ASWebAuthenticationSessionError.canceledLogin.rawValue { return }
            lastError = Self.friendlyMessage(for: error, provider: provider)
        }
    }

    public func disconnect(_ connection: CloudCalendarConnection) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let _: CloudCalendarWire.OKResponse = try await SupabaseService.shared.callEdgeFunction(
                name: "calendar-oauth", body: ["action": "disconnect", "id": connection.id]
            )
            connections.removeAll { $0.id == connection.id }
            CalendarService.shared.refresh()
        } catch {
            lastError = "Couldn't disconnect \(connection.accountEmail). Check your connection and try again."
        }
    }

    // MARK: Events

    public enum Fetch {
        /// Nothing to ask: signed out, or no account connected.
        case skipped
        case fetched([CalendarMeeting])
        /// The server asked us to wait (one call per 5 s). The list we have is
        /// seconds old, so this is not a failure.
        case throttled
        case failed
    }

    /// Meetings in `window` from every connected account. Never throws: a
    /// caller keeps what it already has unless it gets `.fetched`.
    public func fetchMeetings(in window: DateInterval) async -> Fetch {
        guard SupabaseService.shared.isAuthenticated, hasConnections else { return .skipped }
        do {
            let response: CloudCalendarWire.EventsResponse = try await SupabaseService.shared.callEdgeFunction(
                name: "calendar-events",
                body: [
                    "from": CloudCalendarWire.string(from: window.start),
                    "to": CloudCalendarWire.string(from: window.end)
                ]
            )
            // The same call reports which accounts now need reconnecting.
            let status = Dictionary(uniqueKeysWithValues: response.connections.map { ($0.id, $0.status) })
            connections = connections.map { connection in
                status[connection.id].map { CloudCalendarConnection(id: connection.id, provider: connection.provider, accountEmail: connection.accountEmail, status: $0) } ?? connection
            }
            // Counts only: no title, attendee or account ever reaches the log.
            let states = response.connections.map { "\($0.provider):\($0.status)" }.joined(separator: ",")
            AppLogger.network.info("Cloud calendar fetched events=\(response.events.count, privacy: .public) accounts=[\(states, privacy: .public)]")
            return .fetched(CloudCalendarWire.meetings(from: response.events))
        } catch {
            if case SupabaseError.apiError(let status, _) = error, status == 429 { return .throttled }
            AppLogger.network.error("Cloud calendar fetch failed: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    // MARK: Browser sign-in

    private func authenticate(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let context = AuthPresentationContext()
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "meetingflow") { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else {
                    continuation.resume(throwing: error ?? SupabaseError.authFailed("No callback URL"))
                }
            }
            // The provider's own sign-in is reused so a signed-in browser is one click.
            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = context
            authSession = session
            presentationContext = context
            if !session.start() {
                continuation.resume(throwing: SupabaseError.authFailed("Couldn't open the sign-in page. Try again."))
            }
        }
    }

    enum Outcome: Equatable {
        case connected
        /// The browser finished; the signed-in app must claim this one-time ticket.
        case ready(ticket: String)
        case cancelled
        case failed(String)
    }

    private func claim(ticket: String) async -> Outcome {
        do {
            let _: CloudCalendarWire.OKResponse = try await SupabaseService.shared.callEdgeFunction(
                name: "calendar-oauth", body: ["action": "complete", "ticket": ticket]
            )
            return .connected
        } catch {
            AppLogger.network.error("Cloud calendar claim failed: \(error.localizedDescription, privacy: .public)")
            return .failed("Couldn't connect the calendar. Try again in a moment.")
        }
    }

    /// Reads `meetingflow://calendar?status=…&reason=…` from the function.
    nonisolated static func outcome(of callback: URL) -> Outcome {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        switch value("status") {
        case "connected": return .connected
        case "ready":
            guard let ticket = value("ticket"), !ticket.isEmpty else { return .failed("Couldn't connect the calendar. Try again in a moment.") }
            return .ready(ticket: ticket)
        case "cancelled": return .cancelled
        default:
            switch value("reason") {
            case "too_many": return .failed("You've reached the limit of 4 connected calendars. Disconnect one first.")
            case "no_refresh_token": return .failed("The calendar didn't grant lasting access. Try connecting again and accept all permissions.")
            case "not_configured": return .failed("This calendar isn't available yet.")
            default: return .failed("Couldn't connect the calendar. Try again in a moment.")
            }
        }
    }

    nonisolated static func friendlyMessage(for error: Error, provider: CloudCalendarProvider) -> String {
        // 404: the function isn't deployed. 503: deployed, but no client ID/secret set.
        if let supabase = error as? SupabaseError, case .apiError(let status, _) = supabase, status == 404 || status == 503 {
            return "\(provider.displayName) isn't set up on the server yet."
        }
        return "Couldn't reach \(provider.displayName). Check your connection and try again."
    }
}


/// What one provider tile shows while a sign-in runs. `isBusy` is shared by
/// every cloud action, so spinning on it made Outlook spin when Google was
/// tapped. Only the tapped tile spins; the other is held still and disabled.
enum CalendarTileBusy {
    struct State: Equatable {
        let showsSpinner: Bool
        let isDisabled: Bool
    }

    static func state(for provider: CloudCalendarProvider, connecting: CloudCalendarProvider?) -> State {
        guard let connecting else { return State(showsSpinner: false, isDisabled: false) }
        return State(showsSpinner: connecting == provider, isDisabled: true)
    }
}
