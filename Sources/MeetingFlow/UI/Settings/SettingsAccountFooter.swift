import AppKit
import SwiftUI

/// The account, its plan and what is left of it, pinned to the foot of the
/// Settings sidebar so it is visible from every page. Sign out lives here too;
/// it used to be reachable only at the bottom of the billing page.
struct SettingsAccountFooter: View {
    let openBilling: () -> Void
    /// Previews only: show a signed-in account without a live session.
    var previewAccount: (email: String, plan: String)? = nil

    @ObservedObject private var auth = SupabaseService.shared
    @ObservedObject private var subscription = SubscriptionService.shared
    @State private var confirmingSignOut = false
    @State private var showingMenu = false

    var body: some View {
        if auth.isAuthenticated || previewAccount != nil {
            signedIn
        } else {
            Button {
                (NSApp.delegate as? AppDelegate)?.showAuthGate()
            } label: {
                Label("Sign In", systemImage: "person.crop.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pillProminent)
            .accessibilityHint("Opens the sign-in window")
        }
    }

    private var email: String { previewAccount?.email ?? auth.currentUser?.email ?? "Signed in" }

    private var emailName: String {
        email.split(separator: "@", maxSplits: 1).first.map(String.init) ?? email
    }

    private var initial: String {
        email.first.map { String($0).uppercased() } ?? "•"
    }

    /// "Premium · ~18 h left". Time, not credits: a bare credit count has no
    /// scale anyone can plan a meeting around.
    private var planLine: String {
        if let previewAccount { return previewAccount.plan }
        let plan = subscription.displayPlanName
        guard subscription.creditLimit >= 0 else { return "\(plan) · Unlimited" }
        let used = subscription.creditsUsed + subscription.pendingLocalCredits
        let remaining = max(0, Double(subscription.creditLimit) - used) + subscription.packCreditsAvailable
        guard let time = MeetingCreditEstimate.approximateMeetingTime(credits: remaining) else {
            return "\(plan) · No time left"
        }
        return "\(plan) · \(time) left"
    }

    /// The whole card opens the account menu, like the account switcher in
    /// macOS apps. It opens upward from the card at the card's own width: the
    /// system menu used before dropped below the window's foot, wider than the
    /// card and offset to its left, so nothing in it lined up with the avatar.
    private var signedIn: some View {
        Button {
            showingMenu.toggle()
        } label: {
            AccountCardLabel(initial: initial, name: emailName, planLine: planLine, isOpen: showingMenu)
        }
        .buttonStyle(AccountCardPressStyle())
        .help("\(email)\n\(planLine) (estimate at the default transcription rate)")
        .accessibilityLabel("Account: \(email), \(planLine)")
        .accessibilityHint("Opens account actions")
        .popover(isPresented: $showingMenu, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 2) {
                AccountMenuRow(title: "Plan & Billing", systemImage: "creditcard") {
                    showingMenu = false
                    openBilling()
                }
                Divider().padding(.horizontal, 8).padding(.vertical, 3)
                AccountMenuRow(title: "Sign Out", systemImage: "rectangle.portrait.and.arrow.right", isDestructive: true) {
                    showingMenu = false
                    confirmingSignOut = true
                }
            }
            .padding(6)
            .frame(width: 208)
        }
        .confirmationDialog("Sign out of Meeting Flow?", isPresented: $confirmingSignOut) {
            Button("Sign Out", role: .destructive) {
                Task { await SupabaseService.shared.signOut() }
            }
        } message: {
            Text("You can sign back in at any time.")
        }
    }
}

/// One row of the account popover. The icon column is fixed so both titles
/// start on the same line, and the row highlights on hover like a menu item.
private struct AccountMenuRow: View {
    let title: String
    let systemImage: String
    var isDestructive = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isDestructive ? Color.statusDanger : Color.primary)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.08 : 0))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.1), value: isHovered)
    }
}

/// A slight dip on press, so the card confirms the click before the popover opens.
private struct AccountCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Avatar, name and plan in one compact glass row. Hover lifts the glass
/// slightly so the card reads as the button it is.
private struct AccountCardLabel: View {
    let initial: String
    let name: String
    let planLine: String
    var isOpen = false

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 9) {
            Text(initial)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(
                    Circle().fill(LinearGradient(
                        colors: [Color.brandOrange, Color.brandOrange.opacity(0.7)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                )
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                Text(planLine)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.settingsSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        // 9 pt round the 30 pt avatar keeps the capsule's ends concentric
        // with it.
        .padding(.leading, 9)
        .padding(.trailing, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Capsule())
        .meetingFlowCapsuleGlass()
        .overlay {
            Capsule()
                .fill(Color.primary.opacity(isHovered || isOpen ? (colorScheme == .dark ? 0.06 : 0.04) : 0))
                .allowsHitTesting(false)
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
    }
}

#Preview("Account footer") {
    SettingsAccountFooter(openBilling: {}, previewAccount: ("alexius.rizon@gmail.com", "Premium · ~19 h left"))
        .padding(12)
        .frame(width: 244)
}
