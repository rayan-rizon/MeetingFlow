import Foundation
import MeetingFlowCore

/// Plans and credit packs for before, or without, a successful fetch. The rows
/// live in the shared core (`billing_catalogue.json`), so a price change is made
/// once; the server row always wins when one arrives.
struct FallbackBillingCatalogue: Decodable, Sendable {
    let plans: [PlanRow]
    let credit_packs: [CreditPackRow]

    static let shared: FallbackBillingCatalogue = {
        do {
            return try JSONDecoder().decode(Self.self, from: Data(billingCatalogueJson().utf8))
        } catch {
            AppLogger.network.error("Fallback billing catalogue failed to decode: \(error.localizedDescription)")
            return FallbackBillingCatalogue(plans: [], credit_packs: [])
        }
    }()

    /// The exact annual total Stripe charges for a monthly price, or about 16%
    /// off a monthly price the catalogue does not know.
    func annualTotalUsdCents(fromMonthly usdCents: Int) -> Int {
        plans.first { $0.price_usd_cents == usdCents }?.price_usd_annual_cents
            ?? Int(Double(usdCents * 12) * 0.84)
    }
}
