import Foundation

/// What `change-subscription` reports before a plan change is confirmed.
public struct PlanChangePreview: Decodable, Sendable, Equatable {
    public let version: String
    public let current_plan: String
    public let current_amount: Int?
    public let current_interval: String?
    public let ends_at: String?
    public let cancelling: Bool
    public let has_schedule: Bool
    public let pending_plan: String?
    public let target_plan: String?
    public let target_amount: Int?
    public let target_interval: String?
    public let can_schedule: Bool
}

private struct PlanChangeResult: Decodable { let success: Bool? }

extension SubscriptionService {
    /// Reviews moving the current Stripe subscription to `planId`. Same edge
    /// function the website's billing page uses, so the app no longer sends a
    /// subscriber to the browser just to pick a lower plan.
    public func previewPlanChange(planId: String, interval: String) async throws -> PlanChangePreview {
        try await SupabaseService.shared.callEdgeFunction(
            name: "change-subscription",
            body: ["action": "preview", "plan_id": planId, "interval": interval]
        )
    }

    /// Schedules the reviewed change for the end of the current period.
    /// `version` must be the one the user saw; the server rejects stale ones.
    public func schedulePlanChange(planId: String, interval: String, version: String) async throws {
        let _: PlanChangeResult = try await SupabaseService.shared.callEdgeFunction(
            name: "change-subscription",
            body: [
                "action": "schedule",
                "plan_id": planId,
                "interval": interval,
                "version": version,
                "request_id": UUID().uuidString.lowercased()
            ]
        )
        await refresh()
    }

    /// The `{"error": "..."}` text an edge function returned, when there is one.
    public static func serverMessage(from error: Error) -> String? {
        guard case SupabaseError.apiError(_, let body) = error,
              let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = object["error"] as? String,
              !message.isEmpty else { return nil }
        return message
    }

    /// HTTP status of an edge-function failure, when known.
    public static func serverStatus(from error: Error) -> Int? {
        if case SupabaseError.apiError(let status, _) = error { return status }
        return nil
    }
}

extension PlanRow: Identifiable {}
