import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

// MARK: - SubscriptionView

/// Beautiful settings tab showing current plan, usage meters, plan comparison, promo codes, and billing management.
struct SubscriptionView: View {

    @ObservedObject var subscriptionService = SubscriptionService.shared
    @ObservedObject var auth = SupabaseService.shared
    
    @State private var promoCode = ""
    @State private var promoMessage: String?
    @State private var promoIsValid: Bool?
    @State private var isCheckingPromo = false
    @State private var upgradingPlanId: String? = nil
    @State private var buyingPackId: String? = nil
    @State private var isAnnualBilling = false
    @State private var showSuccessBanner = false
    @State private var successPlanName: String = ""
    @State private var checkoutError: String? = nil
    @State private var showCheckoutError = false
    @State private var isManuallyRefreshing = false
    @State private var isSyncing = false
    @State private var refreshTimer: Timer? = nil

    var body: some View {
        VStack(spacing: 24) {
            // Success banner after checkout
            if showSuccessBanner {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color.green.opacity(0.2))
                            .frame(width: 28, height: 28)
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                            .font(.system(size: 15))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(successPlanName.isEmpty ? "Subscription Activated" : "Upgraded to \(successPlanName)!")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.primary)
                        Text("Your new plan is now active")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { showSuccessBanner = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.green.opacity(0.1))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.green.opacity(0.25), lineWidth: 1)
                        )
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Payment failure banner
            if subscriptionService.hasPaymentFailure {
                paymentFailureBanner
            }

            // Content based on auth state
            if !auth.isAuthenticated {
                signedOutHero
            } else {
                // Current Plan Card
                currentPlanCard

                // Usage Meters
                usageSection
            }

            // Plan Comparison
            planComparisonSection

            if auth.isAuthenticated {
                creditPackSection

                // Promo Code
                promoCodeSection

                // Billing Management
                billingSection
            } else {
                // Simplified footer for signed out
                Text("Join thousands of professionals using Meeting Flow Pro.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
            }
        }
        .task {
            await subscriptionService.refresh()
        }
        .onAppear {
            // Periodic refresh every 5 min to pick up Stripe admin changes
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
                Task { @MainActor in
                    await subscriptionService.refresh()
                }
            }
        }
        .onDisappear {
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .subscriptionUpgraded)) { notification in
            // Extract plan name from notification userInfo
            let planName = notification.userInfo?["planName"] as? String ?? ""
            successPlanName = planName
            // Data is already fresh from AppDelegate's syncSubscription() call
            withAnimation(.spring(response: 0.4)) {
                showSuccessBanner = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                withAnimation(.easeOut(duration: 0.3)) {
                    showSuccessBanner = false
                }
            }
        }
        .alert("Checkout Failed", isPresented: $showCheckoutError, actions: {
            Button("Try Again") {
                // User can tap Upgrade again after dismissing
            }
            Button("Cancel", role: .cancel) {}
        }, message: {
            Text(checkoutError ?? "Could not open the checkout page. Please check your connection and try again.")
        })
    }

    // MARK: - Signed Out Hero

    private var signedOutHero: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [.brandOrange.opacity(0.3), .purple.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 80, height: 80)
                    .blur(radius: 20)
                
                Image(systemName: "sparkles")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(LinearGradient(colors: [.brandOrange, .white], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .padding(.bottom, 8)
            
            VStack(spacing: 8) {
                Text("Ready to Go Pro?")
                    .font(.system(size: 28, weight: .bold))
                
                Text("Unlock unlimited AI-powered meeting insights, advanced models, and personalized interview preparation.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
            
            Button {
                (NSApp.delegate as? AppDelegate)?.showAuthGate()
            } label: {
                Text("Sign In to Unlock")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(Color.brandOrange)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    // MARK: - Current Plan Card

    private var currentPlanCard: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Current Plan")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Text(subscriptionService.currentPlan?.name ?? "Free")
                            .font(.system(size: 22, weight: .bold))

                        planBadge
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    if !subscriptionService.isFreePlan {
                        Text(subscriptionService.formatPrice(
                            usdCents: subscriptionService.currentPlan?.price_usd_cents ?? 0,
                            bdtCents: subscriptionService.currentPlan?.price_bdt_cents ?? 0
                        ))
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.brandOrange)

                        Text("/month")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let sub = subscriptionService.subscription,
               let periodEnd = sub.current_period_end {
                HStack {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text("Renews: \(formattedDate(periodEnd))")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    if sub.cancel_at_period_end == true {
                        Text("Cancels at period end")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.brandOrange)
                    }
                }
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(.ultraThinMaterial.opacity(0.3))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    private var planBadge: some View {
        Group {
            switch subscriptionService.planId {
            case "starter":
                Text("STARTER")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.blue.opacity(0.2))
                    .foregroundColor(.blue)
                    .clipShape(Capsule())
            case "pro":
                Text("PRO")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.purple)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
            case "unlimited":
                Text("PREMIUM")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LinearGradient(colors: [Color(red: 0.85, green: 0.65, blue: 0.15), Color(red: 0.95, green: 0.75, blue: 0.25)], startPoint: .leading, endPoint: .trailing))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
            default:
                EmptyView()
            }
        }
    }

    // MARK: - Usage Section

    private var usageSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Usage This Period")
                .font(.system(size: 13, weight: .semibold))

            // Credits usage bar
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Credits Used")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    let totalUsed = Int(subscriptionService.creditsUsed + subscriptionService.pendingLocalCredits)
                    if subscriptionService.creditLimit == -1 {
                        Text("\(totalUsed) / ∞ credits")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    } else {
                        Text("\(totalUsed) / \(subscriptionService.creditLimit) credits")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 8)

                        RoundedRectangle(cornerRadius: 4)
                            .fill(usageColor)
                            .frame(width: max(4, geo.size.width * min(max(subscriptionService.usagePercent, 0), 1)), height: 8)
                            .animation(.easeInOut(duration: 0.5), value: subscriptionService.usagePercent)
                    }
                }
                .frame(height: 8)

                // Estimated time remaining
                let totalUsedForRemaining = Int(subscriptionService.creditsUsed + subscriptionService.pendingLocalCredits)
                let remaining = subscriptionService.creditLimit == -1
                    ? "Unlimited"
                    : estimatedTimeRemaining(
                        credits: max(0, subscriptionService.creditLimit - totalUsedForRemaining)
                      )
                Text("Estimated time remaining: \(remaining)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
            }

            // Request count
            HStack {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10))
                    .foregroundColor(.yellow)
                Text("\(subscriptionService.usageSummary?.total_requests ?? 0) requests this period")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.ultraThinMaterial.opacity(0.2))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    private func estimatedTimeRemaining(credits: Int) -> String {
        let minutes = Int(Double(credits) / AppConfig.estimatedMixedCreditsPerMinute)
        if minutes >= 60 {
            let h = minutes / 60
            let m = minutes % 60
            return m > 0 ? "\(h)h \(m)m" : "\(h)h"
        }
        return "\(minutes) min"
    }

    private var usageColor: Color {
        if subscriptionService.usagePercent > 0.9 {
            return .red
        } else if subscriptionService.usagePercent > 0.7 {
            return .brandOrange
        } else {
            return .green
        }
    }

    // MARK: - Plan Comparison

    private var planComparisonSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Available Plans")
                    .font(.system(size: 13, weight: .semibold))

                Spacer()

                // Monthly / Annual toggle
                HStack(spacing: 0) {
                    Button(action: { isAnnualBilling = false }) {
                        Text("Monthly")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(isAnnualBilling ? Color.clear : Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)

                    Button(action: { isAnnualBilling = true }) {
                        HStack(spacing: 3) {
                            Text("Annual")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Save 16%")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.green)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(isAnnualBilling ? Color.white.opacity(0.12) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
                .background(Color.white.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            ForEach(subscriptionService.allPlans, id: \.id) { plan in
                planCard(plan)
            }
        }
    }

    private func planCard(_ plan: PlanRow) -> some View {
        let isCurrent = plan.id == subscriptionService.planId
        let canUpgrade = plan.sort_order > (subscriptionService.currentPlan?.sort_order ?? 0)

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plan.name)
                        .font(.system(size: 14, weight: .semibold))

                    if isCurrent {
                        Text("CURRENT")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.2))
                            .foregroundColor(.green)
                            .clipShape(Capsule())
                    }

                    if plan.id == "pro" {
                        Text("POPULAR")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.purple)
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                    }
                }

                Text(planDescription(plan))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                if isAnnualBilling && plan.price_usd_cents > 0 {
                    Text(subscriptionService.formatAnnualMonthlyPrice(usdCents: plan.price_usd_cents, bdtCents: plan.price_bdt_cents))
                        .font(.system(size: 16, weight: .bold))
                    Text("/mo billed annually")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(subscriptionService.formatAnnualPrice(usdCents: plan.price_usd_cents, bdtCents: plan.price_bdt_cents) + "/yr")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                } else {
                    Text(subscriptionService.formatPrice(usdCents: plan.price_usd_cents, bdtCents: plan.price_bdt_cents))
                        .font(.system(size: 16, weight: .bold))
                    if plan.price_usd_cents > 0 {
                        Text("/month")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }

                if !isCurrent {
                    Button(action: { 
                        if auth.isAuthenticated {
                            upgradeAction(plan) 
                        } else {
                            (NSApp.delegate as? AppDelegate)?.showAuthGate()
                        }
                    }) {
                        HStack(spacing: 4) {
                            if upgradingPlanId == plan.id {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.6)
                                Text("Opening checkout…")
                            } else {
                                Text(auth.isAuthenticated ? "Upgrade" : "Get Started")
                            }
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(canUpgrade ? Color.brandOrange : Color.white.opacity(0.12))
                        .foregroundColor(canUpgrade ? .black : .primary)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(upgradingPlanId != nil)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isCurrent ? Color.white.opacity(0.06) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(isCurrent ? Color.purple.opacity(0.3) : Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    private func planDescription(_ plan: PlanRow) -> String {
        let credits: String
        let regionalCreditLimit = subscriptionService.isBangladeshi
            ? (plan.credit_limit_bdt ?? plan.credit_limit)
            : plan.credit_limit
        if regionalCreditLimit == -1 {
            credits = "Unlimited credits"
        } else {
            // Includes STT, generated answers, occasional vision, reports, and retries.
            let mins = Int(Double(regionalCreditLimit) / AppConfig.estimatedMixedCreditsPerMinute)
            let timeStr = mins >= 60 ? "≈ \(mins / 60)h" : "≈ \(mins) min"
            credits = "\(regionalCreditLimit) credits/mo (estimated \(timeStr))"
        }
        let models = plan.allowed_models.count > 4 ? "All models" : "\(plan.allowed_models.count) model\(plan.allowed_models.count == 1 ? "" : "s")"
        return "\(credits) • \(models)"
    }

    // MARK: - Credit Packs

    private var creditPackSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Credit Boosts")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Non-expiring credits used after your monthly allowance")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if subscriptionService.packCreditsAvailable > 0 {
                    Text("\(Int(subscriptionService.packCreditsAvailable)) available")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(.brandOrange)
                }
            }

            ForEach(subscriptionService.creditPacks) { pack in
                creditPackCard(pack)
            }

            if subscriptionService.isBangladeshi {
                Label("Prices are ready; purchases open when the local payment provider is connected.", systemImage: "info.circle")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                Text("Checkout is secured by Stripe. Promo codes apply to subscriptions only.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.ultraThinMaterial.opacity(0.2))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    private func creditPackCard(_ pack: CreditPackRow) -> some View {
        let regionalCredits = subscriptionService.isBangladeshi ? pack.credits_bdt : pack.credits
        let regionalPrice = subscriptionService.formatPrice(
            usdCents: pack.price_usd_cents,
            bdtCents: pack.price_bdt_cents
        )
        let estimatedMinutes = max(1, Int(Double(regionalCredits) / AppConfig.estimatedMixedCreditsPerMinute))
        let localPaymentPending = subscriptionService.isBangladeshi

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color.brandOrange.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.brandOrange)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(pack.name)
                    .font(.system(size: 13, weight: .semibold))
                Text("\(regionalCredits) credits · estimated \(estimatedMinutes) min")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(regionalPrice)
                    .font(.system(size: 13, weight: .bold))
                Button {
                    buyCreditPack(pack)
                } label: {
                    HStack(spacing: 4) {
                        if buyingPackId == pack.id {
                            ProgressView().controlSize(.mini).scaleEffect(0.6)
                        }
                        Text(localPaymentPending ? "Coming soon" : "Buy")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(localPaymentPending ? Color.white.opacity(0.08) : Color.brandOrange)
                    .foregroundColor(localPaymentPending ? .secondary : .black)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(localPaymentPending || buyingPackId != nil)
                .help(localPaymentPending ? "Local payments are not connected yet" : "Buy non-expiring credits with Stripe")
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.025))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Promo Code

    private var promoCodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Promo Code")
                .font(.system(size: 13, weight: .semibold))

            HStack(spacing: 8) {
                TextField("Enter promo code", text: $promoCode)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(8)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .onChange(of: promoCode) {
                        // Clear validation when user edits the code
                        promoIsValid = nil
                        promoMessage = nil
                    }

                Button(action: checkPromo) {
                    Text(isCheckingPromo ? "..." : "Apply")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.brandOrange)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(promoCode.isEmpty || isCheckingPromo)
            }

            if let message = promoMessage {
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(promoIsValid == true ? .green : .red)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.ultraThinMaterial.opacity(0.2))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    // MARK: - Payment Failure Banner

    private var paymentFailureBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundColor(.red)

            VStack(alignment: .leading, spacing: 2) {
                Text("Payment Failed")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.red)
                Text("Your subscription payment could not be processed. Please update your billing info to avoid service interruption.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Button(action: openPortal) {
                Text("Update")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.red)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.red.opacity(0.1))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.red.opacity(0.3), lineWidth: 1)
                )
        )
    }

    // MARK: - Billing

    private var billingSection: some View {
        VStack(spacing: 10) {
            if !subscriptionService.isFreePlan {
                Button(action: openPortal) {
                    HStack {
                        Image(systemName: "creditcard.fill")
                        Text("Manage Billing")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(12)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }

            Button(action: {
                isSyncing = true
                Task {
                    // Try to sync directly with Stripe first (self-healing)
                    let synced = await subscriptionService.syncSubscription()
                    
                    // Fall back to fetching from DB if sync returned false
                    // (either because they have no Stripe customer yet, or a network error)
                    if !synced {
                        await subscriptionService.refresh()
                    }
                    
                    await MainActor.run { isSyncing = false }
                }
            }) {
                HStack {
                    if isSyncing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(isSyncing ? "Syncing with Stripe…" : "Refresh Subscription Status")
                    Spacer()
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSyncing ? .primary : .secondary)
                .padding(12)
                .background(Color.white.opacity(0.03))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(isSyncing)

            // Account section — only show when signed in
            if SupabaseService.shared.isAuthenticated {
                Divider().opacity(0.3).padding(.vertical, 4)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Signed in as")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(SupabaseService.shared.currentUser?.email ?? "—")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(action: {
                        Task { await SupabaseService.shared.signOut() }
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                            Text("Sign Out")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.red)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.red.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(Color.white.opacity(0.03))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    // MARK: - Actions

    private func upgradeAction(_ plan: PlanRow) {
        guard upgradingPlanId == nil else { return } // Debounce: ignore if already in-flight
        upgradingPlanId = plan.id
        Task {
            do {
                let url = try await subscriptionService.createCheckout(
                    planId: plan.id,
                    promoCode: promoIsValid == true ? promoCode : nil,
                    billingInterval: isAnnualBilling ? "annual" : "monthly"
                )
                await MainActor.run {
                    upgradingPlanId = nil
                    #if canImport(AppKit)
                    NSWorkspace.shared.open(url)
                    #endif
                }
            } catch {
                AppLogger.network.error("Checkout failed: \(error.localizedDescription, privacy: .public)")
                await MainActor.run {
                    upgradingPlanId = nil
                    checkoutError = friendlyCheckoutError(error)
                    showCheckoutError = true
                }
            }
        }
    }

    private func buyCreditPack(_ pack: CreditPackRow) {
        guard buyingPackId == nil else { return }
        buyingPackId = pack.id
        Task {
            do {
                let url = try await subscriptionService.createCreditPackCheckout(packId: pack.id)
                await MainActor.run {
                    buyingPackId = nil
                    #if canImport(AppKit)
                    NSWorkspace.shared.open(url)
                    #endif
                }
            } catch {
                await MainActor.run {
                    buyingPackId = nil
                    checkoutError = friendlyCheckoutError(error)
                    showCheckoutError = true
                }
            }
        }
    }

    private func friendlyCheckoutError(_ error: Error) -> String {
        let msg = error.localizedDescription.lowercased()
        if msg.contains("401") || msg.contains("unauthorized") || msg.contains("token") || msg.contains("sign in") {
            return "Your session expired. Please sign out, sign back in, and try again."
        } else if msg.contains("network") || msg.contains("offline") || msg.contains("connection") {
            return "No internet connection. Please check your network and try again."
        } else if msg.contains("404") || msg.contains("not found") {
            return "This plan could not be found. Please restart the app and try again."
        }
        return "Could not open the checkout page. Please try again in a moment."
    }

    private func checkPromo() {
        isCheckingPromo = true
        promoMessage = nil
        Task {
            do {
                let result = try await subscriptionService.validatePromoCode(promoCode)
                await MainActor.run {
                    promoIsValid = result.is_valid
                    if result.is_valid {
                        promoMessage = "✓ \(result.discount_percent ?? 0)% off your first subscription payment"
                    } else {
                        promoMessage = result.error_message ?? "Invalid code"
                    }
                    isCheckingPromo = false
                }
            } catch {
                await MainActor.run {
                    promoMessage = error.localizedDescription
                    promoIsValid = false
                    isCheckingPromo = false
                }
            }
        }
    }

    private func openPortal() {
        Task {
            do {
                let url = try await subscriptionService.createPortal()
                #if canImport(AppKit)
                NSWorkspace.shared.open(url)
                #endif
            } catch {
                AppLogger.network.error("Portal failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Helpers

    private func formattedDate(_ isoString: String) -> String {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: isoString) {
            let df = DateFormatter()
            df.dateStyle = .medium
            return df.string(from: date)
        }
        return isoString
    }
}
