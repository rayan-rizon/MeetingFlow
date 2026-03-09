import Foundation

// MARK: - SubscriptionService

/// Manages subscription state, plan checking, model access, and checkout flows.
/// Acts as the bridge between the app and the Supabase subscription system.
@MainActor
public final class SubscriptionService: ObservableObject {

    // MARK: - Singleton

    public static let shared = SubscriptionService()

    // MARK: - Published State

    @Published public var currentPlan: PlanRow?
    @Published public var subscription: UserSubscriptionResponse?
    @Published public var usageSummary: UsageSummaryRow?
    @Published public var allPlans: [PlanRow] = []
    @Published public var isLoading = false
    @Published public var hasLoadedInitialData = false

    /// Optimistic local estimate of minutes consumed but not yet reflected in server data.
    public var pendingLocalMinutes: Double = 0

    // MARK: - Computed

    public var planId: String { subscription?.plan_id ?? "free" }
    public var isFreePlan: Bool { planId == "free" }
    public var isPro: Bool { planId == "pro" || planId == "unlimited" }

    /// Minutes used this billing period.
    public var minutesUsed: Double { usageSummary?.total_minutes ?? 0 }

    /// Minutes allowed by current plan.
    public var minutesLimit: Int { currentPlan?.usage_limit_minutes ?? 20 }

    /// Percentage of usage consumed.
    public var usagePercent: Double {
        guard minutesLimit > 0 else { return 0 }
        return min(1.0, minutesUsed / Double(minutesLimit))
    }

    /// Models the user is allowed to use.
    public var allowedModels: [String] { currentPlan?.allowed_models ?? ["gemini-2.5-flash-lite"] }

    public var availableGeminiModels: [GeminiModel] {
        let resolved = allowedModels.compactMap(GeminiModel.init(rawValue:))
        return resolved.isEmpty ? GeminiModel.allCases : resolved
    }

    /// Check if a specific model is available on the current plan.
    public func isModelAllowed(_ model: GeminiModel) -> Bool {
        allowedModels.contains(model.rawValue)
    }

    /// Current plan's max RPM.
    public var maxRPM: Int { currentPlan?.max_rpm ?? 8 }

    public var canStartBillableRequest: Bool {
        guard let currentPlan, let usageSummary else { return false }
        if currentPlan.usage_limit_minutes < 0 { return true }
        return (usageSummary.total_minutes + pendingLocalMinutes) < Double(currentPlan.usage_limit_minutes)
    }

    /// Record optimistic local minutes before server confirms (e.g., STT audio duration).
    public func addPendingMinutes(_ minutes: Double) {
        pendingLocalMinutes += minutes
    }

    /// Whether user is in Bangladesh (for BDT pricing).
    public var isBangladeshi: Bool {
        // Check timezone, currency, and region for better reliability
        let tz = TimeZone.current.identifier
        if tz == "Asia/Dhaka" { return true }
        
        let currency = Locale.current.currency?.identifier ?? ""
        if currency == "BDT" { return true }
        
        let regionCode = Locale.current.region?.identifier ?? ""
        return regionCode == "BD"
    }

    // MARK: - Fallback Data

    private let fallbackPlans: [PlanRow] = [
        PlanRow(id: "free", name: "Free", price_usd_cents: 0, price_bdt_cents: 0, usage_limit_minutes: 20, max_rpm: 8, allowed_models: ["gemini-2.5-flash-lite", "gpt-4o-mini"], max_languages: 1, max_history_sessions: 3, features: nil, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 0),
        PlanRow(id: "starter", name: "Starter", price_usd_cents: 499, price_bdt_cents: 49900, usage_limit_minutes: 120, max_rpm: 15, allowed_models: ["gemini-2.5-flash-lite", "gpt-4o-mini", "gpt-4o"], max_languages: 3, max_history_sessions: 10, features: nil, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 1),
        PlanRow(id: "pro", name: "Pro", price_usd_cents: 1499, price_bdt_cents: 79900, usage_limit_minutes: 600, max_rpm: 30, allowed_models: ["gemini-2.5-flash-lite", "gpt-4o-mini", "gpt-4o", "gemini-1.5-pro"], max_languages: 10, max_history_sessions: 50, features: nil, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 2),
        PlanRow(id: "unlimited", name: "Premium", price_usd_cents: 2000, price_bdt_cents: 149900, usage_limit_minutes: 1200, max_rpm: 60, allowed_models: ["gemini-2.5-flash-lite", "gpt-4o-mini", "gpt-4o", "gemini-1.5-pro", "gpt-4-turbo"], max_languages: -1, max_history_sessions: -1, features: nil, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 3)
    ]

    // MARK: - Init

    private init() {}

    public func reset() {
        currentPlan = nil
        subscription = nil
        usageSummary = nil
        allPlans = []
        isLoading = false
        hasLoadedInitialData = false
        pendingLocalMinutes = 0
    }

    // MARK: - Data Loading

