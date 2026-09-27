import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

// MARK: - SubscriptionView

/// Compact pricing-page style subscription surface for the macOS settings detail pane.
struct SubscriptionView: View {

    @ObservedObject var subscriptionService = SubscriptionService.shared
    @ObservedObject var auth = SupabaseService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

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
    @State private var isSyncing = false
    @Namespace private var billingNamespace

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Success banner after checkout
            if showSuccessBanner {
                successBanner
            }

            // Payment failure banner
            if subscriptionService.hasPaymentFailure {
                paymentFailureBanner
            } else if auth.isAuthenticated,
                      subscriptionService.freeTierRefusal != nil || subscriptionService.isOutOfCredits {
                accessLimitBanner
            }

            pageHeader

            // Content based on auth state
            if !auth.isAuthenticated {
                signedOutHero
            } else {
                // Unified Hero: Current Plan + Usage Meter in one compact card
                heroStatusCard
            }

            // Available Plans Grid (2-Column)
            planGridSection

            if auth.isAuthenticated {
                // Credit Boosts (3-Column Grid)
                creditBoostsSection

                // Promo Code Section
                promoCodeSection

                // Account & Billing Management
                accountAndBillingSection
            } else {
                // Simplified footer for signed out users
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11))
                        .foregroundColor(.brandOrange)
                    Text("Join thousands of professionals using Meeting Flow Pro.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: 920, alignment: .leading)
        .task {
            await subscriptionService.refresh()
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(300))
                } catch {
                    break
                }
                await subscriptionService.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .subscriptionUpgraded)) { notification in
            let planName = notification.userInfo?["planName"] as? String ?? ""
            successPlanName = planName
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
            Button("OK", role: .cancel) {}
        }, message: {
            Text(checkoutError ?? "Could not open the checkout page. Please check your connection and try again.")
        })
    }

    // MARK: - Page Header

    private var pageHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 16) {
                pageHeaderCopy
                Spacer(minLength: 12)
                if auth.isAuthenticated {
                    billingToggle
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                pageHeaderCopy
                if auth.isAuthenticated {
                    billingToggle
                }
            }
        }
    }

    private var pageHeaderCopy: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Plans & billing")
                .font(.title2.weight(.bold))

            Text(auth.isAuthenticated
                 ? "Choose the right amount of room for your next meeting."
                 : "Simple plans for clearer, more confident meetings.")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .layoutPriority(1)
    }

    private var billingToggle: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                billingOption("Monthly", annual: false)
                billingOption("Annual", annual: true)
            }
            .padding(3)
            .meetingFlowCapsuleGlass(isInteractive: false)

            Text("Save 16%")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.statusSuccess)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(Color.statusSuccess.opacity(0.14))
                .clipShape(Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Billing interval")
        .accessibilityValue(isAnnualBilling ? "Annual, save 16 percent" : "Monthly")
    }

    private func billingOption(_ title: String, annual: Bool) -> some View {
        let isSelected = isAnnualBilling == annual

        return Button {
            guard isAnnualBilling != annual else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) {
                isAnnualBilling = annual
            }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? .white : .primary)
                .frame(width: 76)
                .padding(.vertical, 7)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.brandOrange.gradient)
                            .matchedGeometryEffect(id: "billingSelection", in: billingNamespace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Success Banner

    private var successBanner: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.statusSuccess.opacity(0.2))
                    .frame(width: 26, height: 26)
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.statusSuccess)
                    .font(.system(size: 14))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(successPlanName.isEmpty ? "Subscription Activated" : "Upgraded to \(successPlanName)!")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.primary)
                Text("Your new plan features and credits are now active.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button {
                withAnimation(.easeOut(duration: 0.2)) { showSuccessBanner = false }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.statusSuccess.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.statusSuccess.opacity(0.3), lineWidth: 1)
                )
        )
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: - Signed Out Hero

    private var signedOutHero: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.brandOrange.opacity(0.14))
                    .frame(width: 42, height: 42)
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.brandOrange)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Unlock the full Meeting Flow")
                    .font(.system(size: 14.5, weight: .bold))
                Text("Sign in to compare plans and start a secure checkout.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
                (NSApp.delegate as? AppDelegate)?.showAuthGate()
            } label: {
                Text("Sign in")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.brandOrange)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the sign-in window")
        }
        .padding(12)
        .meetingFlowRoundedGlass(cornerRadius: 14, tint: Color.brandOrange.opacity(0.04))
    }

    // MARK: - Unified Hero Status & Usage Card

    private var heroStatusCard: some View {
        VStack(spacing: 12) {
            // Top Row: Current Plan Badge, Name, Renewal Date, and Monthly Price
            HStack(alignment: .center, spacing: 12) {
                // Tier Icon with ambient backdrop
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tierAccentColor.opacity(0.15))
                        .frame(width: 38, height: 38)
                    Image(systemName: tierIconName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(tierAccentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(subscriptionService.displayPlanName)
                            .font(.system(size: 17, weight: .bold))

                        planBadge
                    }

                    if let sub = subscriptionService.subscription,
                       let periodEnd = sub.current_period_end {
                        HStack(spacing: 4) {
                            Image(systemName: "calendar")
                                .font(.system(size: 9))
                            Text("Renews \(formattedDate(periodEnd))")
                                .font(.system(size: 10.5, weight: .medium))
                            if sub.cancel_at_period_end == true {
                                Text("• Cancels on renewal")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.brandOrange)
                            }
                        }
                        .foregroundStyle(.secondary)
                    } else {
                        Text(subscriptionStatusLine)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                // Price display
                if !subscriptionService.isFreePlan {
                    VStack(alignment: .trailing, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(subscriptionService.formatPrice(
                                usdCents: subscriptionService.currentPlan?.price_usd_cents ?? 0,
                                bdtCents: subscriptionService.currentPlan?.price_bdt_cents ?? 0
                            ))
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(.brandOrange)

                            Text("/mo")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }

                        Text(subscriptionService.subscription == nil ? "Plan access" : "Active subscription")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(.statusSuccess)
                    }
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Free Tier")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text("Upgrade for full access")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Divider()
                .opacity(0.35)

            // Usage Bar & Metrics
            VStack(spacing: 7) {
                HStack(alignment: .center) {
                    Text("Monthly Credit Allowance")
                        .font(.system(size: 11.5, weight: .semibold))

                    Spacer()

                    let totalUsed = Int(subscriptionService.creditsUsed + subscriptionService.pendingLocalCredits)
                    let remainingCredits = subscriptionService.creditLimit == -1
                        ? nil
                        : max(0, subscriptionService.creditLimit - totalUsed)

                    HStack(spacing: 5) {
                        Text(
                            remainingCredits.map { "\(totalUsed) used · \($0) left" }
                                ?? "\(totalUsed) used · unlimited left"
                        )
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))

                        if subscriptionService.creditLimit > 0 {
                            Text("\(Int(subscriptionService.usagePercent * 100))% used")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(usageColor.opacity(0.18))
                                .foregroundColor(usageColor)
                                .clipShape(Capsule())
                        }
                    }
                }

                // Progress Bar with Gradient and Glow
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.primary.opacity(0.08))
                            .frame(height: 7)

                        RoundedRectangle(cornerRadius: 4)
                            .fill(
                                LinearGradient(
                                    colors: usageGradientColors,
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(4, geo.size.width * min(max(subscriptionService.usagePercent, 0), 1)), height: 7)
                            .animation(.easeInOut(duration: 0.4), value: subscriptionService.usagePercent)
                    }
                }
                .frame(height: 7)

                // Mini Stat Chips
                HStack(spacing: 12) {
                    let remaining = subscriptionService.creditLimit == -1
                        ? "Unlimited"
                        : "\(max(0, subscriptionService.creditLimit - Int(subscriptionService.creditsUsed + subscriptionService.pendingLocalCredits)))"

                    HStack(spacing: 4) {
                        Image(systemName: "bolt.circle")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                        Text("Credits left: \(remaining)")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)

                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9))
                            .foregroundColor(.brandOrange)
                        Text("\(subscriptionService.usageSummary?.total_requests ?? 0) requests this period")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)

                    if subscriptionService.packCreditsAvailable > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9))
                            Text("+\(Int(subscriptionService.packCreditsAvailable)) boost credits")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundColor(.brandOrange)
                    }

                    Spacer()
                }
                .padding(.top, 1)
            }
        }
        .padding(14)
        .meetingFlowRoundedGlass(cornerRadius: 16)
    }

    private var tierIconName: String {
        switch subscriptionService.planId {
        case "starter": return "bolt.fill"
        case "pro": return "star.fill"
        case "unlimited": return "crown.fill"
        default: return "person.fill"
        }
    }

    private var subscriptionStatusLine: String {
        if subscriptionService.isFreePlan {
            return "Free access · no active subscription"
        }
        return "Plan access · billing details unavailable"
    }

    private var tierAccentColor: Color {
        switch subscriptionService.planId {
        case "starter": return .statusInfo
        case "pro": return .brandOrangeSoft
        case "unlimited":
            return colorScheme == .dark
                ? Color(red: 0.95, green: 0.75, blue: 0.25)
                : Color(red: 0.66, green: 0.40, blue: 0.03)
        default: return .secondary
        }
    }

    private var planBadge: some View {
        Group {
            switch subscriptionService.planId {
            case "starter":
                planCardBadge("STARTER", systemImage: "bolt.fill", accent: .statusInfo)
            case "pro":
                planCardBadge("PRO", systemImage: "star.fill", accent: .brandOrange)
            case "unlimited":
                planCardBadge("PREMIUM", systemImage: "crown.fill", accent: tierAccentColor)
            default:
                EmptyView()
            }
        }
    }

    private var usageColor: Color {
        if subscriptionService.usagePercent > 0.9 {
            return .statusDanger
        } else if subscriptionService.usagePercent > 0.7 {
            return .brandOrange
        } else {
            return .statusSuccess
        }
    }

    private var usageGradientColors: [Color] {
        if subscriptionService.usagePercent > 0.9 {
            return [Color.statusDanger, Color.brandOrange]
        } else if subscriptionService.usagePercent > 0.7 {
            return [Color.brandOrange, Color.brandOrangeSoft]
        } else {
            return [Color.statusSuccess, Color(red: 0.3, green: 0.85, blue: 0.5)]
        }
    }

    // MARK: - Plan Comparison (2-Column Grid)

    private var planGridSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Choose your plan")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    Text("Every plan includes live assistance and instant meeting recaps.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text("Secure checkout")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 270, maximum: 440), spacing: 8)],
                spacing: 8
            ) {
                ForEach(subscriptionService.allPlans, id: \.id) { plan in
                    planGridCard(plan)
                }
            }
        }
    }

    private func planGridCard(_ plan: PlanRow) -> some View {
        let isCurrent = plan.id == subscriptionService.planId
        let canUpgrade = plan.sort_order > (subscriptionService.currentPlan?.sort_order ?? 0)

        return VStack(alignment: .leading, spacing: 9) {
            // Header: Name + Badges
            HStack(spacing: 8) {
                Text(plan.name)
                    .font(.system(size: 15, weight: .bold, design: .rounded))

                if isCurrent {
                    planCardBadge("CURRENT", systemImage: "checkmark.seal.fill", accent: .statusSuccess, emphasized: true)
                } else if plan.id == "pro" {
                    planCardBadge("MOST POPULAR", systemImage: "star.circle.fill", accent: .brandOrange)
                } else if plan.id == "unlimited" {
                    planCardBadge("BEST VALUE", systemImage: "crown.fill", accent: Color(red: 0.82, green: 0.58, blue: 0.08))
                }

                Spacer(minLength: 0)
            }

            // Price Display
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(displayedPrice(for: plan))
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())

                    if plan.price_usd_cents > 0 {
                        Text("/mo")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }

                if isAnnualBilling && plan.price_usd_cents > 0 {
                    Text(subscriptionService.formatAnnualPrice(usdCents: plan.price_usd_cents, bdtCents: plan.price_bdt_cents) + "/yr billed annually")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }

            Text(planTagline(for: plan))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            // Compact Features List
            VStack(alignment: .leading, spacing: 5) {
                let regionalCreditLimit = subscriptionService.isBangladeshi
                    ? (plan.credit_limit_bdt ?? plan.credit_limit)
                    : plan.credit_limit

                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.brandOrange)
                    if regionalCreditLimit == -1 {
                        Text("Unlimited credits")
                            .font(.system(size: 10.5, weight: .medium))
                    } else {
                        Text("\(regionalCreditLimit) credits / month")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                }
                .foregroundStyle(.secondary)

                HStack(spacing: 4) {
                    Image(systemName: "person.crop.rectangle.stack")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.statusInfo)
                    Text(plan.max_profiles < 0 ? "Unlimited profiles" : "\(plan.max_profiles) saved profiles")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(.secondary)

                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.purple)
                    let models = plan.allowed_models.count > 4 ? "All AI models" : "\(plan.allowed_models.count) model\(plan.allowed_models.count == 1 ? "" : "s")"
                    Text(models)
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(.secondary)
            }

            // Action Button
            if isCurrent {
                HStack(spacing: 4) {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.statusSuccess)
                    Text("Current plan")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .meetingFlowRoundedGlass(cornerRadius: 9, tint: Color.statusSuccess.opacity(0.08))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Current plan: \(plan.name)")
            } else {
                Button(action: {
                    if auth.isAuthenticated {
                        upgradeAction(plan)
                    } else {
                        (NSApp.delegate as? AppDelegate)?.showAuthGate()
                    }
                }) {
                    HStack(spacing: 4) {
                        Spacer()
                        if upgradingPlanId == plan.id {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.6)
                            Text("Opening…")
                        } else {
                            Text(auth.isAuthenticated
                                 ? (canUpgrade ? "Upgrade" : (plan.sort_order < (subscriptionService.currentPlan?.sort_order ?? 0) ? "Downgrade" : "Change plan"))
                                 : "Get Started")
                        }
                        Spacer()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .meetingFlowGlassButtonStyle(prominent: canUpgrade)
                .buttonBorderShape(.capsule)
                .disabled(upgradingPlanId != nil)
                .accessibilityLabel(auth.isAuthenticated
                                    ? (canUpgrade ? "Upgrade to \(plan.name)" : (plan.sort_order < (subscriptionService.currentPlan?.sort_order ?? 0) ? "Downgrade to \(plan.name)" : "Change to \(plan.name)"))
                                    : "Get started with \(plan.name)")
                .accessibilityHint("Opens checkout for the \(plan.name) plan")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .meetingFlowRoundedGlass(
            cornerRadius: 16,
            tint: isCurrent ? Color.statusSuccess.opacity(0.07) : nil
        )
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: isAnnualBilling)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(plan.name) plan")
    }

    private func planCardBadge(
        _ title: String,
        systemImage: String,
        accent: Color,
        emphasized: Bool = false
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 8, weight: .bold))
            Text(title)
                .font(.system(size: 8.5, weight: .bold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(emphasized ? Color.white : accent)
        .background(emphasized ? accent : accent.opacity(0.15))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(accent.opacity(emphasized ? 0.9 : 0.38), lineWidth: 0.7))
        .fixedSize()
    }

    private func planTagline(for plan: PlanRow) -> String {
        switch plan.id {
        case "free": return "A simple way to try Meeting Flow"
        case "starter": return "For focused, occasional meetings"
        case "pro": return "For frequent interview and work calls"
        case "unlimited": return "For teams that never want to slow down"
        default: return "More room for your meeting workflow"
        }
    }

    private func displayedPrice(for plan: PlanRow) -> String {
        if isAnnualBilling && plan.price_usd_cents > 0 {
            return subscriptionService.formatAnnualMonthlyPrice(
                usdCents: plan.price_usd_cents,
                bdtCents: plan.price_bdt_cents
            )
        }

        return subscriptionService.formatPrice(
            usdCents: plan.price_usd_cents,
            bdtCents: plan.price_bdt_cents
        )
    }

    // MARK: - Credit Boosts (3-Column Grid)

    private var creditBoostsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Credit boosts", systemImage: "bolt.badge.clock.fill")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text("Non-expiring credits for heavier meeting days.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if subscriptionService.packCreditsAvailable > 0 {
                    Text("\(Int(subscriptionService.packCreditsAvailable)) active")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.statusSuccess)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.statusSuccess.opacity(0.14), in: Capsule())
                }
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 210, maximum: 300), spacing: 10)],
                spacing: 10
            ) {
                ForEach(subscriptionService.creditPacks) { pack in
                    creditPackMiniCard(pack)
                }
            }

            // Footnote
            if subscriptionService.isBangladeshi {
                Label("Prices ready; purchases open when local payment is live.", systemImage: "info.circle")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                Label("Purchases are secured by Stripe. Credits never expire.", systemImage: "lock.shield.fill")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .meetingFlowRoundedGlass(cornerRadius: 16)
    }

    private func creditPackMiniCard(_ pack: CreditPackRow) -> some View {
        let regionalCredits = subscriptionService.isBangladeshi ? pack.credits_bdt : pack.credits
        let regionalPrice = subscriptionService.formatPrice(
            usdCents: pack.price_usd_cents,
            bdtCents: pack.price_bdt_cents
        )
        let localPaymentPending = subscriptionService.isBangladeshi

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color.brandOrange.opacity(0.16))
                        .frame(width: 30, height: 30)
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.brandOrange)
                }

                Text(pack.name)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))

                Spacer()
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("\(regionalCredits) credits")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Cloud usage balance")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)

                Text(regionalPrice)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .padding(.top, 1)
            }

            if localPaymentPending {
                Label("Coming soon", systemImage: "clock.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .accessibilityHint("Local payments are not connected yet")
            } else {
                Button {
                    buyCreditPack(pack)
                } label: {
                    HStack(spacing: 5) {
                        if buyingPackId == pack.id {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "plus.circle.fill")
                        }
                        Text(buyingPackId == pack.id ? "Opening…" : "Buy credits")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .meetingFlowGlassButtonStyle(prominent: true)
                .disabled(buyingPackId != nil)
                .help("Buy non-expiring credits with Stripe")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
        }
    }

    // MARK: - Promo Code Section

    private var promoCodeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "tag.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.brandOrange)

                    TextField("Enter promo code", text: $promoCode)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .onChange(of: promoCode) {
                            promoIsValid = nil
                            promoMessage = nil
                        }

                    if !promoCode.isEmpty {
                        Button {
                            promoCode = ""
                            promoIsValid = nil
                            promoMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.6)
                }

                Button(action: checkPromo) {
                    HStack(spacing: 4) {
                        if isCheckingPromo {
                            ProgressView().controlSize(.mini).scaleEffect(0.55)
                        }
                        Text(isCheckingPromo ? "Checking…" : "Apply")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 8)
                }
                .controlSize(.large)
                .meetingFlowGlassButtonStyle(prominent: true)
                .disabled(promoCode.trimmingCharacters(in: .whitespaces).isEmpty || isCheckingPromo)
            }

            if let message = promoMessage {
                HStack(spacing: 4) {
                    Image(systemName: promoIsValid == true ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 10))
                    Text(message)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(promoIsValid == true ? .statusSuccess : .statusDanger)
                .padding(.horizontal, 4)
                .transition(.opacity)
            }
        }
        .padding(10)
        .meetingFlowRoundedGlass(cornerRadius: 14)
    }

    // MARK: - Account & Billing Management Section

    private var accountAndBillingSection: some View {
        VStack(spacing: 10) {
            // Row 1: User Identity & Sign Out
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color.brandOrange.opacity(0.12))
                        .frame(width: 28, height: 28)
                    Image(systemName: "person.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.brandOrange)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Signed in as")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(auth.currentUser?.email ?? "—")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Spacer()

                Button(action: {
                    Task { await auth.signOut() }
                }) {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .tint(.statusDanger)
            }

            Divider()
                .opacity(0.35)

            // Row 2: Manage Billing & Refresh Status (Generous 2-column action buttons)
            HStack(spacing: 8) {
                if !subscriptionService.isFreePlan {
                    Button(action: openPortal) {
                        HStack(spacing: 5) {
                            Spacer()
                            Image(systemName: "creditcard.fill")
                                .font(.system(size: 10.5))
                            Text("Manage Billing")
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 8.5))
                            Spacer()
                        }
                        .font(.system(size: 11.5, weight: .medium))
                    }
                    .controlSize(.large)
                    .buttonStyle(.bordered)
                }

                Button(action: {
                    isSyncing = true
                    Task {
                        let synced = await subscriptionService.syncSubscription()
                        if !synced {
                            await subscriptionService.refresh()
                        }
                        await MainActor.run { isSyncing = false }
                    }
                }) {
                    HStack(spacing: 5) {
                        Spacer()
                        if isSyncing {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.6)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5))
                        }
                        Text(isSyncing ? "Syncing…" : "Refresh Status")
                        Spacer()
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.bordered)
                .disabled(isSyncing)
            }

            // Cancelling lives only here: the billing portal does not offer it,
            // so every cancellation passes the one-time win-back offer.
            if !subscriptionService.isFreePlan,
               let status = subscriptionService.subscription?.status,
               ["active", "trialing", "past_due"].contains(status) {
                HStack {
                    Spacer()
                    Button(action: openCancellation) {
                        Text(subscriptionService.subscription?.cancel_at_period_end == true
                             ? "Renew subscription"
                             : "Cancel subscription")
                            .font(.system(size: 10.5, weight: .medium))
                            .underline()
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .meetingFlowRoundedGlass(cornerRadius: 14)
    }

    // MARK: - Payment Failure Banner

    private var paymentFailureBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundColor(.statusDanger)

            VStack(alignment: .leading, spacing: 1) {
                Text("Payment Failed")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.statusDanger)
                Text(subscriptionService.isInPaymentGrace
                     ? "Your plan stays on with reduced credits for a few days while we retry. Update your card to restore full access."
                     : "Your paid plan is paused until the payment goes through. Update your card to restore it.")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: openPortal) {
                Text("Update")
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.statusDanger)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.statusDanger.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.statusDanger.opacity(0.35), lineWidth: 1)
                )
        )
    }

    /// Out of credits, or Free credits refused on this device: the reason and
    /// the way forward, above the plans that resolve it.
    private var accessLimitBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.slash.fill")
                .font(.system(size: 14))
                .foregroundColor(.brandOrange)

            VStack(alignment: .leading, spacing: 1) {
                Text(subscriptionService.freeTierRefusal != nil ? "Free credits unavailable" : "Out of credits")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.brandOrange)
                Text(subscriptionService.outOfCreditsMessage)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.brandOrange.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.brandOrange.opacity(0.35), lineWidth: 1)
                )
        )
    }

    // MARK: - Actions

    private func upgradeAction(_ plan: PlanRow) {
        guard upgradingPlanId == nil else { return }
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
                        promoMessage = "✓ \(result.discount_percent ?? 0)% off first payment"
                    } else {
                        promoMessage = result.error_message ?? "Invalid code"
                    }
                    isCheckingPromo = false
                }
            } catch {
                await MainActor.run {
                    promoMessage = ErrorPresentation.message(for: error, fallback: "Couldn't check that promo code. Try again.")
                    promoIsValid = false
                    isCheckingPromo = false
                }
            }
        }
    }

    private func openCancellation() {
        Task {
            do {
                let url = try await subscriptionService.createCancellationPortal()
                #if canImport(AppKit)
                NSWorkspace.shared.open(url)
                #endif
            } catch {
                checkoutError = error.localizedDescription
                showCheckoutError = true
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
