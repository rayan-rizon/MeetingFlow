import Foundation
@testable import MeetingFlow

/// Puts the shared `SubscriptionService` in a state the paid request paths accept, and puts
/// it back afterwards. Tests never sign in, and the answer, follow-up and capture paths all
/// refuse to send anything while no plan is loaded.
@MainActor
final class BillableSubscription {
    private let plan: PlanRow?
    private let usage: UsageSummaryRow?
    private let subscription: UserSubscriptionResponse?
    private let pendingCredits: Double

    /// Remembers the current state, then opens the gate with an unlimited plan.
    init() {
        let service = SubscriptionService.shared
        plan = service.currentPlan
        usage = service.usageSummary
        subscription = service.subscription
        pendingCredits = service.pendingLocalCredits
        open()
    }

    func open() {
        let service = SubscriptionService.shared
        service.currentPlan = PlanRow(
            id: "unlimited", name: "Premium", price_usd_cents: 0, price_bdt_cents: 0,
            credit_limit: -1, usage_limit_minutes: -1, max_rpm: 240,
            allowed_models: AIModel.allCases.map(\.rawValue), max_languages: 999,
            max_history_sessions: 999, features: ["unlimited": true], vision_tier: "advanced",
            stripe_price_id_usd: nil, stripe_price_id_bdt: nil,
            stripe_price_id_usd_annual: nil, stripe_price_id_bdt_annual: nil, sort_order: 3
        )
        service.subscription = UserSubscriptionResponse(
            plan_id: "unlimited", status: "active", current_period_end: nil,
            current_period_start: nil, cancel_at_period_end: false
        )
        let summary = #"{"total_minutes":0,"total_credits":0,"total_requests":0,"period_start":"2026-03-01T00:00:00Z"}"#
        service.usageSummary = try? JSONDecoder().decode(UsageSummaryRow.self, from: Data(summary.utf8))
        service.pendingLocalCredits = 0
    }

    /// The state of an account that has not signed in: nothing billable may be sent.
    func close() {
        let service = SubscriptionService.shared
        service.currentPlan = nil
        service.usageSummary = nil
        service.subscription = nil
    }

    func restore() {
        let service = SubscriptionService.shared
        service.currentPlan = plan
        service.usageSummary = usage
        service.subscription = subscription
        service.pendingLocalCredits = pendingCredits
    }
}