    /// Refresh all subscription and usage data from Supabase.
    public func refresh() async {
        guard SupabaseService.shared.isAuthenticated else { return }
        isLoading = true

        do {
            // Fetch plans
            let fetchedPlans = try await SupabaseService.shared.fetchPlans()
            allPlans = fetchedPlans.isEmpty ? fallbackPlans : fetchedPlans

            // Fetch user subscription
            let subArray: [UserSubscriptionResponse] = try await fetchSubscriptionArray()
            subscription = subArray.first

            // Set current plan (default to free if not found)
            currentPlan = allPlans.first(where: { $0.id == planId }) ?? allPlans.first(where: { $0.id == "free" })

            // Fetch usage
            let usageArray = try await SupabaseService.shared.fetchUsageSummary()
            usageSummary = usageArray.first

            // Server data is now authoritative — clear optimistic local estimate
            pendingLocalMinutes = 0
            hasLoadedInitialData = true
        } catch {
            AppLogger.network.error("SubscriptionService refresh failed: \(error.localizedDescription, privacy: .public)")
            // Use defaults on error to keep app usable
            if allPlans.isEmpty { allPlans = fallbackPlans }
            if currentPlan == nil { currentPlan = allPlans.first(where: { $0.id == "free" }) }
            hasLoadedInitialData = true
        }

        isLoading = false
    }

    private func fetchSubscriptionArray() async throws -> [UserSubscriptionResponse] {
        let token = try await SupabaseService.shared.getAccessToken()
        let url = URL(string: "https://rapewbvtyyscdjrmpqxc.supabase.co/rest/v1/user_subscriptions?select=plan_id,status,current_period_end,cancel_at_period_end&limit=1")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode([UserSubscriptionResponse].self, from: data)
    }

    // MARK: - Checkout

    /// Create a Stripe Checkout session and return the URL.
    public func createCheckout(planId: String, promoCode: String? = nil) async throws -> URL {
        var body: [String: Any] = [
            "plan_id": planId,
            "success_url": "meetingflow://subscription/success",
            "cancel_url": "meetingflow://subscription/cancel",
        ]
        if let code = promoCode, !code.isEmpty {
            body["promo_code"] = code
        }

        let response: CheckoutResponse = try await SupabaseService.shared.callEdgeFunction(
            name: "create-checkout",
            body: body
        )
        guard let url = URL(string: response.url) else {
            throw SupabaseError.invalidURL
        }
        return url
    }

    /// Create a Stripe Customer Portal session and return the URL.
    public func createPortal() async throws -> URL {
        let response: PortalResponse = try await SupabaseService.shared.callEdgeFunction(
            name: "create-portal",
            body: ["return_url": "meetingflow://settings"]
        )
        guard let url = URL(string: response.url) else {
            throw SupabaseError.invalidURL
        }
        return url
    }

    // MARK: - Promo Code Validation

    public func validatePromoCode(_ code: String) async throws -> PromoValidation {
        guard let userId = SupabaseService.shared.currentUser?.id else {
            throw SupabaseError.notAuthenticated
        }

        let token = try await SupabaseService.shared.getAccessToken()
        let url = URL(string: "https://rapewbvtyyscdjrmpqxc.supabase.co/rest/v1/rpc/validate_promo_code")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "p_code": code.uppercased().trimmingCharacters(in: .whitespaces),
            "p_user_id": userId
        ])

        let (data, _) = try await URLSession.shared.data(for: request)
        let results = try JSONDecoder().decode([PromoValidation].self, from: data)
        return results.first ?? PromoValidation(is_valid: false, discount_percent: nil, error_message: "Invalid code")
    }

    // MARK: - Price Formatting

    public func formatPrice(usdCents: Int, bdtCents: Int) -> String {
        if isBangladeshi {
            var actualBdtCents = bdtCents
            
            // Fallback logic: if Supabase bdtCents is 0 but it's a paid plan, use local fallback prices
            if bdtCents == 0 && usdCents > 0 {
                if let fallback = fallbackPlans.first(where: { $0.price_usd_cents == usdCents }), fallback.price_bdt_cents > 0 {
                    actualBdtCents = fallback.price_bdt_cents
                } else if usdCents == 499 {
                    actualBdtCents = 49900
                } else if usdCents == 1499 {
                    actualBdtCents = 79900
                } else if usdCents == 2000 {
                    actualBdtCents = 149900
                }
            }
            
            let amount = Int(Double(actualBdtCents) / 100.0)
            return "৳\(toBanglaDigits(amount))"
        } else {
            let amount = Double(usdCents) / 100.0
            return String(format: "$%.2f", amount)
        }
    }

    private func toBanglaDigits(_ number: Int) -> String {
        let englishDigits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"]
        let banglaDigits = ["০", "১", "২", "৩", "৪", "৫", "৬", "৭", "৮", "৯"]
        
        var result = String(number)
        for (index, digit) in englishDigits.enumerated() {
            result = result.replacingOccurrences(of: digit, with: banglaDigits[index])
        }
        return result
    }

    public func effectiveModel(from rawValue: String?) -> GeminiModel {
        let preferred = rawValue.flatMap(GeminiModel.init(rawValue:)) ?? .gemini25Flash
        guard currentPlan != nil else { return preferred }
        if isModelAllowed(preferred) { return preferred }
        return availableGeminiModels.first ?? .gemini25FlashLite
    }

    public func clampModelRawValue(_ rawValue: String?) -> String {
        effectiveModel(from: rawValue).rawValue
    }
}

// MARK: - Response Types

struct CheckoutResponse: Codable {
    let url: String
    let session_id: String?
}

struct PortalResponse: Codable {
    let url: String
}

public struct PromoValidation: Codable {
    public let is_valid: Bool
    public let discount_percent: Int?
    public let error_message: String?
}
