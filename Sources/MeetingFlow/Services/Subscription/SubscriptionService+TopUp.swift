import Foundation

/// Persist before dispatch and retain until the person acknowledges the receipt.
/// A successful server grant with a lost response must survive an app restart.
struct PendingTopUpStore {
    let fileURL: URL

    func read() throws -> UUID? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let value = try String(contentsOf: fileURL, encoding: .utf8)
        guard let id = UUID(uuidString: value) else { throw CocoaError(.fileReadCorruptFile) }
        return id
    }

    func save(_ id: UUID) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(id.uuidString.utf8).write(to: fileURL, options: .atomic)
    }

    func acknowledge(_ id: UUID) throws {
        if try read() == id { try FileManager.default.removeItem(at: fileURL) }
    }
}

/// What one tap would charge: the saved card and the pack's price, or why one
/// tap is unavailable (`status == "use_checkout"`), in which case the pack is
/// bought through the normal Checkout page instead.
public struct QuickTopUpPreview: Decodable, Equatable {
    public struct Card: Decodable, Equatable {
        public let brand: String
        public let last4: String
    }

    public let status: String
    public let reason: String?
    public let pack_id: String?
    public let pack_name: String?
    public let credits: Int?
    public let amount_cents: Int?
    public let card: Card?
    public let request_id: String?

    public var requestID: UUID? { request_id.flatMap(UUID.init(uuidString:)) }
    public var isReady: Bool { status == "ready" && card != nil && amount_cents != nil && requestID != nil }

    /// "Visa •••• 4242"
    public var cardLabel: String {
        guard let card else { return "your saved card" }
        return "\(card.brand.capitalized) •••• \(card.last4)"
    }
}

public struct QuickTopUpResult: Decodable {
    /// `succeeded`, `processing`, `declined` or `use_checkout`.
    public let status: String
    public let credits: Int?
    public let message: String?
    public let reason: String?
    public let request_id: String?
    public var requestID: UUID? { request_id.flatMap(UUID.init(uuidString:)) }
}

extension SubscriptionService {
    private var pendingTopUpStore: PendingTopUpStore {
        PendingTopUpStore(fileURL: LocalDataScope.scopedDirectory(for: SupabaseService.shared.currentUser?.id)
            .appendingPathComponent("pending-top-up.txt"))
    }

    public func acknowledgeTopUp(requestID: UUID) throws {
        try pendingTopUpStore.acknowledge(requestID)
    }
    /// Remaining allowance plus pack credits, or nil on an unlimited plan.
    public var creditsRemainingIncludingPacks: Double? {
        #if DEBUG
        if let preview = debugTopUpPreview { return preview.creditsLeft }
        #endif
        guard creditLimit >= 0 else { return nil }
        return max(0, Double(creditLimit) - creditsUsed - pendingLocalCredits) + Double(packCreditsAvailable)
    }

    /// `isOutOfCredits` as the meeting strip sees it (a debug preview can stand in).
    var meetingIsOutOfCredits: Bool {
        #if DEBUG
        if let preview = debugTopUpPreview { return preview.outOfCredits }
        #endif
        return isOutOfCredits
    }

    /// Whether the live overlay should offer credit packs: a meeting is running
    /// and it is out of credits, or within roughly the last tenth of the month's
    /// allowance. Free-tier refusals are a different problem (a pack would not
    /// help a disposable address).
    public var showsMeetingTopUp: Bool {
        #if DEBUG
        if debugTopUpPreview != nil { return true }
        #endif
        return Self.offersMeetingTopUp(
            isListening: STTService.shared.isListening,
            isFreePlan: isFreePlan,
            hasFreeTierRefusal: freeTierRefusal != nil,
            isAccountUnreachable: isAccountUnreachable,
            hasCreditPacks: !creditPacks.isEmpty,
            remaining: creditsRemainingIncludingPacks,
            isOutOfCredits: isOutOfCredits,
            creditLimit: creditLimit
        )
    }

