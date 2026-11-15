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
    @State private var isAnnualBilling = true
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
                      subscriptionService.isAccountUnreachable
                        || subscriptionService.freeTierRefusal != nil
                        || subscriptionService.isOutOfCredits {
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

            // Signed in, the hero below says everything a subtitle would.
            if !auth.isAuthenticated {
                Text("Simple plans for clearer, more confident meetings.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

            // "Billed yearly" sat beside Monthly too, describing an option that
            // was not selected. The saving is the reason to look at Annual.
            if let saving = annualSavingsPercent {
                Text("Save \(saving)%")
                    .font(.system(size: 10, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(isAnnualBilling ? Color.white : Color.statusSuccess)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(isAnnualBilling ? Color.statusSuccess : Color.statusSuccess.opacity(0.14), in: Capsule())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isAnnualBilling)
                    .accessibilityLabel("Annual billing saves \(saving) percent")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Billing interval")
        .accessibilityValue(isAnnualBilling ? "Annual billing" : "Monthly")
    }

    /// The largest saving annual billing gives over twelve monthly payments.
    private var annualSavingsPercent: Int? {
        let savings = subscriptionService.allPlans
            .filter { $0.price_usd_cents > 0 && $0.annualPriceUsdCents > 0 }
            .map { 1 - Double($0.annualPriceUsdCents) / Double($0.price_usd_cents * 12) }
        guard let best = savings.max(), best >= 0.01 else { return nil }
        return Int((best * 100).rounded())
    }

    private func billingOption(_ title: String, annual: Bool) -> some View {
        let isSelected = isAnnualBilling == annual

        return Button {
            guard isAnnualBilling != annual else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) {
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
        return successPlanName.isEmpty ? "Subscription activated" : "Upgraded to \(successPlanName)"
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
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.statusSuccess.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.statusSuccess.opacity(0.3), lineWidth: 1)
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

    /// The plan, then one number: credits left, with the meeting time it buys.
    /// The old card spelled the same facts out three times in small text.
    private var heroStatusCard: some View {
        let used = Int(subscriptionService.creditsUsed + subscriptionService.pendingLocalCredits)
        let limit = subscriptionService.creditLimit
        // Allowance plus Boost: the same "credits left" as the web dashboard.
        let remaining = limit == -1 ? nil : max(0, limit - used) + Int(subscriptionService.packCreditsAvailable)
        let level = runwayLevel
        let levelColor = level.color

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tierAccentColor.opacity(0.15))
                        .frame(width: 38, height: 38)
                    Image(systemName: tierIconName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(tierAccentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(subscriptionService.displayPlanName)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(heroStatusLine)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(subscriptionService.subscription?.cancel_at_period_end == true
                                         ? AnyShapeStyle(Color.brandOrange) : AnyShapeStyle(Color.settingsSecondary))
                }

                Spacer(minLength: 8)

                if !subscriptionService.isFreePlan {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(subscriptionService.formatPrice(usdCents: subscriptionService.currentPlan?.price_usd_cents ?? 0))
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("/mo")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.settingsSecondary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(remaining.map { $0.formatted() } ?? "Unlimited")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(levelColor ?? .primary)
                            .contentTransition(.numericText())
                        Text("credits left")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.settingsSecondary)
                    }

                    Spacer(minLength: 8)

                    if let remaining,
                       let time = MeetingCreditEstimate.approximateMeetingTime(credits: Double(remaining)) {
                        Label("\(time) of meetings", systemImage: "clock")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(levelColor ?? .primary.opacity(0.85))
                            .help("Estimated at the default Smart Saver transcription rate. Other engines use credits at different rates.")
                    }
                }

                if limit > 0 {
                    usageBar

                    HStack(spacing: 6) {
                        Text("\(used.formatted()) of \(limit.formatted()) used this month")
                            .monospacedDigit()
                        if subscriptionService.packCreditsAvailable > 0 {
                            Text("·")
                            Label("+\(Int(subscriptionService.packCreditsAvailable).formatted()) Boost", systemImage: "bolt.fill")
                                .foregroundStyle(.brandOrange)
                        }
                        Spacer(minLength: 4)
                        // The fine print moved behind this icon: it read as a
                        // headline when it sat between the plan and its meter.
                        Image(systemName: subscriptionService.pendingAIRequests > 0 ? "hourglass" : "info.circle")
                            .foregroundStyle(.tertiary)
                            .help((subscriptionService.pendingAIRequests > 0 ? "AI usage pending; your balance updates after processing. " : "")
                                  + "Charges sync from the server. Interrupted requests may use an estimate. Audio and AI actions use credits separately.")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.settingsSecondary)
                }

                if let warning = runwayWarning(level) {
                    Label(warning, systemImage: level == .critical ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(levelColor ?? Color.settingsSecondary)
                        .labelStyle(FootnoteLabelStyle())
                        .transition(.opacity)
                }
            }
            // Colour changes ease in; this page is opened often, so no pulse.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: level)
            .padding(12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(14)
        .meetingFlowRoundedGlass(cornerRadius: 16, tint: tierAccentColor.opacity(0.05))
    }

    /// How close the account is to running out, from what is left (allowance
    /// plus Boost) rather than from "% used": 70% used is 8 minutes on Free
    /// and still hours on Premium.
    private var runwayLevel: CreditRunway {
        let limit = subscriptionService.creditLimit
        guard limit > 0 else { return .normal }
        let used = subscriptionService.creditsUsed + subscriptionService.pendingLocalCredits
        return CreditRunway.level(
            remainingCredits: max(0, Double(limit) - used) + subscriptionService.packCreditsAvailable,
            creditLimit: limit
        )
    }

    private func runwayWarning(_ level: CreditRunway) -> String? {
        guard level != .normal else { return nil }
        let refill = subscriptionService.creditsResetDate.map {
            " Refills \($0.formatted(.dateTime.month(.abbreviated).day()))."
        } ?? ""
        let way = subscriptionService.isFreePlan
            ? " Upgrade for more each month."
            : " A Boost below can cover the next meeting."
        return (level == .critical ? "Almost out." : "Running low.") + refill + way
    }

    private var heroStatusLine: String {
        guard let sub = subscriptionService.subscription, let periodEnd = sub.current_period_end else {
            return subscriptionStatusLine
        }
        return sub.cancel_at_period_end == true
            ? "Ends \(formattedDate(periodEnd))"
            : "Renews \(formattedDate(periodEnd))"
    }

    private var usageBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(LinearGradient(colors: usageGradientColors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, geo.size.width * min(max(subscriptionService.usagePercent, 0), 1)))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: subscriptionService.usagePercent)
            }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel("Credits used")
        .accessibilityValue("\(Int(subscriptionService.usagePercent * 100)) percent")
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

    private var usageGradientColors: [Color] {
        switch runwayLevel {
        case .critical: return [Color.statusDanger, Color.brandOrange]
        case .low: return [Color.brandOrange, Color.brandOrangeSoft]
        case .normal: return [Color.statusSuccess, Color(red: 0.3, green: 0.85, blue: 0.5)]
        }
    }

    // MARK: - Plan Comparison (2-Column Grid)

    private var planGridSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Choose your plan")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer(minLength: 8)
                Label("Secure checkout", systemImage: "lock.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.settingsSecondary)
            }

            // Top-aligned: centred cells of different heights left the cards
            // in a row starting at different lines.
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 270, maximum: 440), spacing: 10, alignment: .top)],
                spacing: 10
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
        let isRecommended = plan.id == "pro" && !isCurrent && (canUpgrade || !auth.isAuthenticated)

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
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())

                    if plan.price_usd_cents > 0 {
                        Text("/mo")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.settingsSecondary)
                    }
                }

                if isAnnualBilling {
                    Text(plan.price_usd_cents > 0
                         ? subscriptionService.formatAnnualPrice(usdCents: plan.price_usd_cents, annualCents: plan.annualPriceUsdCents) + "/yr billed annually"
                         : "Free forever")
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.settingsSecondary)
                        .lineLimit(1)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                }
            }

            Text(planTagline(for: plan))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
                .lineLimit(1)

            // Compact Features List
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
                .padding(.vertical, 2)

            // One icon column: the cloud row was a `Label` with its own
            // spacing and sat a few points right of the rows above it.
            VStack(alignment: .leading, spacing: 6) {
                planFeatureRow(
                    plan.credit_limit == -1 ? "Unlimited credits" : planAllowanceLine(credits: plan.credit_limit),
                    systemImage: "bolt.fill",
                    tint: .brandOrange
                )
                .help("Hours are an estimate at the default Smart Saver transcription rate.")

                planFeatureRow(
                    plan.max_profiles < 0 ? "Unlimited profiles" : "\(plan.max_profiles) saved profile\(plan.max_profiles == 1 ? "" : "s")",
                    systemImage: "person.crop.rectangle.stack",
                    tint: .statusInfo
                )

                planFeatureRow(
                    planModelsLine(plan),
                    systemImage: "cpu",
                    tint: .statusInfo
                )

                if let captures = planCapturesLine(plan) {
                    planFeatureRow(captures, systemImage: "camera.viewfinder", tint: .statusInfo)
                }

                planFeatureRow(
                    plan.id == "free" ? "Profiles stay on this device" : "Profile, context & settings sync",
                    systemImage: plan.id == "free" ? "laptopcomputer" : "icloud",
                    tint: Color.settingsSecondary
                )
            }
            .padding(.top, 1)

            Spacer(minLength: 2)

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
                .frame(maxWidth: .infinity, minHeight: planActionHeight)
                // A status, not a control: a quiet green capsule with a hairline,
                // the same shape as the action buttons on the cards beside it
                // but without their orange, so it can't be mistaken for one.
                .background(Capsule().fill(Color.statusSuccess.opacity(colorScheme == .dark ? 0.20 : 0.16)))
                .overlay(Capsule().strokeBorder(Color.statusSuccess.opacity(0.55), lineWidth: 1))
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
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: planActionHeight - 2 * PillChrome.verticalPadding)
                }
                .buttonStyle(RaisedPillButtonStyle())
                .disabled(upgradingPlanId != nil)
                .accessibilityLabel("Downgrade to \(plan.name)")
                .accessibilityHint("Reviews switching to the \(plan.name) plan")
            } else {
                planActionButton(plan, canUpgrade: canUpgrade)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .meetingFlowRoundedGlass(
            cornerRadius: 16,
            tint: isCurrent ? Color.statusSuccess.opacity(0.07)
                : isRecommended ? Color.brandOrange.opacity(0.06) : nil
        )
        // The one card to look at: yours, or the recommended upgrade.
        .overlay {
            if isCurrent || isRecommended {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [(isCurrent ? Color.statusSuccess : Color.brandOrange).opacity(0.55),
                                     (isCurrent ? Color.statusSuccess : Color.brandOrange).opacity(0.12)],
                            startPoint: .top, endPoint: .bottom),
                        lineWidth: 1)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: isAnnualBilling)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(plan.name) plan")
    }

    /// "1 AI model", "All fast AI models", "All AI models, incl. Claude Sonnet".
    /// The Free fallback is a hidden retry, so it is not counted as a pick.
    private func planModelsLine(_ plan: PlanRow) -> String {
        let picks = plan.id == "free"
            ? plan.allowed_models.filter { $0 != AppConfig.fallbackAIModel.rawValue }
            : plan.allowed_models
        if picks.count <= 1 { return "1 AI model" }
        return picks.contains(AIModel.claudeSonnet55.rawValue)
            ? "All AI models, incl. Claude Sonnet"
            : "All fast AI models"
    }

    /// "5 screen captures a month" on a capped plan, "Screen capture" when the
    /// plan has no cap, nil when it has none at all.
    private func planCapturesLine(_ plan: PlanRow) -> String? {
        if plan.vision_tier == "none" { return nil }
        if plan.monthly_capture_limit >= 0 {
            return "\(plan.monthly_capture_limit) screen captures a month"
        }
        return plan.vision_tier == "advanced" ? "Advanced screen & code analysis" : "Screen capture"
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
        .frame(maxWidth: .infinity, minHeight: planActionHeight - 2 * PillChrome.verticalPadding)

        // Upgrading is the card's one primary action, so it gets the brand pill
        // used everywhere else; sideways moves stay a neutral pill. The glass
        // style filled the prominent case with a muted orange that matched no
        // other button in the app.
        Group {
            if canUpgrade {
                Button(action: tap) { label }
                    .buttonStyle(.pillProminent)
            } else {
                // `.buttonBorderShape(.capsule)` is ignored by the glass style, which
                // drew these as small-radius rectangles beside the pill above.
                Button(action: tap) { label }
                    .buttonStyle(RaisedPillButtonStyle())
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
                .font(.system(size: 8.5, weight: .bold))
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.4)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(emphasized ? Color.white : accent)
        .background(emphasized ? accent : accent.opacity(0.15))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(accent.opacity(emphasized ? 0.9 : 0.38), lineWidth: 0.7))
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

    /// One height for Upgrade, Current plan and Switch to, so every card in a
    /// row ends on the same line whichever of the three it shows.
    private let planActionHeight: CGFloat = 30

    private func planFeatureRow(_ text: String, systemImage: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 14)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "2,500 credits / month · ~560 min of meetings": credits first, the
    /// minutes give the count a scale (web and Windows parity).
    private func planAllowanceLine(credits: Int) -> String {
        "\(credits.formatted()) credits / month · \(MeetingCreditEstimate.planMinutes(credits: Double(credits))) of meetings"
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
                    Text("\(Int(subscriptionService.packCreditsAvailable).formatted()) credits active")
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.statusSuccess)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.statusSuccess.opacity(0.14), in: Capsule())
                }
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 210, maximum: 300), spacing: 10, alignment: .top)],
                spacing: 10
            ) {
                ForEach(subscriptionService.creditPacks) { pack in
                    creditPackMiniCard(pack)
                }
            }

            AutoTopUpSettingRow()

            // Footnote
            Label("Purchases are secured by Stripe. Boost credits expire 30 days after purchase.", systemImage: "lock.shield.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
                .labelStyle(FootnoteLabelStyle())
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

            // Price first, like the plan cards; then what it buys, one fact a
            // line, so every card wraps the same way and the three line up.
            VStack(alignment: .leading, spacing: 4) {
                Text(regionalPrice)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("\(regionalCredits.formatted()) credits")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 3) {
                    Label("\(MeetingCreditEstimate.planMinutes(credits: Double(regionalCredits))) of meetings", systemImage: "clock")
                    Label("Valid 30 days", systemImage: "calendar")
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
                .labelStyle(FootnoteLabelStyle())
                .padding(.top, 1)
            }

            Button {
                buyCreditPack(pack)
            } label: {
                HStack(spacing: 5) {
                    if buyingPackId == pack.id {
                        ProgressView().controlSize(.mini).scaleEffect(0.6)
                    } else {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.brandOrange)
                    }
                    Text(buyingPackId == pack.id ? "Opening…" : "Buy \(pack.name)")
                }
                .font(.system(size: 11, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: planActionHeight - 2 * PillChrome.verticalPadding)
            }
            // Raised neutral pill: upgrading a plan stays the page's one orange
            // action, but this must still read as a button on the card.
            .buttonStyle(RaisedPillButtonStyle())
            .disabled(buyingPackId != nil)
            .help("Buy \(regionalCredits.formatted()) credits that last 30 days, with Stripe")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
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
                .buttonStyle(.pillProminent)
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
        .padding(12)
        .meetingFlowRoundedGlass(cornerRadius: 16)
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
                            Text("Manage billing")
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 8.5, weight: .semibold))
                            Spacer()
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: planActionHeight - 2 * PillChrome.verticalPadding)
                    }
                    .buttonStyle(RaisedPillButtonStyle())
                    .help("Opens the Stripe billing portal")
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
                        Text(isSyncing ? "Checking…" : "Check for purchases")
                        Spacer()
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: planActionHeight - 2 * PillChrome.verticalPadding)
                }
                .buttonStyle(RaisedPillButtonStyle())
                .disabled(isSyncing)
                .help("Refreshes your plan and credits after a purchase")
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
                    }
                    .buttonStyle(QuietLinkButtonStyle())
                }
            }
        }
        .padding(14)
        .meetingFlowRoundedGlass(cornerRadius: 16)
    }

    // MARK: - Payment Failure Banner

    private var paymentFailureBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundColor(.statusDanger)

            VStack(alignment: .leading, spacing: 1) {
                Text("Payment failed")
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
                Text("Update card")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .buttonStyle(.pillDestructive)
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

    /// An unreachable account is named first: the plan shown below is a
    /// fallback, not the user's real plan.
    private var accessLimitTitle: String {
        if subscriptionService.isAccountUnreachable { return "Can't load your plan" }
        return subscriptionService.freeTierRefusal != nil ? "Free credits unavailable" : "Out of credits"
    }

    /// Out of credits, or Free credits refused on this device: the reason and
    /// the way forward, above the plans that resolve it.
    private var accessLimitBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: subscriptionService.isAccountUnreachable ? "icloud.slash" : "bolt.slash.fill")
                .font(.system(size: 14))
                .foregroundColor(.brandOrange)

            VStack(alignment: .leading, spacing: 1) {
                Text(accessLimitTitle)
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
            return date.formatted(date: .abbreviated, time: .omitted)
        }
        return isoString
    }
}

