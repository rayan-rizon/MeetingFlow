import Foundation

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

    public var isReady: Bool { status == "ready" && card != nil && amount_cents != nil }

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
}

extension SubscriptionService {
    /// Remaining allowance plus pack credits, or nil on an unlimited plan.
    public var creditsRemainingIncludingPacks: Double? {
        guard creditLimit >= 0 else { return nil }
        return max(0, Double(creditLimit) - creditsUsed - pendingLocalCredits) + Double(packCreditsAvailable)
    }

    /// Whether the live overlay should offer credit packs: a meeting is running
    /// and it is out of credits, or within roughly the last tenth of the month's
    /// allowance. Free-tier refusals are a different problem (a pack would not
    /// help a disposable address), and local-currency packs are not sold yet.
    public var showsMeetingTopUp: Bool {
        guard STTService.shared.isListening,
              freeTierRefusal == nil,
              !isBangladeshi,
              !creditPacks.isEmpty,
              let remaining = creditsRemainingIncludingPacks else { return false }
        if isOutOfCredits { return true }
        let threshold = max(60, Double(creditLimit) * 0.10)
        return remaining <= threshold
    }

    /// The card and price one tap would use — shown for confirmation first.
    public func quickTopUpPreview(packId: String) async throws -> QuickTopUpPreview {
        try await SupabaseService.shared.callEdgeFunction(
            name: "quick-top-up",
            body: ["pack_id": packId, "mode": "preview"]
        )
    }

    /// Charges the saved card for a pack. `requestID` makes a repeated tap
    /// the same charge rather than a second one.
    public func quickTopUp(packId: String, requestID: UUID) async throws -> QuickTopUpResult {
        let result: QuickTopUpResult = try await SupabaseService.shared.callEdgeFunction(
            name: "quick-top-up",
            body: [
                "pack_id": packId,
                "mode": "charge",
                "request_id": requestID.uuidString.lowercased(),
            ]
        )
        if result.status == "succeeded" || result.status == "processing" {
            await refresh()
        }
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
