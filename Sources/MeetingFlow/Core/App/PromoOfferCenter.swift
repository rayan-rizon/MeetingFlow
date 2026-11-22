import AppKit
import Foundation

/// Holds the offers the server says are live and answers "what may be shown
/// right now". Expiry is decided by the clock at the moment of asking, so an
/// offer that ends while the app stays open disappears without a refresh.
@MainActor
final class PromoOfferCenter: ObservableObject {
    static let shared = PromoOfferCenter(
        fetch: {
            try await SupabaseService.shared.activePromotions(platform: "mac", appVersion: AppDiagnostics.appVersion)
        },
        isSignedIn: { SupabaseService.shared.isAuthenticated },
        isMeetingActive: { STTService.shared.isListening },
        appVersion: AppDiagnostics.appVersion,
        clock: Date.init,
        defaults: .standard)

    @Published private(set) var offers: [PromoOffer] = []
    @Published private(set) var dismissals: PromoDismissals

    private let fetch: @Sendable () async throws -> [PromoOffer]
    private let isSignedIn: () -> Bool
    private let isMeetingActive: () -> Bool
    private let appVersion: String
    private let clock: () -> Date
    private var lastRefresh: Date?

    init(
        fetch: @escaping @Sendable () async throws -> [PromoOffer],
        isSignedIn: @escaping () -> Bool,
        isMeetingActive: @escaping () -> Bool,
        appVersion: String,
        clock: @escaping () -> Date,
        defaults: UserDefaults
    ) {
        self.fetch = fetch
        self.isSignedIn = isSignedIn
        self.isMeetingActive = isMeetingActive
        self.appVersion = appVersion
        self.clock = clock
        dismissals = PromoDismissals(defaults: defaults)
    }

    /// The offer to show in this slot, or nil.
    func offer(for style: PromoOffer.Style) -> PromoOffer? {
        PromoOfferPolicy.select(
            from: offers, style: style, now: clock(), dismissed: Set(dismissals.all),
            meetingActive: isMeetingActive(), appVersion: appVersion)
    }

    func refresh() async {
        guard isSignedIn() else {
            offers = []
            return
        }
        do {
            offers = try await fetch()
            lastRefresh = clock()
        } catch {
            // Offline or the server is busy: keep what was shown. The clock still
            // retires an offer whose time has run out.
            AppLogger.network.error("Offers unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    func refreshIfStale(after seconds: TimeInterval = 60) async {
        if let lastRefresh, clock().timeIntervalSince(lastRefresh) < seconds { return }
        await refresh()
    }

    /// Checks again every 15 minutes while a window that shows offers is open.
    func run() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(900))
        }
    }

    func dismiss(_ offer: PromoOffer) {
        guard offer.dismissible else { return }
        dismissals.dismiss(offer.id)
    }

    /// The link to open for this offer's button, re-checked at the moment of
    /// the click.
    static func linkToOpen(for offer: PromoOffer) -> URL? {
        PromoOfferPolicy.safeURL(offer.ctaURL)
    }

    func open(_ offer: PromoOffer) {
        guard let url = Self.linkToOpen(for: offer) else { return }
        NSWorkspace.shared.open(url)
    }
}
