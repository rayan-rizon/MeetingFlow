import AppKit
import SwiftUI

/// Moves a subscriber to a lower plan without leaving the app: reviews the
/// change with the server, says exactly when it takes effect, and schedules it
/// for the end of the paid period. Used to open the billing website instead.
struct PlanChangeSheet: View {
    let plan: PlanRow
    let interval: String
    let dismiss: () -> Void

    @ObservedObject private var subscription = SubscriptionService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .loading

    private enum Phase: Equatable {
        case loading
        case review(PlanChangePreview)
        case confirming(PlanChangePreview)
        case done(String)
        case unavailable(String, contactSupport: Bool)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.settingsSecondary)
                Text("Switch to \(plan.name)")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
            }

            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
                .id(phaseKey)
        }
        .padding(20)
        .frame(width: 420)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: phaseKey)
        .task { await load() }
    }

    private var phaseKey: String {
        switch phase {
        case .loading: "loading"
        case .review: "review"
        case .confirming: "confirming"
        case .done: "done"
        case .unavailable: "unavailable"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            loadingContent
        case .review(let preview):
            reviewContent(preview, busy: false)
        case .confirming(let preview):
            reviewContent(preview, busy: true)
        case .done(let message):
            doneContent(message)
        case .unavailable(let message, let contactSupport):
            unavailableContent(message, contactSupport: contactSupport)
        }
    }

    private var loadingContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking your subscription…")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.settingsSecondary)
            }
            .frame(minHeight: 80)
            buttons(primaryTitle: nil, primaryAction: nil)
        }
    }

    private func reviewContent(_ preview: PlanChangePreview, busy: Bool) -> some View {
        let target = preview.target_plan ?? plan.name
        let fromLabel = "From " + (endDate(preview) ?? "renewal")
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                comparisonRow(label: "Now", plan: preview.current_plan,
                              amount: preview.current_amount, interval: preview.current_interval)
                comparisonRow(label: fromLabel, plan: target,
                              amount: preview.target_amount, interval: preview.target_interval)
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Text(explanation(preview))
                .font(.system(size: 12))
                .foregroundStyle(Color.settingsSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if preview.can_schedule {
                buttons(primaryTitle: "Confirm Switch", primaryAction: { Task { await confirm(preview) } }, busy: busy)
            } else {
                buttons(primaryTitle: "Open Billing", primaryAction: openPortal)
            }
        }
    }

    private func doneContent(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.statusSuccess)
                .fixedSize(horizontal: false, vertical: true)
            buttons(primaryTitle: "Done", primaryAction: dismiss, showsCancel: false)
        }
    }

    private func unavailableContent(_ message: String, contactSupport: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.settingsSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if contactSupport {
                buttons(primaryTitle: "Contact Support", primaryAction: openSupport)
            } else {
                buttons(primaryTitle: nil, primaryAction: nil)
            }
        }
    }

    private func comparisonRow(label: String, plan: String, amount: Int?, interval: String?) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
                .frame(width: 110, alignment: .leading)
            Text(plan)
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            if let amount {
                Text(subscription.formatPrice(usdCents: amount) + (interval == "year" ? "/yr" : "/mo"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
            }
        }
    }

    private func buttons(
        primaryTitle: String?,
        primaryAction: (() -> Void)?,
        busy: Bool = false,
        showsCancel: Bool = true
    ) -> some View {
        HStack(spacing: 8) {
            Spacer()
            if showsCancel {
                Button("Cancel", action: dismiss)
                    .buttonStyle(.pill)
                    .keyboardShortcut(.cancelAction)
            }
            if let primaryTitle, let primaryAction {
                Button(action: primaryAction) {
                    HStack(spacing: 6) {
                        if busy { ProgressView().controlSize(.mini) }
                        Text(primaryTitle)
                    }
                }
                .buttonStyle(.pillProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(busy)
            }
        }
        .padding(.top, 4)
    }

    private func endDate(_ preview: PlanChangePreview) -> String? {
        guard let raw = preview.ends_at else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        return date?.formatted(date: .abbreviated, time: .omitted)
    }

    private func explanation(_ preview: PlanChangePreview) -> String {
        let when = endDate(preview).map { "on \($0)" } ?? "at your next renewal"
        if preview.can_schedule {
            return "You keep \(preview.current_plan) and its credits until then. \(plan.name) starts \(when), and nothing is charged today."
        }
        if preview.cancelling {
            return "Your subscription is set to end, so it can't be switched here. Renew it in Billing first."
        }
        if preview.has_schedule {
            return "A plan change is already scheduled\(preview.pending_plan.map { " (\($0))" } ?? ""). Review it in Billing."
        }
        return "This change has to be confirmed in Billing."
    }

    private func load() async {
        do {
            let preview = try await subscription.previewPlanChange(planId: plan.id, interval: interval)
            phase = .review(preview)
        } catch {
            phase = unavailable(for: error)
        }
    }

    private func confirm(_ preview: PlanChangePreview) async {
        phase = .confirming(preview)
        do {
            try await subscription.schedulePlanChange(planId: plan.id, interval: interval, version: preview.version)
            let when = endDate(preview).map { "on \($0)" } ?? "at your next renewal"
            phase = .done("Done. You'll move to \(plan.name) \(when).")
        } catch {
            phase = unavailable(for: error)
        }
    }

    private func unavailable(for error: Error) -> Phase {
        // 404: no Stripe subscription behind this plan (granted directly).
        if SubscriptionService.serverStatus(from: error) == 404 {
            return .unavailable(
                "Your \(subscription.displayPlanName) plan isn't billed through a subscription, so it can't be switched here. Contact support to change it.",
                contactSupport: true
            )
        }
        let message = SubscriptionService.serverMessage(from: error)
            ?? ErrorPresentation.message(for: error, fallback: "Couldn't check your subscription. Try again.")
        return .unavailable(message, contactSupport: false)
    }

    private func openPortal() {
        Task {
            if let url = try? await subscription.createPortal() { NSWorkspace.shared.open(url) }
            dismiss()
        }
    }

    private func openSupport() {
        if let url = URL(string: "https://meetingflow.app/contact") { NSWorkspace.shared.open(url) }
        dismiss()
    }
}
