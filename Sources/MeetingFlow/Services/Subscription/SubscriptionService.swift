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
    /// Automatic Credit Boost purchases; nil until loaded, or on a server
    /// without the feature, which hides the setting.
    @Published public private(set) var autoTopUp: AutoTopUpStatus?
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


    /// Optimistic local estimate of credits consumed but not yet confirmed by the server.
    public var pendingLocalCredits: Double = 0

    // MARK: - Computed

    /// The plan the server is honouring right now. `get_my_credit_status` applies
    /// the entitlement rules (renewal grace, lapsed cards, cancellations); the raw
    /// subscription row does not, and is only the fallback while that has not
    /// loaded. Every surface reads this one value, so the account footer, the
    /// billing page and feature gates can never disagree about the plan.
    public var planId: String { creditStatus?.plan_id ?? subscription?.plan_id ?? "free" }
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
    #if DEBUG
    /// `meetingflow://debug/credits?left=N` shows the Plans page as if only N
    /// allowance credits were left, to screenshot the low-balance states. Display
    /// only: nothing is sent to the server. `?left=real` clears it.
    @Published public var debugCreditsLeftOverride: Double?

    /// `meetingflow://debug/topup?stage=…` shows the meeting top-up strip at one
    /// of its stages without a running meeting or a real balance. Display only.
    struct DebugTopUpPreview: Equatable {
        var creditsLeft: Double
        var reserveCredits: Double
        var outOfCredits: Bool
        var showsPacks = false
    }
    @Published var debugTopUpPreview: DebugTopUpPreview?
    #endif

    public var creditsUsed: Double {
        #if DEBUG
        if let left = debugCreditsLeftOverride, let limit = creditStatus?.credit_limit ?? currentPlan?.credit_limit, limit > 0 {
            return max(0, Double(limit) - left)
        }
        #endif
        return creditStatus?.credits_used ?? usageSummary?.total_credits ?? 0
    }

    /// Credit limit for the current plan (-1 = unlimited).
    public var creditLimit: Int {
        if let creditStatus { return creditStatus.credit_limit }
        guard let currentPlan else { return 200 }
        return currentPlan.credit_limit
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
        let preferredOrder: [GeminiModel] = GeminiModel.selectable + [.deepSeekV4Flash]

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

    /// The answer model the user picked in Settings, clamped to the plan.
    public var selectedAnswerModel: GeminiModel {
        effectiveModel(from: UserDefaults.standard.string(forKey: "selectedModel"))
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
        // Unknown is not empty: never upsell credits we could not even read.
        guard creditLimit >= 0, !isAccountUnreachable else { return false }
        if let creditStatus { return creditStatus.is_exhausted }
        return creditsUsed + pendingLocalCredits >= Double(creditLimit) && packCreditsAvailable <= 0
    }

    /// The one sentence every surface shows when credits run out: what happened
    /// and the ways forward, in the order most people want them. Boost packs are
    /// sold to paid plans only, so Free is pointed at a plan instead.
    nonisolated public static func outOfCreditsMessage(resetsAt: Date?, canBuyPacks: Bool = true) -> String {
        var message = canBuyPacks
            ? "You're out of credits. Add a Boost pack in Settings › Subscription to keep going instantly, or upgrade your plan"
            : "You're out of credits. Choose a plan in Settings › Subscription to keep going"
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

    /// Shown instead of the out-of-credits upsell when the gate is closed only
    /// because the account could not be loaded. A Supabase outage used to tell
    /// paying users they had run out of credits and offer them a Boost pack.
    nonisolated public static let accountUnreachableMessage =
        "Can't reach Meeting Flow right now, so answers are paused. Your plan and credits are safe — this retries automatically."

    public var outOfCreditsMessage: String {
        if isAccountUnreachable { return Self.accountUnreachableMessage }
        if let freeTierRefusal { return Self.freeTierRefusalMessage(freeTierRefusal) }
        return Self.outOfCreditsMessage(resetsAt: creditsResetDate, canBuyPacks: !isFreePlan)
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

    /// Record optimistic local credits before server confirms.
    /// E.g., add credits when a request is sent, before the server usage_summaries row updates.
    @Published public private(set) var pendingAIRequests = 0
    private var meteredRequests = Set<UUID>()
    private var reconciliationTask: Task<Void, Never>?

    public func beginMeteredAIRequest() -> UUID {
        let id = UUID()
        meteredRequests.insert(id)
        pendingAIRequests = meteredRequests.count
        return id
    }

    public func finishMeteredAIRequest(_ id: UUID) {
        guard meteredRequests.remove(id) != nil else { return }
        pendingAIRequests = meteredRequests.count
        reconcileAIUsage()
    }

    /// Refresh on every terminal path, including cancellation and malformed output.
    /// Do not invent a fixed per-click charge: the server settles provider usage.
    /// The second pass catches a settlement that lands after the first.
    public func reconcileAIUsage() {
        reconciliationTask?.cancel()
        reconciliationTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            await refreshUsage()
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            await refreshUsage()
        }
    }

    /// After an AI request only the balance moves, so only the balance is
    /// re-read: two calls instead of the full refresh's six. Anything else
    /// that changed (plan, payment state, billing window, a pack bought or
    /// auto-topped-up) falls through to the full refresh, as does every case
    /// the full refresh handles specially (first load, cached or unreachable
    /// account, a failed read).
    public func refreshUsage() async {
        guard hasLoadedInitialData, !isUsingCachedData, !isAccountUnreachable,
              activeRefreshTask == nil, SupabaseService.shared.isAuthenticated,
              let previous = creditStatus else {
            AppLogger.network.debug("Usage refresh needs the full refresh: loaded=\(self.hasLoadedInitialData) cached=\(self.isUsingCachedData) unreachable=\(self.isAccountUnreachable) busy=\(self.activeRefreshTask != nil) status=\(self.creditStatus != nil)")
            await refresh()
            return
        }
        do {
            guard let status = try await SupabaseService.shared.fetchCreditStatus(),
                  Self.usageRefreshSuffices(previous: previous, current: status) else {
                await refresh()
                return
            }
            let usageArray = try await SupabaseService.shared.fetchUsageSummary(
                subscriptionPeriodStart: status.period_start
            )
            creditStatus = status
            usageSummary = usageArray.first
            packCreditsAvailable = status.pack_credits
            pendingLocalCredits = 0
            persistToCache()
        } catch {
            await refresh()
        }
    }

    /// True when the server's view differs from the last one only in what an
    /// AI request spends: credits used, overdraft used, and pack credits
    /// going down. A pack balance that went up is a purchase or an auto
    /// top-up, which also changes the auto top-up counter: full refresh.
    nonisolated static func usageRefreshSuffices(previous: CreditStatusRow, current: CreditStatusRow) -> Bool {
        current.plan_id == previous.plan_id
            && current.subscription_status == previous.subscription_status
            && current.in_payment_grace == previous.in_payment_grace
            && current.grace_ends_at == previous.grace_ends_at
            && current.period_start == previous.period_start
            && current.resets_at == previous.resets_at
            && current.credit_limit == previous.credit_limit
            && current.overdraft_limit == previous.overdraft_limit
            && current.pack_credits <= previous.pack_credits
    }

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

    // MARK: - Fallback Data

    private let fallbackPlans: [PlanRow] = [
        PlanRow(
            id: "free", name: "Free",
            price_usd_cents: 0, price_bdt_cents: 0,
            credit_limit: 120, credit_limit_bdt: nil, usage_limit_minutes: 26,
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
            price_usd_cents: 999, price_bdt_cents: 0,
            credit_limit: 1000, credit_limit_bdt: nil, usage_limit_minutes: 222,
            max_rpm: 20, allowed_models: AppConfig.planAnswerModels,
            max_languages: 3, max_history_sessions: 10,
            max_profiles: 3, ai_insights_enabled: false,
            features: nil, vision_tier: "basic",
            stripe_price_id_usd: "price_1T82jO87jcnM05LFzQQPoEb7",
            stripe_price_id_bdt: nil,
            stripe_price_id_usd_annual: "price_1TD2H487jcnM05LFP2HFYecK", stripe_price_id_bdt_annual: nil,
            sort_order: 1
        ),
        PlanRow(
            id: "pro", name: "Pro",
            price_usd_cents: 1499, price_bdt_cents: 0,
            credit_limit: 2500, credit_limit_bdt: nil, usage_limit_minutes: 555,
            max_rpm: 40, allowed_models: AppConfig.planAnswerModels,
            max_languages: 10, max_history_sessions: 50,
            max_profiles: 10, ai_insights_enabled: true,
            features: nil, vision_tier: "advanced",
            stripe_price_id_usd: "price_1T82jP87jcnM05LFYLuCGIv9",
            stripe_price_id_bdt: nil,
            stripe_price_id_usd_annual: "price_1TD2H487jcnM05LFmPQiXmQA", stripe_price_id_bdt_annual: nil,
            sort_order: 2
        ),
        PlanRow(
            id: "unlimited", name: "Premium",
            price_usd_cents: 1999, price_bdt_cents: 0,
            credit_limit: 5000, credit_limit_bdt: nil, usage_limit_minutes: 1111,
            max_rpm: 60, allowed_models: AppConfig.premiumPlanAnswerModels,
            max_languages: -1, max_history_sessions: -1,
            max_profiles: -1, ai_insights_enabled: true,
            features: nil, vision_tier: "advanced",
            stripe_price_id_usd: "price_1T82jR87jcnM05LFvwh96Cj8",
            stripe_price_id_bdt: nil,
            stripe_price_id_usd_annual: "price_1TD2H587jcnM05LFZjtT6SvH", stripe_price_id_bdt_annual: nil,
            sort_order: 3
        )
    ]

    private let fallbackCreditPacks: [CreditPackRow] = [
        CreditPackRow(id: "boost", name: "Boost", credits: 250, credits_bdt: 250, price_usd_cents: 499, price_bdt_cents: 0, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 10),
        CreditPackRow(id: "plus", name: "Plus", credits: 550, credits_bdt: 550, price_usd_cents: 999, price_bdt_cents: 0, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 20),
        CreditPackRow(id: "power", name: "Power", credits: 1200, credits_bdt: 1200, price_usd_cents: 1999, price_bdt_cents: 0, stripe_price_id_usd: nil, stripe_price_id_bdt: nil, sort_order: 30),
    ]

    // MARK: - Offline Grace Period

    /// Whether we're running on cached subscription data (network unavailable).
    @Published public var isUsingCachedData = false

    private static let cachedPlansKey = "subscription_cached_plans"
    private static let cachedSubscriptionKey = "subscription_cached_sub"
    private static let cachedUsageKey = "subscription_cached_usage"
    private static let cachedRefreshDateKey = "subscription_cached_date"
    /// Whose subscription the cache holds. Without it, signing in as a second
    /// account after a failed refresh restored the first account's plan.
    private static let cachedUserKey = "subscription_cached_user"
    /// Trust cached subscription data for 24 hours without warning.
    nonisolated private static let gracePeriodSeconds: TimeInterval = 24 * 3600
    /// Degrade to free tier after 72 hours offline.
    private static let maxGracePeriodSeconds: TimeInterval = 72 * 3600

    /// The last refresh failed for a reason on the network or server side and
    /// there is no trustworthy plan to fall back on. Billable requests are
    /// blocked either way; this decides which message explains why.
    @Published public private(set) var isAccountUnreachable = false
    private var unreachableRetryTask: Task<Void, Never>?
    private var unreachableRetryAttempt = 0

    /// Whether a failed refresh leaves the gate closed for a reason the user
    /// cannot fix by buying credits. A definitive auth rejection is excluded:
    /// that is a sign-in problem, handled by the session flow.
    nonisolated static func refreshFailureIsUnreachable(
        _ error: Error,
        hasUsage: Bool,
        cacheAge: TimeInterval?
    ) -> Bool {
        guard !SupabaseService.isDefinitiveAuthRejection(error) else { return false }
        guard hasUsage else { return true }
        if let cacheAge, cacheAge > gracePeriodSeconds { return true }
        return false
    }

    /// 5s, 10s, 20s … capped at a minute, until a refresh succeeds.
    private func scheduleUnreachableRetry() {
        unreachableRetryTask?.cancel()
        let delay = min(60, 5 << min(unreachableRetryAttempt, 4))
        unreachableRetryAttempt += 1
        unreachableRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.isAccountUnreachable else { return }
            await self.refresh()
        }
    }

    private func clearUnreachable() {
        isAccountUnreachable = false
        unreachableRetryTask?.cancel()
        unreachableRetryTask = nil
        unreachableRetryAttempt = 0
    }

    /// Turns automatic Credit Boost purchases on (recording consent) or off.
    func setAutoTopUp(enabled: Bool, packId: String) async throws {
        autoTopUp = try await SupabaseService.shared.setAutoTopUp(enabled: enabled, packId: packId)
    }

    #if DEBUG
    /// `meetingflow://debug/auto-top-up?state=…` previews the setting.
    func debugSetAutoTopUp(_ status: AutoTopUpStatus?) { autoTopUp = status }
    #endif

    #if DEBUG
    /// `meetingflow://debug/simulate-failure?kind=outage`.
    func debugSetAccountUnreachable(_ on: Bool) {
        if on { isAccountUnreachable = true } else { clearUnreachable() }
    }
    #endif

    // MARK: - Init

    private init() {
        self.allPlans = fallbackPlans
    }

    public func reset() {
        reconciliationTask?.cancel()
        reconciliationTask = nil
        meteredRequests.removeAll()
        pendingAIRequests = 0
        autoTopUp = nil
        LiveMeetingNotesService.shared.reset()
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
        clearUnreachable()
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
            // A failed read keeps the last known setting: a blip must not make
            // the row vanish. Only a server without the feature leaves it nil.
            do {
                autoTopUp = try await SupabaseService.shared.fetchAutoTopUp()
            } catch {
                AppLogger.network.warning("Auto top-up status unavailable: \(error.localizedDescription, privacy: .public)")
            }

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
            clearUnreachable()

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
            let cachedAt = UserDefaults.standard.double(forKey: Self.cachedRefreshDateKey)
            let unreachable = Self.refreshFailureIsUnreachable(
                error,
                hasUsage: usageSummary != nil,
                cacheAge: isUsingCachedData && cachedAt > 0 ? Date().timeIntervalSince1970 - cachedAt : nil
            )
            if unreachable {
                isAccountUnreachable = true
                scheduleUnreachableRetry()
            } else {
                clearUnreachable()
            }
            hasLoadedInitialData = true
        }

        isLoading = false
    }

    // MARK: - Cache Persistence

    private func persistToCache() {
        let defaults = UserDefaults.standard
        defaults.set(SupabaseService.shared.currentUser?.id, forKey: Self.cachedUserKey)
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
        // Another account's plan must never stand in for this one's.
        guard let cachedUser = defaults.string(forKey: Self.cachedUserKey),
              cachedUser == SupabaseService.shared.currentUser?.id else { return false }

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
        if let quotedPlan = allPlans.first(where: { $0.id == planId }) {
            body["expected_price_usd_cents"] = billingInterval == "annual" ? quotedPlan.annualPriceUsdCents : quotedPlan.price_usd_cents
        }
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

    /// Create a one-time Stripe Checkout for a 30-day USD Credit Boost pack.
    public func createCreditPackCheckout(packId: String) async throws -> URL {
        let intentKey = "pack:\(packId)"
        let requestID = checkoutRequestIDs[intentKey] ?? UUID()
        checkoutRequestIDs[intentKey] = requestID
        let response: CheckoutResponse = try await SupabaseService.shared.callEdgeFunction(
            name: "create-checkout",
            body: [
                "pack_id": packId,
                "request_id": requestID.uuidString.lowercased(),
                // The query tells the return handler a pack was bought, not a plan.
                "success_url": "meetingflow://subscription/success?purchase=pack",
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
        let url = URL(string: "\(SupabaseService.restURL)/rpc/validate_signup_promo")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "p_code": code.uppercased().trimmingCharacters(in: .whitespaces),
            "p_user_id": userId,
            "p_plan_id": NSNull()
        ])

        let (data, _) = try await URLSession.shared.data(for: request)
        let results = try JSONDecoder().decode([PromoValidation].self, from: data)
        return results.first ?? PromoValidation(is_valid: false, discount_percent: nil, error_message: "Invalid code")
    }

    // MARK: - Price Formatting

    /// Every price is global USD; Bangladesh (BDT) pricing was retired on
    /// 2026-09-27.
    public func formatPrice(usdCents: Int) -> String {
        String(format: "$%.2f", Double(usdCents) / 100.0)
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

    /// Format the annual total price for display.
    public func formatAnnualPrice(usdCents: Int, annualCents: Int? = nil) -> String {
        formatPrice(usdCents: annualCents ?? annualTotalUsdCents(fromMonthly: usdCents))
    }

    /// Format the effective monthly price when billed annually (annual / 12).
    public func formatAnnualMonthlyPrice(usdCents: Int, annualCents: Int? = nil) -> String {
        formatPrice(usdCents: (annualCents ?? annualTotalUsdCents(fromMonthly: usdCents)) / 12)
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
