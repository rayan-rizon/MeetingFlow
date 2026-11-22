import Foundation

/// A limited-time offer an admin switched on. The server only ever sends offers
/// that are live right now; everything here is checked again on the device
/// because the text and link are server data, and the clock decides expiry.
struct PromoOffer: Equatable, Identifiable {
    enum Style: String { case strip, toast }

    let id: String
    let style: Style
    let title: String
    let body: String?
    let ctaLabel: String?
    let ctaURL: String?
    let startsAt: Date
    let endsAt: Date
    let priority: Int
    let dismissible: Bool
    let minAppVersion: String?

    // MARK: Wire format

    private struct Row: Decodable {
        let id: String?
        let style: String?
        let title: String?
        let body: String?
        let ctaLabel: String?
        let ctaURL: String?
        let startsAt: String?
        let endsAt: String?
        let priority: Int?
        let dismissible: Bool?
        let minAppVersion: String?

        enum CodingKeys: String, CodingKey {
            case id, style, title, body, priority, dismissible
            case ctaLabel = "cta_label", ctaURL = "cta_url"
            case startsAt = "starts_at", endsAt = "ends_at", minAppVersion = "min_app_version"
        }
    }

    /// Decodes the server's list. A row this build cannot read (a style added
    /// later, a missing field) is skipped, never fatal: one odd offer must not
    /// hide the others or break the screen.
    static func decodeList(_ data: Data) throws -> [PromoOffer] {
        try JSONDecoder().decode([FailableRow].self, from: data).compactMap { $0.row.flatMap(PromoOffer.init(row:)) }
    }

    private struct FailableRow: Decodable {
        let row: Row?
        init(from decoder: Decoder) throws { row = try? Row(from: decoder) }
    }

    private init?(row: Row) {
        guard let id = row.id, !id.isEmpty,
              let style = row.style.flatMap(Style.init(rawValue:)),
              let title = row.title,
              let starts = row.startsAt.flatMap(Self.parseDate),
              let ends = row.endsAt.flatMap(Self.parseDate) else { return nil }
        self.init(id: id, style: style, title: title, body: row.body, ctaLabel: row.ctaLabel, ctaURL: row.ctaURL,
                  startsAt: starts, endsAt: ends, priority: row.priority ?? 0,
                  dismissible: row.dismissible ?? true, minAppVersion: row.minAppVersion)
    }

    init(id: String, style: Style, title: String, body: String?, ctaLabel: String?, ctaURL: String?,
         startsAt: Date, endsAt: Date, priority: Int, dismissible: Bool, minAppVersion: String?) {
        self.id = id; self.style = style; self.title = title; self.body = body
        self.ctaLabel = ctaLabel; self.ctaURL = ctaURL; self.startsAt = startsAt; self.endsAt = endsAt
        self.priority = priority; self.dismissible = dismissible; self.minAppVersion = minAppVersion
    }

    private static func parseDate(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

/// Which offer, if any, may be on screen. Pure so every rule is tested.
enum PromoOfferPolicy {
    static let maxTitleLength = 80
    static let maxBodyLength = 200
    static let maxCTALength = 24

    /// Offer links open only our own site over https. The URL is server data:
    /// no other host, no credentials in the URL, no app or file schemes.
    private static let allowedHosts: Set<String> = ["meetingflowapp.com", "www.meetingflowapp.com"]

    static func safeURL(_ text: String?) -> URL? {
        guard let text, !text.isEmpty, let parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443,
              let host = parts.host?.lowercased(), allowedHosts.contains(host) else { return nil }
        return parts.url
    }

    /// The offer as it may be shown (text clamped), or nil when it must not be:
    /// no title, or a link that fails `safeURL`.
    static func sanitized(_ offer: PromoOffer) -> PromoOffer? {
        let title = offer.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        var url: String?
        if let raw = offer.ctaURL, !raw.isEmpty {
            guard let safe = safeURL(raw) else { return nil }
            url = safe.absoluteString
        }
        let body = offer.body?.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = offer.ctaLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        return PromoOffer(
            id: offer.id, style: offer.style, title: String(title.prefix(maxTitleLength)),
            body: body.flatMap { $0.isEmpty ? nil : String($0.prefix(maxBodyLength)) },
            ctaLabel: url == nil ? nil : String((label?.isEmpty == false ? label! : "View offer").prefix(maxCTALength)),
            ctaURL: url, startsAt: offer.startsAt, endsAt: offer.endsAt, priority: offer.priority,
            dismissible: offer.dismissible, minAppVersion: offer.minAppVersion)
    }

    static func select(
        from offers: [PromoOffer], style: PromoOffer.Style, now: Date, dismissed: Set<String>,
        meetingActive: Bool, appVersion: String
    ) -> PromoOffer? {
        guard !meetingActive else { return nil }
        return offers
            .filter { $0.style == style && $0.startsAt <= now && now < $0.endsAt && !dismissed.contains($0.id) }
            .filter { offer in
                guard let floor = offer.minAppVersion else { return true }
                return appVersion.compare(floor, options: .numeric) != .orderedAscending
            }
            .compactMap(sanitized)
            .min { l, r in
                if l.priority != r.priority { return l.priority > r.priority }
                if l.endsAt != r.endsAt { return l.endsAt < r.endsAt }
                return l.id < r.id
            }
    }

    static func remainingText(endsAt: Date, now: Date) -> String {
        let seconds = endsAt.timeIntervalSince(now)
        guard seconds > 0 else { return "Ended" }
        let days = Int(seconds / 86_400)
        if days >= 1 { return days == 1 ? "1 day left" : "\(days) days left" }
        let hours = Int(seconds / 3600)
        if hours >= 1 { return hours == 1 ? "1 hour left" : "\(hours) hours left" }
        return "Ends soon"
    }
}

/// Offers the person closed. Stored as ids, bounded so it cannot grow forever.
struct PromoDismissals {
    static let limit = 50
    static let key = "dismissedPromoOffers"

    private let defaults: UserDefaults
    private(set) var all: [String]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        all = defaults.stringArray(forKey: Self.key) ?? []
    }

    func contains(_ id: String) -> Bool { all.contains(id) }

    mutating func dismiss(_ id: String) {
        guard !all.contains(id) else { return }
        all.append(id)
        if all.count > Self.limit { all.removeFirst(all.count - Self.limit) }
        defaults.set(all, forKey: Self.key)
    }
}
