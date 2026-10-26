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
    @State private var showsPromoField = false
    @State private var planChangeTarget: PlanRow?
    @State private var billingErrorTitle = "Checkout Failed"
    @State private var upgradingPlanId: String? = nil
    @State private var buyingPackId: String? = nil
    @State private var isAnnualBilling = false
    @State private var showSuccessBanner = false
    @State private var successPlanName: String = ""
    /// Set when the banner announces a credit pack rather than a plan change.
    @State private var successPackCredits: Int?
    @State private var checkoutError: String? = nil
    @State private var showCheckoutError = false
    @State private var checkoutSupportAvailable = false
    @State private var isSyncing = false
    @Namespace private var billingNamespace

    var body: some View {
        SettingsPageSections(spacing: 12) {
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
                // Credit Boosts (3-Column Grid). Paid plans only.
                if !subscriptionService.isFreePlan {
                    creditBoostsSection
                }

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
                        .foregroundStyle(Color.settingsSecondary)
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
            if notification.userInfo?["purchase"] as? String == "pack" {
                successPackCredits = notification.userInfo?["credits"] as? Int ?? 0
                successPlanName = ""
            } else {
                successPackCredits = nil
                successPlanName = notification.userInfo?["planName"] as? String ?? ""
            }
            withAnimation(.spring(response: 0.4)) {
                showSuccessBanner = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                withAnimation(.easeOut(duration: 0.3)) {
                    showSuccessBanner = false
                }
            }
        }
        .sheet(item: $planChangeTarget) { plan in
            PlanChangeSheet(plan: plan, interval: isAnnualBilling ? "annual" : "monthly") {
                planChangeTarget = nil
            }
        }
        // The title names what failed; cancelling used to say "Checkout Failed".
        .alert(billingErrorTitle, isPresented: $showCheckoutError, actions: {
            if checkoutSupportAvailable, let url = URL(string: "https://meetingflow.app/contact") {
                Button("Contact support") { NSWorkspace.shared.open(url) }
            }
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
                .foregroundStyle(Color.settingsSecondary)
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

            Text("Billed yearly")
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
        .accessibilityValue(isAnnualBilling ? "Annual billing" : "Monthly")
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

    private var successTitle: String {
        if let credits = successPackCredits {
            return credits > 0 ? "\(credits.formatted()) credits added" : "Credit pack purchased"
        }
        return successPlanName.isEmpty ? "Subscription Activated" : "Upgraded to \(successPlanName)!"
    }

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
                Text(successTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.primary)
                Text(successPackCredits == nil
                     ? "Your new plan features and credits are now active."
                     : "Boost credits last 30 days and are used after your monthly allowance.")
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
                    .foregroundStyle(Color.settingsSecondary)
            }

            Spacer(minLength: 8)

            Button {
                (NSApp.delegate as? AppDelegate)?.showAuthGate()
            } label: {
                Text("Sign in")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 2)
                    .padding(.vertical, 1)
            }
            .buttonStyle(.pillProminent)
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
                        .foregroundStyle(Color.settingsSecondary)
                    } else {
                        Text(subscriptionStatusLine)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.settingsSecondary)
                    }
                }

                Spacer()

                // Price display
                if !subscriptionService.isFreePlan {
                    VStack(alignment: .trailing, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(subscriptionService.formatPrice(
                                usdCents: subscriptionService.currentPlan?.price_usd_cents ?? 0
                            ))
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(.brandOrange)

                            Text("/mo")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.settingsSecondary)
                        }

                        Text(subscriptionService.subscription == nil ? "Plan access" : "Active subscription")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(.statusSuccess)
                    }
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Free Tier")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.settingsSecondary)
                        Text("Upgrade for full access")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Divider()
                .opacity(0.35)

            if subscriptionService.pendingAIRequests > 0 {
                Text("AI usage pending · balance updates after processing")
                    .font(.caption).foregroundStyle(Color.settingsSecondary)
            }
            Text("Charges sync from the server. Interrupted requests may use an estimate. Audio and AI actions use credits separately.")
                .font(.caption).foregroundStyle(Color.settingsSecondary)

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

                // Wrap usage facts when the detail pane is narrow.
                FlowLayout(spacing: 12) {
                    let remaining = subscriptionService.creditLimit == -1
                        ? "Unlimited"
                        : "\(max(0, subscriptionService.creditLimit - Int(subscriptionService.creditsUsed + subscriptionService.pendingLocalCredits)))"

                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                        Text(timeLeftLine(remainingCredits: remaining))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Color.settingsSecondary)
                    .help("Estimated at the default Smart Saver transcription rate. Other engines use credits at different rates.")

                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9))
                            .foregroundColor(.brandOrange)
                        Text("\(subscriptionService.usageSummary?.total_requests ?? 0) requests this period")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Color.settingsSecondary)

                    if subscriptionService.packCreditsAvailable > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9))
                            Text("+\(Int(subscriptionService.packCreditsAvailable)) boost credits")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundColor(.brandOrange)
                    }

                }
                .padding(.top, 1)
            }
        }
        .padding(14)
        .meetingFlowRoundedGlass(cornerRadius: 16)
    }

    /// "≈ 20 h of meetings left (5,436 credits)": time first, the credit
    /// figure kept for anyone reconciling it with a receipt.
    private func timeLeftLine(remainingCredits: String) -> String {
        guard let credits = Double(remainingCredits) else { return "Unlimited meeting time" }
        let total = credits + subscriptionService.packCreditsAvailable
        guard let time = MeetingCreditEstimate.approximateMeetingTime(credits: total) else {
            return "No meeting time left"
        }
        return "\(time) of meetings left (\(Int(credits).formatted()) credits)"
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
        // Renewal details have not loaded (or the plan was granted without a
        // Stripe subscription). That is not something to show as a fault.
        return "Plan active"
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
                        .foregroundStyle(Color.settingsSecondary)
                }
                Spacer(minLength: 8)
                Text("Secure checkout")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.settingsSecondary)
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
                            .foregroundStyle(Color.settingsSecondary)
                    }
                }

                if isAnnualBilling && plan.price_usd_cents > 0 {
                    Text(subscriptionService.formatAnnualPrice(usdCents: plan.price_usd_cents, annualCents: plan.annualPriceUsdCents) + "/yr billed annually")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }

            Text(planTagline(for: plan))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
                .lineLimit(1)

            // Compact Features List
            VStack(alignment: .leading, spacing: 5) {
                let regionalCreditLimit = plan.credit_limit

                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.brandOrange)
                    if regionalCreditLimit == -1 {
                        Text("Unlimited credits")
                            .font(.system(size: 10.5, weight: .medium))
                    } else {
                        Text(planAllowanceLine(credits: regionalCreditLimit))
                            .font(.system(size: 10.5, weight: .medium))
                            .help("Hours are an estimate at the default Smart Saver transcription rate.")
                    }
                }
                .foregroundStyle(Color.settingsSecondary)

                HStack(spacing: 4) {
                    Image(systemName: "person.crop.rectangle.stack")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.statusInfo)
                    Text(plan.max_profiles < 0 ? "Unlimited profiles" : "\(plan.max_profiles) saved profile\(plan.max_profiles == 1 ? "" : "s")")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(Color.settingsSecondary)

            }

            Label(plan.id == "free" ? "Profiles stay on this device" : "Profile, context & settings sync", systemImage: "icloud")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)

            // Action Button
            if isCurrent {
                HStack(spacing: 4) {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.statusSuccess)
                    Text("Current plan")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.85))
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                // A status, not a control: a quiet green capsule with a hairline,
                // the same shape as the action buttons on the cards beside it
                // but without their orange, so it can't be mistaken for one.
                .background(Capsule().fill(Color.statusSuccess.opacity(0.14)))
                .overlay(Capsule().strokeBorder(Color.statusSuccess.opacity(0.35), lineWidth: 0.75))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Current plan: \(plan.name)")
            } else if auth.isAuthenticated && !canUpgrade
                        && plan.sort_order < (subscriptionService.currentPlan?.sort_order ?? 0) {
                // A lower tier is a quiet link, not a full-width button with
                // the same weight as Upgrade: three grey "Downgrade" bars read
                // as disabled and drew the eye towards leaving.
                Button {
                    // Reviewed and scheduled in the app; no trip to the website.
                    planChangeTarget = plan
                } label: {
                    HStack(spacing: 4) {
                        if upgradingPlanId == plan.id {
                            ProgressView().controlSize(.mini).scaleEffect(0.6)
                            Text("Opening…")
                        } else {
                            Text("Switch to \(plan.name)")
                                .underline()
                        }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.settingsSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(upgradingPlanId != nil)
                .accessibilityLabel("Downgrade to \(plan.name)")
                .accessibilityHint("Reviews switching to the \(plan.name) plan")
            } else {
                planActionButton(plan, canUpgrade: canUpgrade)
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

    private func planActionNames(_ plan: PlanRow, canUpgrade: Bool) -> (title: String, accessibilityName: String) {
        if !auth.isAuthenticated {
            return ("Get Started", "Get started with \(plan.name)")
        }
        if canUpgrade {
            return ("Upgrade", "Upgrade to \(plan.name)")
        }
        let isLowerTier = plan.sort_order < (subscriptionService.currentPlan?.sort_order ?? 0)
        return isLowerTier
            ? ("Downgrade", "Downgrade to \(plan.name)")
            : ("Change plan", "Change to \(plan.name)")
    }

    /// Get Started / Upgrade / Change plan on a plan card. A separate function
    /// because inline, the card body was too large for the type checker.
    @ViewBuilder
    private func planActionButton(_ plan: PlanRow, canUpgrade: Bool) -> some View {
        let (actionTitle, actionAccessibilityName) = planActionNames(plan, canUpgrade: canUpgrade)

        let tap: () -> Void = {
            if auth.isAuthenticated {
                upgradeAction(plan)
            } else {
                (NSApp.delegate as? AppDelegate)?.showAuthGate()
            }
        }
        let isOpening = upgradingPlanId == plan.id
        let label = HStack(spacing: 4) {
            Spacer()
            if isOpening {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.6)
                Text("Opening…")
            } else {
                Text(actionTitle)
            }
            Spacer()
        }
        .font(.system(size: 10.5, weight: .semibold))
        .frame(maxWidth: .infinity)

        // Upgrading is the card's one primary action, so it gets the brand pill
        // used everywhere else; sideways moves stay a neutral pill. The glass
        // style filled the prominent case with a muted orange that matched no
        // other button in the app.
        Group {
            if canUpgrade {
                Button(action: tap) { label.padding(.vertical, 3) }
                    .buttonStyle(.pillProminent)
            } else {
                // `.buttonBorderShape(.capsule)` is ignored by the glass style, which
                // drew these as small-radius rectangles beside the pill above.
                Button(action: tap) { label.padding(.vertical, 3) }
                    .buttonStyle(.pill)
            }
        }
        .disabled(upgradingPlanId != nil)
        .accessibilityLabel(actionAccessibilityName)
        .accessibilityHint("Opens checkout for the \(plan.name) plan")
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
        case "unlimited": return "For back-to-back meetings, every week"
        default: return "More room for your meeting workflow"
        }
    }

    /// "2,500 credits / month · ~9 h" — the hours are what a reader compares.
    private func planAllowanceLine(credits: Int) -> String {
        let base = "\(credits.formatted()) credits / month"
        guard let time = MeetingCreditEstimate.approximateMeetingTime(credits: Double(credits)) else { return base }
        return "\(base) · \(time)"
    }

    private func displayedPrice(for plan: PlanRow) -> String {
        if isAnnualBilling && plan.price_usd_cents > 0 {
            return subscriptionService.formatAnnualMonthlyPrice(usdCents: plan.price_usd_cents, annualCents: plan.annualPriceUsdCents)
        }

        return subscriptionService.formatPrice(usdCents: plan.price_usd_cents)
    }

    // MARK: - Credit Boosts (3-Column Grid)

    private var creditBoostsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Credit boosts", systemImage: "bolt.badge.clock.fill")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text("Ran out before your plan refills? Credits last 30 days.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.settingsSecondary)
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
            Label("Purchases are secured by Stripe. Boost credits expire 30 days after purchase.", systemImage: "lock.shield.fill")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
        }
        .padding(14)
        .meetingFlowRoundedGlass(cornerRadius: 16)
    }

    private func creditPackMiniCard(_ pack: CreditPackRow) -> some View {
        let regionalCredits = pack.credits
        let regionalPrice = subscriptionService.formatPrice(usdCents: pack.price_usd_cents)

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
                Text("\(regionalCredits.formatted()) credits")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(MeetingCreditEstimate.approximateMeetingTime(credits: Double(regionalCredits))
                        .map { "\($0) of meetings · lasts 30 days" } ?? "Lasts 30 days")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.settingsSecondary)

                Text(regionalPrice)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .padding(.top, 1)
            }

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
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
        }
    }

    // MARK: - Promo Code Section

    /// Collapsed to a link until asked for. A full-width code field invites
    /// people to leave checkout and go hunting for a code they don't have.
    @ViewBuilder
    private var promoCodeSection: some View {
        if showsPromoField || !promoCode.isEmpty || promoMessage != nil {
            promoCodeCard
                .transition(.opacity.combined(with: .move(edge: .top)))
        } else {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.24)) { showsPromoField = true }
            } label: {
                Label("Have a promo code?", systemImage: "tag")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.settingsSecondary)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
            .accessibilityHint("Shows the promo code field")
        }
    }

    private var promoCodeCard: some View {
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

            Text("New subscriptions only. Enter your code before checkout; the discount applies to the first payment.")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.settingsSecondary)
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
            // Who is signed in, and Sign Out, now sit at the foot of the
            // Settings sidebar, visible from every page.
            Text("Billing")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity, alignment: .leading)

            // Row 2: Manage Billing & Refresh Status (Generous 2-column action buttons)
            HStack(spacing: 8) {
                if !subscriptionService.isFreePlan,
                   subscriptionService.subscription?.current_period_end != nil {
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
                        Text(isSyncing ? "Checking…" : "Check for Purchases")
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
            // Only a Stripe-billed plan (one with a renewal date) has anything
            // to cancel; a plan granted directly answered with an error.
            if !subscriptionService.isFreePlan,
               subscriptionService.subscription?.current_period_end != nil,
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
                            .foregroundStyle(Color.settingsSecondary)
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
                    .foregroundStyle(Color.settingsSecondary)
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
                    .foregroundStyle(Color.settingsSecondary)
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
                try await MainActor.run {
                    upgradingPlanId = nil
                    #if canImport(AppKit)
                    guard NSWorkspace.shared.open(url) else { throw URLError(.cannotOpenFile) }
                    #endif
                }
            } catch {
                AppLogger.network.error("Checkout failed: \(error.localizedDescription, privacy: .public)")
                await MainActor.run {
                    upgradingPlanId = nil
                    billingErrorTitle = "Checkout Failed"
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
                try await MainActor.run {
                    buyingPackId = nil
                    #if canImport(AppKit)
                    guard NSWorkspace.shared.open(url) else { throw URLError(.cannotOpenFile) }
                    #endif
                }
            } catch {
                await MainActor.run {
                    buyingPackId = nil
                    billingErrorTitle = "Checkout Failed"
                    checkoutError = friendlyCheckoutError(error)
                    showCheckoutError = true
                }
            }
        }
    }

    private func friendlyCheckoutError(_ error: Error) -> String {
        let message = ErrorPresentation.message(for: error, fallback: "Couldn’t open checkout. Check your connection and try again. Check your subscription before retrying if you already completed payment.")
        checkoutSupportAvailable = ErrorPresentation.shouldContactSupport(for: error)
        return checkoutSupportAvailable
            ? message + " If it keeps failing, contact support so we can check the billing request."
            : message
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
                        promoMessage = "✓ \(result.discount_percent ?? 0)% off first payment; eligibility checked at checkout"
                    } else {
                        promoMessage = result.error_message ?? "That code is unavailable for this purchase."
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
                guard NSWorkspace.shared.open(url) else { throw URLError(.cannotOpenFile) }
                #endif
            } catch {
                billingErrorTitle = "Couldn't Open Cancellation"
                checkoutError = SubscriptionService.serverStatus(from: error) == 404
                    ? "This plan isn't billed through a subscription, so there is nothing to cancel here. Contact support if you want to change it."
                    : (SubscriptionService.serverMessage(from: error) ?? friendlyCheckoutError(error))
                checkoutSupportAvailable = true
                showCheckoutError = true
            }
        }
    }

    private func openPortal() {
        Task {
            do {
                let url = try await subscriptionService.createPortal()
                #if canImport(AppKit)
                guard NSWorkspace.shared.open(url) else { throw URLError(.cannotOpenFile) }
                #endif
            } catch {
                AppLogger.network.error("Portal failed: \(error.localizedDescription)")
                billingErrorTitle = "Couldn't Open Billing"
                checkoutError = SubscriptionService.serverMessage(from: error) ?? friendlyCheckoutError(error)
                showCheckoutError = true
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