// MARK: - Small shared styles

/// Icon pinned to the first line of wrapping fine print, so a two-line note
/// doesn't centre its icon between the lines.
private struct FootnoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            configuration.icon
                .imageScale(.small)
            configuration.title
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A secondary button that stays visible on a glass card.
///
/// The shared neutral pill is a 12% white fill: on these translucent cards it
/// sank into the surface and "Switch to", "Buy" and "Check for purchases" read
/// as labels. This one is lit from above, has a real edge and a short shadow,
/// brightens under the pointer and settles on press.
struct RaisedPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RaisedPillBody(configuration: configuration)
    }
}

private struct RaisedPillBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let dark = colorScheme == .dark
        let lift = isHovered && isEnabled ? 0.05 : 0
        let pressed = isEnabled && configuration.isPressed

        configuration.label
            .font(PillChrome.buttonFont)
            .foregroundStyle(isEnabled ? Color.primary : Color.primary.opacity(0.4))
            .padding(.horizontal, PillChrome.horizontalPadding)
            .padding(.vertical, PillChrome.verticalPadding)
            .background {
                Capsule().fill(
                    dark
                        ? LinearGradient(colors: [.white.opacity(0.20 + lift), .white.opacity(0.13 + lift)], startPoint: .top, endPoint: .bottom)
                        : LinearGradient(colors: [.white, Color(white: 0.955 - lift)], startPoint: .top, endPoint: .bottom)
                )
            }
            .overlay {
                Capsule().strokeBorder(
                    LinearGradient(
                        colors: dark
                            ? [.white.opacity(0.30 + lift), .white.opacity(0.10)]
                            : [.black.opacity(0.10), .black.opacity(0.18)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            }
            .shadow(color: .black.opacity(isEnabled ? (dark ? 0.35 : 0.10) : 0), radius: pressed ? 1 : 2.5, y: pressed ? 0.5 : 1.5)
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(pressed ? 0.97 : 1)
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

/// A secondary text action: grey at rest, full contrast under the pointer, a
/// little dimmer while pressed. Replaces underlined text, which read as a web link.
private struct QuietLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietLinkBody(configuration: configuration)
    }
}

private struct QuietLinkBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .foregroundStyle(isHovered && isEnabled ? Color.primary : Color.settingsSecondary)
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

/// How much meeting time an account has left, as a colour.
enum CreditRunway: Equatable {
    case normal, low, critical

    /// Low below 20% of the allowance, or under an hour of meetings once half is
    /// gone. Critical below 5%, or under 15 minutes once three quarters are gone.
    /// The "once … gone" halves keep a small plan (Free is ~27 min in total) from
    /// starting the month already orange.
    static func level(remainingCredits: Double, creditLimit: Int) -> CreditRunway {
        guard creditLimit > 0 else { return .normal }
        let share = remainingCredits / Double(creditLimit)
        let minutes = remainingCredits / AppConfig.estimatedMixedCreditsPerMinute
        if share < 0.05 || (minutes < 15 && share < 0.25) { return .critical }
        if share < 0.20 || (minutes < 60 && share < 0.5) { return .low }
        return .normal
    }

    var color: Color? {
        switch self {
        case .normal: return nil
        case .low: return .brandOrange
        case .critical: return .statusDanger
        }
    }
}
