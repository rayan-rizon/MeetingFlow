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
    @Published public var packCreditsAvailable: Double = 0
    /// The server's own view of plan, window, and balances. When present it
    /// overrides everything this service would otherwise infer from raw rows.
    @Published public var creditStatus: CreditStatusRow?
    /// Why the server will not admit this Free account's requests from this
    /// device (see `fetchFreeAdmissionRefusal`); nil when it will.
    @Published public private(set) var freeTierRefusal: String?
    @Published public var creditPacks: [CreditPackRow] = []
    @Published public var allPlans: [PlanRow] = []
    @Published public var isLoading = false
    @Published public var hasLoadedInitialData = false

    /// One server snapshot is enough for every surface that asks at the same
    /// time. Sharing it prevents a capture, settings view, and response flow
    /// from each starting the same five-request refresh cascade.
    private var activeRefreshTask: Task<Void, Never>?
    /// Retained after transport failure so Retry uses the same purchase intent.
    /// Removed only after the server returns a usable checkout URL.
    private var checkoutRequestIDs: [String: UUID] = [:]

    /// Billing currency as the server has it, or `nil` before the first fetch.
    ///
    /// The server derives this from the geo-IP of the request and stores it on
    /// the profile row, where the user cannot write it. It is the same value
    /// checkout prices against, which is the point: the panel must not advertise
    /// a taka price that Stripe is then going to charge in dollars.
    @Published public var serverCurrency: String?

    /// Optimistic local estimate of credits consumed but not yet confirmed by the server.
    public var pendingLocalCredits: Double = 0

    // MARK: - Computed

    public var planId: String { subscription?.plan_id ?? "free" }
    public var isFreePlan: Bool { planId == "free" }
    public var isPro: Bool { planId == "pro" || planId == "unlimited" }

    /// Canonical user-facing name for a plan ID.
    ///
    /// The backend keeps `unlimited` as the legacy ID for the Premium tier.
    /// Callers must not infer a display label from `isPro`, because that
    /// capability flag intentionally includes both Pro and Premium.
    nonisolated public static func displayName(forPlanID planID: String, storedName: String? = nil) -> String {
        switch planID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "free":
            return "Free"
        case "starter":
            return "Starter"
        case "pro":
            return "Pro"
        case "premium", "unlimited":
            return "Premium"
        default:
            let trimmedStoredName = storedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmedStoredName.isEmpty {
                return trimmedStoredName
            }
            let trimmedPlanID = planID.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedPlanID.isEmpty ? "Free" : trimmedPlanID.capitalized
        }
    }

    /// One label shared by status-bar/menu and Settings subscription surfaces.
    public var displayPlanName: String {
        Self.displayName(forPlanID: planId, storedName: currentPlan?.name)
    }

    /// Whether the subscription has a payment failure (past_due or unpaid status from Stripe).
    public var hasPaymentFailure: Bool {
        guard let status = subscription?.status else { return false }
        return status == "past_due" || status == "unpaid"
    }

    /// Credits used this billing period (from server summary).
    public var creditsUsed: Double {
        creditStatus?.credits_used ?? usageSummary?.total_credits ?? 0
    }

    /// Credit limit for the current plan (-1 = unlimited).
    public var creditLimit: Int {
        if let creditStatus { return creditStatus.credit_limit }
        guard let currentPlan else { return 200 }
        return isBangladeshi
            ? (currentPlan.credit_limit_bdt ?? currentPlan.credit_limit)
            : currentPlan.credit_limit
    }

    /// Percentage of credit budget consumed (0.0–1.0).
    public var usagePercent: Double {
        guard creditLimit > 0 else { return 0 }
        return min(1.0, (creditsUsed + pendingLocalCredits) / Double(creditLimit))
    }

    /// Models the user is allowed to use.
    public var allowedModels: [String] { currentPlan?.allowed_models ?? AppConfig.planAnswerModels }

    public var availableGeminiModels: [GeminiModel] {
        let resolved = allowedModels.compactMap(GeminiModel.init(rawValue:))
        let preferredOrder: [GeminiModel] = [.gpt6Luna, .deepSeekV4Flash]

        let source = resolved.isEmpty ? preferredOrder : resolved
        var seen = Set<String>()
        let ordered = preferredOrder.filter { model in
            source.contains(model) && seen.insert(model.rawValue).inserted
        }
        let remainder = source.filter { seen.insert($0.rawValue).inserted }
        return ordered + remainder
    }

    /// Check if a specific model is available on the current plan.
    public func isModelAllowed(_ model: GeminiModel) -> Bool {
        allowedModels.contains(model.rawValue)
    }

    /// Current plan's max RPM.
    public var maxRPM: Int { currentPlan?.max_rpm ?? 8 }

    /// Saved profile slots are enforced by the database as well as the UI.
    /// -1 means unlimited.
    public var maxProfiles: Int { currentPlan?.max_profiles ?? 1 }
    public var canCreateProfile: Bool {
        maxProfiles < 0 || ProfileManager.shared.profiles.count < maxProfiles
    }
    public var canUseAIInsights: Bool { currentPlan?.ai_insights_enabled ?? false }

    // MARK: - Multimodal access
    //
    // Screen capture and code analysis are paid features, tiered by what the
    // two vision paths actually cost. The server is the enforcement point —
    // these exist so a control can be disabled with an explanation instead of
    // failing with a 403 after the user has already pressed it.

    public enum VisionTier: String, Sendable {
        case none, basic, advanced
    }

    public var visionTier: VisionTier {
        VisionTier(rawValue: currentPlan?.vision_tier ?? "none") ?? .none
    }

    /// Whether this plan reaches any multimodal path at all.
    public var canUseVision: Bool { visionTier != .none }

    /// Whether this plan reaches the sharper (and dearer) vision model.
    public var canUseAdvancedVision: Bool { visionTier == .advanced }

    /// What one screen analysis is expected to cost on this plan.
    public var visionCreditEstimate: Double {
        canUseAdvancedVision ? AppConfig.creditCostVision : AppConfig.creditCostVisionBasic
    }

    /// Why multimodal is unavailable, phrased for the person reading it.
    public var visionUnavailableReason: String? {
        guard !canUseVision else { return nil }
        return "Screen capture and multimodal analysis are available on Starter and above."
    }

    public var canStartBillableRequest: Bool {
        guard currentPlan != nil, let usageSummary else { return false }
        if freeTierRefusal != nil { return false }
        // Block billable requests when offline beyond the grace period.
        // Cached data older than 24h cannot be trusted for credit enforcement.
        if isUsingCachedData {
            let cachedTimestamp = UserDefaults.standard.double(forKey: Self.cachedRefreshDateKey)
            if cachedTimestamp > 0 {
                let age = Date().timeIntervalSince1970 - cachedTimestamp
                if age > Self.gracePeriodSeconds { return false }
            }
        }
        if creditLimit < 0 { return true }  // unlimited plan
        return (creditsUsed + pendingLocalCredits) < Double(creditLimit)
            || packCreditsAvailable > 0
            || canUseMeetingOverdraft
    }

    /// A meeting that is already running is not cut off the moment credits hit
    /// zero: the server lets it finish on a small overdraft, which the next
    /// credit pack repays. A new meeting cannot start on it.
    public var canUseMeetingOverdraft: Bool {
        guard STTService.shared.isListening, let creditStatus else { return false }
        return creditStatus.meetingOverdraftRemaining > 0
    }

    /// Allowance and packs are spent. During a live meeting this is the moment
    /// the overlay should offer a top-up; outside one, nothing billable starts.
    public var isOutOfCredits: Bool {
        guard creditLimit >= 0 else { return false }
        if let creditStatus { return creditStatus.is_exhausted }
        return creditsUsed + pendingLocalCredits >= Double(creditLimit) && packCreditsAvailable <= 0
    }

    /// The one sentence every surface shows when credits run out: what happened
    /// and the three ways forward, in the order most people want them.
    nonisolated public static func outOfCreditsMessage(resetsAt: Date?) -> String {
        var message = "You're out of credits. Add a credit pack in Settings › Subscription to keep going instantly, or upgrade your plan"
        if let resetsAt {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            message += " — your monthly credits refill on \(formatter.string(from: resetsAt))."
        } else {
            message += "."
        }
        return message
    }

    public var outOfCreditsMessage: String {
        if let freeTierRefusal { return Self.freeTierRefusalMessage(freeTierRefusal) }
        return Self.outOfCreditsMessage(resetsAt: creditsResetDate)
    }

    /// Mirrors the AI endpoints' refusal text for each Free-tier admission code.
    nonisolated public static func freeTierRefusalMessage(_ reason: String) -> String {
        switch reason {
        case "free_device_limit":
            return "Another account already used this Mac's Free credits this month. Upgrade to keep going, or sign in to that account."
        case "disposable_email":
            return "Free credits need a permanent email address. Sign up with your regular email, or upgrade."
        case "duplicate_email":
            return "This email is an alias of an account that already has Free credits. Sign in to that account, or upgrade."
        default:
            return "Free credits are unavailable for this account. Upgrade to keep going."
        }
    }

    /// When the monthly allowance refills, from the server's window.
    public var creditsResetDate: Date? { creditStatus?.resetsAtDate }

    /// Paid access is being held open while Stripe retries a failed renewal.
    public var isInPaymentGrace: Bool { creditStatus?.in_payment_grace ?? false }

    /// Usage threshold alerts.
    public var isNearLimit: Bool { usagePercent >= 0.80 }
    public var isApproachingLimit: Bool { usagePercent >= 0.90 }
    public var isAtLimit: Bool { usagePercent >= 1.0 }

    /// Tracks the last warning threshold fired to avoid duplicate alerts.
    private var lastWarningThreshold: Double = 0

    /// Tracks the last known billing period start to detect period changes.
    private var lastKnownPeriodStart: String?

    /// Credit cost for a given model.
    public static func creditCost(for model: GeminiModel) -> Double {
        // A local estimate only — the proxy settles on what OpenRouter billed.
        switch model {
        case .gpt6Luna, .deepSeekV4Flash:
            return AppConfig.creditCostFlashLite
        }
    }

    /// Record optimistic local credits before server confirms.
    /// E.g., add credits when a request is sent, before the server usage_summaries row updates.
    public func addPendingCredits(_ credits: Double) {
        pendingLocalCredits += credits
        checkUsageThresholds()
    }

    // MARK: - Rolling-Window Abuse Prevention
    // Tracks per-action timestamps in rolling 1-hour window.
    // Only catches bots/loops — normal meeting users never hit these.

    private var actionTimestamps: [String: [Date]] = [
        "response": [], "regeneration": [], "capture": [], "alternatives": [], "intentBubble": []
    ]

    /// Returns true if the action is allowed under the rolling-window hourly cap.
    public func canPerformAction(_ action: String) -> Bool {
        pruneActionTimestamps(for: action)
        let idx = max(0, min(currentPlan?.sort_order ?? 0, AppConfig.hourlyCaps.count - 1))
        let cap = AppConfig.hourlyCaps[idx]
        return (actionTimestamps[action]?.count ?? 0) < cap
    }

    /// Record an action in the rolling-window tracker.
    public func recordAction(_ action: String) {
        actionTimestamps[action, default: []].append(Date())
    }

    private func pruneActionTimestamps(for action: String) {
        let cutoff = Date().addingTimeInterval(-3600)
        actionTimestamps[action] = actionTimestamps[action]?.filter { $0 > cutoff } ?? []
    }

    // MARK: - Regeneration Cooldown

    private var lastRegenerationTime: Date?

    /// Returns true if the cooldown period has elapsed since last regeneration.
    public var canRegenerate: Bool {
        let idx = max(0, min(currentPlan?.sort_order ?? 0, AppConfig.regenerationCooldowns.count - 1))
        let cooldown = AppConfig.regenerationCooldowns[idx]
        guard cooldown > 0, let last = lastRegenerationTime else { return true }
        return Date().timeIntervalSince(last) >= cooldown
    }

    /// Remaining cooldown in seconds (0 if ready).
    public var regenerationCooldownRemaining: Double {
        let idx = max(0, min(currentPlan?.sort_order ?? 0, AppConfig.regenerationCooldowns.count - 1))
        let cooldown = AppConfig.regenerationCooldowns[idx]
        guard let last = lastRegenerationTime else { return 0 }
        return max(0, cooldown - Date().timeIntervalSince(last))
    }

    /// Record that a regeneration was performed (updates cooldown timer).
    public func recordRegeneration() {
        lastRegenerationTime = Date()
    }

    // MARK: - Screen Capture Cooldown

    private var lastCaptureTime: Date?

    /// Returns true if the capture cooldown has elapsed since last capture.
    public var canCapture: Bool {
        let idx = max(0, min(currentPlan?.sort_order ?? 0, AppConfig.screenCaptureCooldowns.count - 1))
        let cooldown = AppConfig.screenCaptureCooldowns[idx]
        guard cooldown > 0, let last = lastCaptureTime else { return true }
        return Date().timeIntervalSince(last) >= cooldown
    }

    /// Record that a screen capture was performed.
    public func recordCapture() {
        lastCaptureTime = Date()
    }

    // MARK: - Intent Bubble Cooldown

    private var lastIntentBubbleTime: Date?

    /// Returns true if the cooldown period has elapsed since last intent bubble tap.
    public var canTapIntentBubble: Bool {
        let idx = max(0, min(currentPlan?.sort_order ?? 0, AppConfig.intentBubbleCooldowns.count - 1))
        let cooldown = AppConfig.intentBubbleCooldowns[idx]
        guard cooldown > 0, let last = lastIntentBubbleTime else { return true }
        return Date().timeIntervalSince(last) >= cooldown
    }

    /// Remaining cooldown in seconds (0 if ready).
    public var intentBubbleCooldownRemaining: Double {
        let idx = max(0, min(currentPlan?.sort_order ?? 0, AppConfig.intentBubbleCooldowns.count - 1))
        let cooldown = AppConfig.intentBubbleCooldowns[idx]
        guard let last = lastIntentBubbleTime else { return 0 }
        return max(0, cooldown - Date().timeIntervalSince(last))
    }

    /// Record that an intent bubble was tapped (updates cooldown timer).
    public func recordIntentBubbleTap() {
        lastIntentBubbleTime = Date()
    }

    /// Publish usage warning events when crossing 80%, 90%, or 100% thresholds.
    private func checkUsageThresholds() {
        let percent = usagePercent
        let thresholds: [Double] = [1.0, 0.9, 0.8]
        for threshold in thresholds {
            if percent >= threshold && lastWarningThreshold < threshold {
                lastWarningThreshold = threshold
                let pct = Int(threshold * 100)
                AppLogger.app.warning("Usage alert: \(pct, privacy: .public)% of monthly limit reached")
                EventBus.shared.publish(.usageWarning(percent: threshold))
                break
            }
        }
    }

    // MARK: - Per-Session Usage

    /// Credits used in the current session (reset on new session).
    @Published public var sessionCredits: Double = 0

    /// AI requests made in the current session.
    @Published public var sessionRequestCount: Int = 0

    /// Reset per-session counters.
    public func resetSessionUsage() {
        sessionCredits = 0
        sessionRequestCount = 0
        lastRegenerationTime = nil
        lastCaptureTime = nil
        lastIntentBubbleTime = nil
    }

    /// Record usage for the current session.
    public func recordSessionUsage(credits: Double, requests: Int = 1) {
        sessionCredits += credits
        sessionRequestCount += requests
    }

    /// Whether user is in Bangladesh (for BDT pricing).
    /// Whether to show taka prices.
    ///
    /// This used to be answered from `TimeZone.current` and `Locale.current` —
    /// three machine settings, all of them a right-click away in System
    /// Settings. Since the BDT Stripe prices are live, switching your Mac's
    /// region to Bangladesh was enough to buy Starter for ৳499 instead of
    /// $9.99. The server decides now, from where the request actually came
    /// from, and the app only renders the answer.
    ///
    /// Before the first successful refresh this is `false`: showing the
    /// international price and correcting it a moment later is recoverable,
    /// whereas showing the local price and charging the international one is
    /// not.
    public var isBangladeshi: Bool {
        serverCurrency?.uppercased() == "BDT"
    }

    // MARK: - Fallback Data

    private let fallbackPlans: [PlanRow] = [
        PlanRow(
            id: "free", name: "Free",
            price_usd_cents: 0, price_bdt_cents: 0,
            credit_limit: 200, credit_limit_bdt: 200, usage_limit_minutes: 11,
            max_rpm: 10, allowed_models: AppConfig.planAnswerModels,
            max_languages: 1, max_history_sessions: 3,
            max_profiles: 1, ai_insights_enabled: false,
            features: nil, vision_tier: "none",
            stripe_price_id_usd: nil, stripe_price_id_bdt: nil,
            stripe_price_id_usd_annual: nil, stripe_price_id_bdt_annual: nil,
            sort_order: 0
        ),
        PlanRow(
            id: "starter", name: "Starter",
            price_usd_cents: 999, price_bdt_cents: 49900,
            credit_limit: 1600, credit_limit_bdt: 650, usage_limit_minutes: 94,
            max_rpm: 20, allowed_models: AppConfig.planAnswerModels,
            max_languages: 3, max_history_sessions: 10,
            max_profiles: 3, ai_insights_enabled: false,
            features: nil, vision_tier: "basic",
            stripe_price_id_usd: "price_1T82jO87jcnM05LFzQQPoEb7",
            stripe_price_id_bdt: "price_1T82jP87jcnM05LFEonQI4ot",
            stripe_price_id_usd_annual: "price_1TD2H487jcnM05LFP2HFYecK", stripe_price_id_bdt_annual: "price_1TD2H487jcnM05LF81IwsGsK",
            sort_order: 1
        ),
        PlanRow(
            id: "pro", name: "Pro",
            price_usd_cents: 1499, price_bdt_cents: 79900,
            credit_limit: 4200, credit_limit_bdt: 1600, usage_limit_minutes: 247,
            max_rpm: 40, allowed_models: AppConfig.planAnswerModels,
            max_languages: 10, max_history_sessions: 50,
            max_profiles: 10, ai_insights_enabled: true,
            features: nil, vision_tier: "advanced",
            stripe_price_id_usd: "price_1T82jP87jcnM05LFYLuCGIv9",
            stripe_price_id_bdt: "price_1T82jQ87jcnM05LFkUNH8Hr2",
            stripe_price_id_usd_annual: "price_1TD2H487jcnM05LFmPQiXmQA", stripe_price_id_bdt_annual: "price_1TD2H587jcnM05LFM2NTV3Bj",
            sort_order: 2
        ),
        PlanRow(
            id: "unlimited", name: "Premium",
            price_usd_cents: 1999, price_bdt_cents: 149900,
            credit_limit: 9000, credit_limit_bdt: 4200, usage_limit_minutes: 529,
            max_rpm: 60, allowed_models: AppConfig.planAnswerModels,
            max_languages: -1, max_history_sessions: -1,
            max_profiles: -1, ai_insights_enabled: true,
            features: nil, vision_tier: "advanced",
            stripe_price_id_usd: "price_1T82jR87jcnM05LFvwh96Cj8",
            stripe_price_id_bdt: "price_1T82jR87jcnM05LFnGoARCTf",
            stripe_price_id_usd_annual: "price_1TD2H587jcnM05LFZjtT6SvH", stripe_price_id_bdt_annual: "price_1TD2H687jcnM05LFa0Qvt8gN",
            sort_order: 3
        )
    ]

    private let fallbackCreditPacks: [CreditPackRow] = [
        CreditPackRow(id: "boost", name: "Boost", credits: 1100, credits_bdt: 350, price_usd_cents: 499, price_bdt_cents: 19900, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 10),
        CreditPackRow(id: "plus", name: "Plus", credits: 2400, credits_bdt: 750, price_usd_cents: 999, price_bdt_cents: 39900, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 20),
        CreditPackRow(id: "power", name: "Power", credits: 5200, credits_bdt: 1400, price_usd_cents: 1999, price_bdt_cents: 69900, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 30),
    ]

    // MARK: - Offline Grace Period

    /// Whether we're running on cached subscription data (network unavailable).
    @Published public var isUsingCachedData = false

    private static let cachedPlansKey = "subscription_cached_plans"
    private static let cachedSubscriptionKey = "subscription_cached_sub"
    private static let cachedUsageKey = "subscription_cached_usage"
    private static let cachedRefreshDateKey = "subscription_cached_date"
    /// Survives a cold start so the panel does not flash the USD price at a
    /// Bangladeshi user on every launch while the region fetch is in flight.
    private static let cachedCurrencyKey = "subscription_cached_currency"
    /// Trust cached subscription data for 24 hours without warning.
    private static let gracePeriodSeconds: TimeInterval = 24 * 3600
    /// Degrade to free tier after 72 hours offline.
    private static let maxGracePeriodSeconds: TimeInterval = 72 * 3600

    // MARK: - Init

    private init() {
        self.allPlans = fallbackPlans
    }

    public func reset() {
        currentPlan = nil
        subscription = nil
        usageSummary = nil
        packCreditsAvailable = 0
        creditStatus = nil
        creditPacks = []
        allPlans = []
        isLoading = false
        hasLoadedInitialData = false
        pendingLocalCredits = 0
        isUsingCachedData = false
        lastRegenerationTime = nil
        lastCaptureTime = nil
        actionTimestamps = ["response": [], "regeneration": [], "capture": [], "alternatives": [], "intentBubble": []]
    }

    // MARK: - Data Loading

    private var lastRefreshStartedAt: Date?

    /// Refresh when the last one is older than `maxAge` seconds — for triggers
    /// that fire often (app activation) but should still see changes made on
    /// the website or another device. Signed-out sessions are skipped.
    public func refreshIfStale(maxAge: TimeInterval) async {
        guard SupabaseService.shared.isAuthenticated else { return }
        if let lastRefreshStartedAt, Date().timeIntervalSince(lastRefreshStartedAt) < maxAge { return }
        await refresh()
    }

    /// Refresh all subscription and usage data from Supabase.
    public func refresh() async {
        lastRefreshStartedAt = Date()
        if let activeRefreshTask {
            await activeRefreshTask.value
            return
        }

        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefresh()
        }
        activeRefreshTask = task
        await task.value
        activeRefreshTask = nil
    }

    private func performRefresh() async {
        isLoading = true

        do {
            // Fetch plans (publicly accessible)
            let fetchedPlans = try await SupabaseService.shared.fetchPlans()
            allPlans = fetchedPlans.isEmpty ? fallbackPlans : fetchedPlans
        } catch {
            AppLogger.network.warning("Plan fetch failed: \(error.localizedDescription) — using fallbacks")
            if allPlans.isEmpty { allPlans = fallbackPlans }
        }

        do {
            let fetchedPacks = try await SupabaseService.shared.fetchCreditPacks()
            creditPacks = fetchedPacks.isEmpty ? fallbackCreditPacks : fetchedPacks
        } catch {
            AppLogger.network.warning("Credit pack fetch failed: \(error.localizedDescription) — using fallbacks")
            if creditPacks.isEmpty { creditPacks = fallbackCreditPacks }
        }

        guard SupabaseService.shared.isAuthenticated else { 
            isLoading = false
            return 
        }

        // Billing region, before anything is priced. A failure here leaves the
        // last known value in place (or nil, which reads as USD) rather than
        // guessing from the machine's locale.
        if let region = try? await fetchBillingRegion() {
            serverCurrency = region.currency?.uppercased()
            UserDefaults.standard.set(serverCurrency, forKey: Self.cachedCurrencyKey)
        } else if serverCurrency == nil {
            serverCurrency = UserDefaults.standard.string(forKey: Self.cachedCurrencyKey)
        }

        do {
            // Fetch user subscription (requires auth)

            // Fetch user subscription
            let subArray: [UserSubscriptionResponse] = try await fetchSubscriptionArray()
            subscription = subArray.first

            // The server decides the effective plan (a lapsed card keeps paid
            // access through the payment grace period; a cancelled one does
            // not) and the allowance window (monthly, even on annual billing).
            // `try?` keeps a desktop build working against a database that
            // predates `get_my_credit_status`.
            creditStatus = try? await SupabaseService.shared.fetchCreditStatus()
            let effectivePlanId = creditStatus?.plan_id ?? planId
            // Free accounts only: paid plans are always admitted.
            freeTierRefusal = effectivePlanId == "free"
                ? (try? await SupabaseService.shared.fetchFreeAdmissionRefusal()) ?? nil
                : nil
            currentPlan = allPlans.first(where: { $0.id == effectivePlanId }) ?? allPlans.first(where: { $0.id == "free" })

            let usageArray = try await SupabaseService.shared.fetchUsageSummary(
                subscriptionPeriodStart: creditStatus?.period_start ?? subscription?.current_period_start
            )
            usageSummary = usageArray.first
            if let creditStatus {
                packCreditsAvailable = creditStatus.pack_credits
            } else {
                let packBalances = (try? await SupabaseService.shared.fetchCreditPackBalance()) ?? []
                packCreditsAvailable = packBalances.first?.available_credits ?? 0
            }

            // Reset usage warning threshold when billing period changes
            if let newPeriod = usageSummary?.period_start, newPeriod != lastKnownPeriodStart {
                lastWarningThreshold = 0
                lastKnownPeriodStart = newPeriod
            }

            // Server data is now authoritative — clear optimistic local estimate
            pendingLocalCredits = 0
            hasLoadedInitialData = true
            isUsingCachedData = false

            // Sync rate limiter to plan RPM and warm the proxy connection
            await GeminiAPIClient.shared.syncBurstLimitToSubscription()
            Task { await GeminiAPIClient.shared.warmConnection() }

            // Persist for offline grace period
            persistToCache()
        } catch {
            AppLogger.network.error("SubscriptionService refresh failed: \(error.localizedDescription, privacy: .public)")
            // Try loading from cache instead of falling back to free tier
            if restoreFromCache() {
                AppLogger.network.info("Using cached subscription data (offline grace period)")
            } else {
                // No cache available — use hardcoded fallbacks
                if allPlans.isEmpty { allPlans = fallbackPlans }
                if currentPlan == nil { currentPlan = allPlans.first(where: { $0.id == "free" }) }
            }
            hasLoadedInitialData = true
        }

        isLoading = false
    }

    // MARK: - Cache Persistence

    private func persistToCache() {
        let defaults = UserDefaults.standard
        if let plansData = try? JSONEncoder().encode(allPlans) {
            defaults.set(plansData, forKey: Self.cachedPlansKey)
        }
        if let subData = try? JSONEncoder().encode(subscription) {
            defaults.set(subData, forKey: Self.cachedSubscriptionKey)
        }
        if let usageData = try? JSONEncoder().encode(usageSummary) {
            defaults.set(usageData, forKey: Self.cachedUsageKey)
        }
        defaults.set(Date().timeIntervalSince1970, forKey: Self.cachedRefreshDateKey)
    }

    /// Attempt to restore subscription state from disk cache.
    /// Returns `true` if cached data was successfully loaded and is within the grace period.
    private func restoreFromCache() -> Bool {
        let defaults = UserDefaults.standard
        let cachedTimestamp = defaults.double(forKey: Self.cachedRefreshDateKey)
        guard cachedTimestamp > 0 else { return false }

        let age = Date().timeIntervalSince1970 - cachedTimestamp

        // Beyond max grace period — force free tier
        if age > Self.maxGracePeriodSeconds {
            AppLogger.network.warning("Cached subscription data expired (>\(Int(Self.maxGracePeriodSeconds / 3600))h) — defaulting to free tier")
            return false
        }

        // Restore plans
        if let plansData = defaults.data(forKey: Self.cachedPlansKey),
           let plans = try? JSONDecoder().decode([PlanRow].self, from: plansData), !plans.isEmpty {
            allPlans = plans
        } else {
            allPlans = fallbackPlans
        }

        // Restore subscription
        if let subData = defaults.data(forKey: Self.cachedSubscriptionKey),
           let sub = try? JSONDecoder().decode(UserSubscriptionResponse.self, from: subData) {
            subscription = sub
        }

        // Restore usage summary to prevent offline quota bypass
        if let usageData = defaults.data(forKey: Self.cachedUsageKey),
           let usage = try? JSONDecoder().decode(UsageSummaryRow.self, from: usageData) {
            usageSummary = usage
        }

        currentPlan = allPlans.first(where: { $0.id == planId }) ?? allPlans.first(where: { $0.id == "free" })
        isUsingCachedData = true

        if age > Self.gracePeriodSeconds {
            AppLogger.network.warning("Cached subscription data is >\(Int(Self.gracePeriodSeconds / 3600))h old — features may be inaccurate")
        }

        return true
    }

    /// The billing region the server has recorded for this account.
    ///
    /// Read-only from the app's point of view: `profiles.currency` and
    /// `profiles.country_code` are trigger-locked against the `authenticated`
    /// role, so this row can be read but not written by the client that reads it.
    private struct BillingRegionRow: Decodable {
        let currency: String?
        let country_code: String?
    }

    private func fetchBillingRegion() async throws -> BillingRegionRow? {
        guard let userId = SupabaseService.shared.currentUser?.id else { return nil }
        let token = try await SupabaseService.shared.getAccessToken()
        let url = URL(
            string: "\(SupabaseService.restURL)/profiles?select=currency,country_code&id=eq.\(userId)&limit=1"
        )!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            AppLogger.network.warning("Billing region fetch failed with HTTP \(http.statusCode)")
            return nil
        }
        return try JSONDecoder().decode([BillingRegionRow].self, from: data).first
    }

    private func fetchSubscriptionArray() async throws -> [UserSubscriptionResponse] {
        func doFetch(token: String) async throws -> (Data, URLResponse) {
            let url = URL(string: "\(SupabaseService.restURL)/user_subscriptions?select=plan_id,status,current_period_end,current_period_start,cancel_at_period_end&limit=1")!
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return try await URLSession.shared.data(for: request)
        }

        var token = try await SupabaseService.shared.getAccessToken()
        var (data, response) = try await doFetch(token: token)

        // Auto-retry once on 401: clear cached token so getAccessToken() forces a refresh
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            AppLogger.network.warning("fetchSubscriptionArray got 401 — forcing token refresh and retrying...")
            SupabaseService.shared.invalidateCachedToken()
            token = try await SupabaseService.shared.getAccessToken()
            (data, response) = try await doFetch(token: token)
        }

        if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
            AppLogger.network.error("fetchSubscriptionArray failed with HTTP \(httpResponse.statusCode)")
            throw SupabaseError.apiError(statusCode: httpResponse.statusCode, message: String(data: data, encoding: .utf8) ?? "Unknown error")
        }
        return try JSONDecoder().decode([UserSubscriptionResponse].self, from: data)
    }


    // MARK: - Stripe Sync

    /// Sync the subscription state directly from Stripe, bypassing the webhook.
    /// Calls the `sync-subscription` edge function which queries Stripe for active
    /// subscriptions and upserts them into the database.
    /// Returns `true` if the subscription was successfully synced (Stripe had an active plan).
    @discardableResult
    public func syncSubscription() async -> Bool {
        guard SupabaseService.shared.isAuthenticated else { return false }

        do {
            let response: SyncSubscriptionResponse = try await SupabaseService.shared.callEdgeFunction(
                name: "sync-subscription",
                body: [String: String]()
            )

            if response.synced {
                // Reload the full subscription state from Supabase now that it's updated
                await refresh()
                AppLogger.network.info("sync-subscription succeeded: plan=\(response.plan_id ?? "unknown")")
            } else {
                AppLogger.network.info("sync-subscription: no active Stripe subscription found (\(response.message ?? ""))")
            }
            return response.synced
        } catch {
            AppLogger.network.error("sync-subscription failed: \(error.localizedDescription, privacy: .public)")
            // Fall through — caller will use DB polling fallback
            return false
        }
    }

    // MARK: - Checkout

    /// Create a Stripe Checkout session and return the URL.
    /// - Parameter billingInterval: "monthly" (default) or "annual".
    public func createCheckout(planId: String, promoCode: String? = nil, billingInterval: String = "monthly") async throws -> URL {
        let intentKey = [
            "plan", planId, billingInterval,
            promoCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        ].joined(separator: ":")
        let requestID = checkoutRequestIDs[intentKey] ?? UUID()
        checkoutRequestIDs[intentKey] = requestID
        var body: [String: Any] = [
            // No "currency": the edge function resolves it server-side and
            // ignores anything sent here.
            "plan_id": planId,
            "billing_interval": billingInterval,
            "success_url": "meetingflow://subscription/success",
            "cancel_url": "meetingflow://subscription/cancel",
        ]
        if let code = promoCode, !code.isEmpty {
            body["promo_code"] = code
        }

        let response: CheckoutResponse = try await SupabaseService.shared.callEdgeFunction(
            name: "create-checkout",
            body: body.merging(["request_id": requestID.uuidString.lowercased()]) { current, _ in current }
        )
        guard let url = URL(string: response.url) else {
            throw SupabaseError.invalidURL
        }
        checkoutRequestIDs.removeValue(forKey: intentKey)
        return url
    }

    /// Create a one-time Stripe Checkout for a non-expiring USD credit pack.
    /// BDT packs are visible for pricing clarity but remain unavailable until
    /// the local payment provider is connected.
    public func createCreditPackCheckout(packId: String) async throws -> URL {
        guard !isBangladeshi else {
            throw SupabaseError.apiError(
                statusCode: 400,
                message: "Local credit-pack payments are coming soon."
            )
        }
        let intentKey = "pack:\(packId)"
        let requestID = checkoutRequestIDs[intentKey] ?? UUID()
        checkoutRequestIDs[intentKey] = requestID
        let response: CheckoutResponse = try await SupabaseService.shared.callEdgeFunction(
            name: "create-checkout",
            body: [
                "pack_id": packId,
                "request_id": requestID.uuidString.lowercased(),
                "success_url": "meetingflow://subscription/success",
                "cancel_url": "meetingflow://subscription/cancel",
            ]
        )
        guard let url = URL(string: response.url) else { throw SupabaseError.invalidURL }
        checkoutRequestIDs.removeValue(forKey: intentKey)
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
        let url = URL(string: "\(SupabaseService.restURL)/rpc/validate_promo_code")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "p_code": code.uppercased().trimmingCharacters(in: .whitespaces),
            "p_user_id": userId,
            "p_currency": serverCurrency?.uppercased() == "BDT" ? "BDT" : "USD"
        ])

        let (data, _) = try await URLSession.shared.data(for: request)
        let results = try JSONDecoder().decode([PromoValidation].self, from: data)
        return results.first ?? PromoValidation(is_valid: false, discount_percent: nil, error_message: "Invalid code")
    }

    // MARK: - Price Formatting

    public func formatPrice(usdCents: Int, bdtCents: Int) -> String {
        if isBangladeshi {
            var actualBdtCents = bdtCents

            // Fallback: if Supabase bdtCents is 0 but it's a paid plan, use local fallback prices
            if bdtCents == 0 && usdCents > 0 {
                if let fallback = fallbackPlans.first(where: { $0.price_usd_cents == usdCents }),
                   fallback.price_bdt_cents > 0 {
                    actualBdtCents = fallback.price_bdt_cents
                } else if usdCents == 999 {
                    actualBdtCents = 49900
                } else if usdCents == 1499 {
                    actualBdtCents = 79900
                } else if usdCents == 1999 {
                    actualBdtCents = 149900
                } else {
                    // Exchange-rate fallback (~120 BDT per USD)
                    actualBdtCents = Int(Double(usdCents) * 1.20)
                }
            }

            let amount = Int(Double(actualBdtCents) / 100.0)
            return "৳\(Self.groupedDigits(amount))"
        } else {
            let amount = Double(usdCents) / 100.0
            return String(format: "$%.2f", amount)
        }
    }

    /// Format a taka amount with a thousands separator, in Latin digits.
    ///
    /// Prices used to be converted to Bengali-Indic numerals inside an otherwise
    /// entirely English panel ("credits/mo", "Upgrade", "/month"). Two problems:
    /// mixed scripts in one price table are hard to scan, and ৪/৭ are close
    /// enough to Latin 8/9 that ৳৪৯৯ reads as ৳899 — a price 80% higher than the
    /// real one. Grouping was also missing, so ৳4,999 rendered as ৳৪৯৯৯.
    ///
    /// If Bengali numerals are wanted later, the whole panel should localise
    /// together rather than the digits alone.
    nonisolated static func groupedDigits(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        // Pin the numbering system — a device set to a Bengali locale would
        // otherwise reintroduce the very digits this replaces.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: number)) ?? String(number)
    }

    // MARK: - Annual Pricing (exact cents matching Stripe prices)

    /// Map monthly USD cents → exact annual total USD cents (matching Stripe).
    private func annualTotalUsdCents(fromMonthly usdCents: Int) -> Int {
        switch usdCents {
        case 999:  return 9999   // Starter: $99.99/yr
        case 1499: return 14999  // Pro:     $149.99/yr
        case 1999: return 19999  // Premium: $199.99/yr
        default:   return Int(Double(usdCents * 12) * 0.84) // Fallback ~16% off
        }
    }

    /// Map monthly BDT cents → exact annual total BDT cents (matching Stripe).
    private func annualTotalBdtCents(fromMonthly bdtCents: Int) -> Int {
        switch bdtCents {
        case 49900:  return 499900   // Starter: ৳4,999/yr
        case 79900:  return 799900   // Pro:     ৳7,999/yr
        case 149900: return 1499900  // Premium: ৳14,999/yr
        default:     return Int(Double(bdtCents * 12) * 0.84)
        }
    }

    /// Format the annual total price for display.
    public func formatAnnualPrice(usdCents: Int, bdtCents: Int) -> String {
        let annualUsd = annualTotalUsdCents(fromMonthly: usdCents)
        let annualBdt = annualTotalBdtCents(fromMonthly: bdtCents)
        return formatPrice(usdCents: annualUsd, bdtCents: annualBdt)
    }

    /// Format the effective monthly price when billed annually (annual / 12).
    public func formatAnnualMonthlyPrice(usdCents: Int, bdtCents: Int) -> String {
        let monthlyUsd = annualTotalUsdCents(fromMonthly: usdCents) / 12
        let monthlyBdt = annualTotalBdtCents(fromMonthly: bdtCents) / 12
        return formatPrice(usdCents: monthlyUsd, bdtCents: monthlyBdt)
    }

    public func effectiveModel(from rawValue: String?) -> GeminiModel {
        let preferred = rawValue.flatMap(GeminiModel.init(rawValue:)) ?? AppConfig.primaryGeminiModel
        guard currentPlan != nil else { return preferred }
        if isModelAllowed(preferred) { return preferred }
        return availableGeminiModels.first ?? AppConfig.primaryGeminiModel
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

struct SyncSubscriptionResponse: Codable {
    let synced: Bool
    let plan_id: String?
    let plan_name: String?
    let status: String?
    let message: String?
    let current_period_end: String?
    let stripe_subscription_id: String?
}


struct PortalResponse: Codable {
    let url: String
}

public struct PromoValidation: Codable {
    public let is_valid: Bool
    public let discount_percent: Int?
    public let error_message: String?
}