    /// Credits left on this meeting's overdraft reserve; 0 when it has none or it is spent.
    public var meetingReserveCreditsLeft: Double {
        #if DEBUG
        if let preview = debugTopUpPreview { return preview.reserveCredits }
        #endif
        return creditStatus?.meetingOverdraftRemaining ?? 0
    }

    nonisolated static func offersMeetingTopUp(
        isListening: Bool,
        isFreePlan: Bool,
        hasFreeTierRefusal: Bool,
        isAccountUnreachable: Bool,
        hasCreditPacks: Bool,
        remaining: Double?,
        isOutOfCredits: Bool,
        creditLimit: Int
    ) -> Bool {
        // Boost packs are sold to paid plans only; Free is offered a plan instead.
        // While the account can't be reached the balance is unknown; selling a
        // pack against it would be an upsell for our own outage.
        guard isListening,
              !isFreePlan,
              !hasFreeTierRefusal,
              !isAccountUnreachable,
              hasCreditPacks,
              let remaining else { return false }
        if isOutOfCredits { return true }
        let threshold = max(60, Double(creditLimit) * 0.10)
        return remaining <= threshold
    }

    /// The card and price one tap would use — shown for confirmation first.
    public func quickTopUpPreview(packId: String) async throws -> QuickTopUpPreview {
        if let pendingID = try pendingTopUpStore.read() {
            let result = try await quickTopUpStatus(requestID: pendingID)
            if !["declined", "use_checkout", "ready"].contains(result.status) {
                return QuickTopUpPreview(status: result.status == "succeeded" ? "succeeded" : "processing", reason: result.reason, pack_id: nil, pack_name: nil,
                    credits: result.credits, amount_cents: nil, card: nil, request_id: pendingID.uuidString)
            }
            // A canceled or never-dispatched quote is safe to replace.
            try pendingTopUpStore.acknowledge(pendingID)
        }
        return try await SupabaseService.shared.callEdgeFunction(
            name: "quick-top-up",
            body: ["pack_id": packId, "mode": "preview", "protocol_version": 2]
        )
    }

    /// Charges the saved card for a pack. `requestID` makes a repeated tap
    /// the same charge rather than a second one.
    public func quickTopUp(packId: String, requestID: UUID) async throws -> QuickTopUpResult {
        let store = pendingTopUpStore
        if let pendingID = try store.read(), pendingID != requestID {
            return try await quickTopUpStatus(requestID: pendingID)
        }
        try store.save(requestID)
        let result: QuickTopUpResult = try await SupabaseService.shared.callEdgeFunction(
            name: "quick-top-up",
            body: [
                "pack_id": packId,
                "mode": "charge",
                "request_id": requestID.uuidString.lowercased(),
                "protocol_version": 2,
            ]
        )
        if result.status == "succeeded" || result.status == "processing" {
            await refresh()
        } else if ["declined", "use_checkout"].contains(result.status) {
            try store.acknowledge(requestID)
        }
        return result
    }

    /// Observes the existing purchase; this endpoint never creates a charge.
    public func quickTopUpStatus(requestID: UUID) async throws -> QuickTopUpResult {
        let result: QuickTopUpResult = try await SupabaseService.shared.callEdgeFunction(
            name: "quick-top-up",
            body: ["mode": "status", "request_id": requestID.uuidString.lowercased(), "protocol_version": 2]
        )
        if result.status == "succeeded" { await refresh() }
        return result
    }

    /// The cancellation page, carrying the one-time win-back offer when the
    /// subscription qualifies. Cancelling lives only here: the general billing
    /// portal does not offer it, so no cancellation skips the offer.
    public func createCancellationPortal() async throws -> URL {
        let response: PortalResponse = try await SupabaseService.shared.callEdgeFunction(
            name: "create-portal",
            body: ["return_url": "meetingflow://settings", "flow": "cancel"]
        )
        guard let url = URL(string: response.url) else { throw SupabaseError.invalidURL }
        return url
    }
}
