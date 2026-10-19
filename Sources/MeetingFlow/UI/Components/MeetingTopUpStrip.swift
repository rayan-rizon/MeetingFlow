import AppKit
import SwiftUI

/// Credit packs in the live overlay, for the moment a meeting is running low.
///
/// Settings › Subscription is the wrong place to discover you are out of
/// credits mid-interview: it means leaving the meeting window for a checkout
/// tab. This strip appears only while a meeting is running and credits are in
/// their last tenth (or gone — the meeting keeps going on the server's small
/// overdraft), and buys a pack with the card already on file after one
/// confirmation that names the amount and the card. When one tap is not
/// possible (no saved card, a bank asking for 3-D Secure) the same button
/// opens Checkout in the browser instead.
struct MeetingTopUpStrip: View {
    @ObservedObject private var subscription = SubscriptionService.shared
    @ObservedObject private var stt = STTService.shared
    @Environment(\.colorScheme) private var colorScheme

    private enum Phase: Equatable {
        case idle
        case loading(packId: String)
        case confirm(QuickTopUpPreview, requestID: UUID)
        case charging(QuickTopUpPreview)
        case pending(requestID: UUID)
        case done(credits: Int, requestID: UUID?)
        case message(String)
    }

    @State private var phase: Phase = .idle
    @State private var canContactSupport = false
    /// Dismissed for the rest of this meeting.
    @State private var dismissed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isVisible: Bool {
        guard stt.isListening, !dismissed else { return false }
        if phase != .idle { return true }
        return subscription.showsMeetingTopUp
    }

    var body: some View {
        Group {
            if isVisible {
                content
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(background)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: OverlayMotion.quick) : OverlayMotion.surface(), value: isVisible)
        .animation(reduceMotion ? .easeOut(duration: OverlayMotion.quick) : OverlayMotion.surface(), value: phase)
        .onChange(of: stt.isListening) { _, listening in
            // A new meeting starts with the strip available again.
            if !listening {
                dismissed = false
                phase = .idle
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .idle, .loading:
            packPicker
                .transition(phaseSwap)
        case .confirm(let preview, let requestID):
            confirmation(preview, requestID: requestID)
                .transition(phaseSwap)
        case .charging(let preview):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Charging \(price(preview.amount_cents)) to \(preview.cardLabel)…")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .transition(phaseSwap)
        case .done(let credits, let requestID):
            HStack(spacing: 8) {
                PurchaseDoneMark()
                Text("Purchased \(credits.formatted()) credits. Balance updated.")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                Spacer()
                Button("Done") {
                    do {
                        if let requestID { try subscription.acknowledgeTopUp(requestID: requestID) }
                        phase = .idle
                    } catch {
                        phase = .message("Your purchase is confirmed. We couldn't save its receipt. Check payment before buying again.")
                    }
                }.buttonStyle(.overlayPress)
            }
            .transition(phaseSwap)
        case .pending(let requestID):
            HStack(spacing: 8) {
                Text("Checking your purchase. Your card will not be charged again.")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                Spacer()
                Button("Check payment") { Task { await checkPayment(requestID: requestID) } }
                    .buttonStyle(.overlayPress)
            }
            .transition(phaseSwap)
        case .message(let text):
            HStack(spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(Color.brandOrange)
                Text(text)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if canContactSupport, let url = URL(string: "https://meetingflow.app/contact") {
                    Link("Contact support", destination: url)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.brandOrange)
                }
                Button("OK") { phase = .idle }
                    .buttonStyle(.overlayPress)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.brandOrange)
            }
            .transition(phaseSwap)
        }
    }

    /// One step of the purchase flow handing over to the next, in the same
    /// vocabulary as every other text swap in the overlay.
    private var phaseSwap: AnyTransition { reduceMotion ? .opacity : .textSwap }

    // MARK: - Low-credit presentation
    //
    // "57 credits left" was a bare number: no scale, no unit anyone plans in.
    // The strip now leads with the time the balance buys, keeps the exact
    // credits as supporting detail, shows how much of the allowance is left,
    // and names each pack by what it adds.

    private var engine: TranscriptionEngine { STTService.shared.currentTranscriptionEngine() }

    private var remainingCredits: Double? { subscription.creditsRemainingIncludingPacks }

    private var minutesLeft: Double? {
        remainingCredits.flatMap { MeetingCreditEstimate.minutes(credits: $0, engine: engine) }
    }

    private var isUrgent: Bool {
        if subscription.isOutOfCredits { return true }
        guard let minutesLeft else { return false }
        return minutesLeft < MeetingCreditEstimate.urgentMinutes
    }

    private var tint: Color { isUrgent ? Color.statusDanger : Color.brandOrange }

    private var headline: String {
        if subscription.isOutOfCredits { return "You're out of credits" }
        if let minutesLeft {
            return "\(MeetingCreditEstimate.describe(minutes: minutesLeft).capitalizedFirst) of meeting left"
        }
        if let remaining = remainingCredits {
            return "\(Int(remaining).formatted()) credits remaining"
        }
        return "Running low on credits"
    }

    private var detail: String {
        if subscription.isOutOfCredits {
            return "This meeting is running on a short reserve. Add credits to keep transcribing."
        }
        guard let remaining = remainingCredits else { return "Add credits to keep going." }
        let credits = Int(remaining).formatted()
        if subscription.creditLimit > 0 {
            return "\(credits) of \(subscription.creditLimit.formatted()) credits left"
        }
        return "\(credits) credits left"
    }

    /// 0...1 share of the allowance still available; nil when it is not meaningful.
    private var fractionRemaining: Double? {
        guard let remaining = remainingCredits, subscription.creditLimit > 0 else { return nil }
        let total = max(Double(subscription.creditLimit), remaining)
        return min(1, max(0, remaining / total))
    }

    private func packMinutes(_ pack: CreditPackRow) -> String? {
        MeetingCreditEstimate.minutes(credits: Double(pack.credits), engine: engine)
            .map { MeetingCreditEstimate.describe(minutes: $0).replacingOccurrences(of: "about ", with: "~") }
    }

    private var packPicker: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.16))
                Image(systemName: subscription.isOutOfCredits ? "bolt.slash.fill" : "bolt.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if let fraction = fractionRemaining, !subscription.isOutOfCredits {
                        creditBar(fraction)
                    }
                    Text(detail)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Text("Add credits")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    ForEach(subscription.creditPacks.prefix(3)) { pack in
                        packButton(pack)
                    }
                }
                addCreditsMenu
            }

            Button {
                dismissed = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.overlayPress)
            .help("Hide for this meeting")
            .accessibilityLabel("Hide low credit notice for this meeting")
        }
    }

    private func creditBar(_ fraction: Double) -> some View {
        Capsule()
            .fill(Color.primary.opacity(0.10))
            .frame(width: 64, height: 4)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(tint)
                    .frame(width: max(4, 64 * fraction), height: 4)
            }
            .accessibilityHidden(true)
    }

    private func packButton(_ pack: CreditPackRow) -> some View {
        Button {
            Task { await start(pack) }
        } label: {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    if case .loading(let id) = phase, id == pack.id {
                        ProgressView().controlSize(.mini)
                    }
                    Text("\(pack.credits.formatted()) credits")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                }
                Text([price(pack.price_usd_cents), packMinutes(pack)].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.brandOrange.opacity(0.8))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.brandOrange.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.brandOrange.opacity(0.45), lineWidth: 0.5))
            .foregroundStyle(Color.brandOrange)
        }
        .buttonStyle(.overlayPress)
        .disabled(phase != .idle)
        .help("Add \(pack.credits.formatted()) credits for \(price(pack.price_usd_cents))")
        .accessibilityLabel("Add \(pack.credits.formatted()) credits for \(price(pack.price_usd_cents))")
    }

    /// The narrow layout: one button, packs in a menu.
    private var addCreditsMenu: some View {
        Menu {
            ForEach(subscription.creditPacks.prefix(3)) { pack in
                Button {
                    Task { await start(pack) }
                } label: {
                    Text("\(pack.credits.formatted()) credits — \(price(pack.price_usd_cents))")
                }
            }
        } label: {
            Text("Add credits")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.brandOrange.opacity(0.16)))
                .overlay(Capsule().stroke(Color.brandOrange.opacity(0.45), lineWidth: 0.5))
                .foregroundStyle(Color.brandOrange)
        }
        .menuStyle(.button)
        .buttonStyle(.overlayPress)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(phase != .idle)
    }

    private func confirmation(_ preview: QuickTopUpPreview, requestID: UUID) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "creditcard.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.brandOrange)
            Text("Add \((preview.credits ?? 0).formatted()) credits for \(price(preview.amount_cents)) on \(preview.cardLabel)?")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .lineLimit(2)
            Spacer(minLength: 6)
            Button("Cancel") { phase = .idle }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Button {
                Task { await charge(preview, requestID: requestID) }
            } label: {
                Text("Confirm")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.brandOrange))
            }
            .buttonStyle(.overlayPress)
            .keyboardShortcut(.defaultAction)
        }
    }

    private var background: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.ultraThinMaterial)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.brandOrange.opacity(0.35), lineWidth: 0.5)
        )
    }

    // MARK: - Actions

    private func start(_ pack: CreditPackRow) async {
        canContactSupport = false
        phase = .loading(packId: pack.id)
        do {
            let preview = try await subscription.quickTopUpPreview(packId: pack.id)
            if preview.isReady, let requestID = preview.requestID {
                phase = .confirm(preview, requestID: requestID)
            } else if preview.status == "processing", let requestID = preview.requestID {
                phase = .pending(requestID: requestID)
            } else if preview.status == "succeeded" {
                await subscription.refresh()
                phase = .done(credits: preview.credits ?? 0, requestID: preview.requestID)
            } else {
                await openCheckout(packId: pack.id, reason: preview.reason)
            }
        } catch {
            phase = .message("Couldn't load your payment details. Try again, or add credits in Settings › Subscription.")
        }
    }

    private func charge(_ preview: QuickTopUpPreview, requestID: UUID) async {
        guard let packId = preview.pack_id else { return }
        canContactSupport = false
        phase = .charging(preview)
        do {
            let result = try await subscription.quickTopUp(packId: packId, requestID: requestID)
            switch result.status {
            case "succeeded":
                phase = .done(credits: result.credits ?? preview.credits ?? 0, requestID: result.requestID ?? requestID)
            case "processing":
                phase = .pending(requestID: result.requestID ?? requestID)
            case "use_checkout":
                await openCheckout(packId: packId, reason: result.reason)
            default:
                phase = .message(
                    ("The purchase wasn’t completed. Check your credit balance and payment method before retrying.")
                        + " Add credits with another card in Settings › Subscription."
                )
            }
        } catch {
            canContactSupport = true
            phase = .pending(requestID: requestID)
        }
    }

    private func checkPayment(requestID: UUID) async {
        do {
            let result = try await subscription.quickTopUpStatus(requestID: requestID)
            if result.status == "succeeded" {
                phase = .done(credits: result.credits ?? 0, requestID: result.requestID ?? requestID)
            } else if result.status == "processing" {
                phase = .pending(requestID: requestID)
            } else {
                phase = .message("The purchase was not completed. You can choose a credit pack again.")
            }
        } catch {
            phase = .pending(requestID: requestID)
        }
    }

    private func openCheckout(packId: String, reason: String?) async {
        canContactSupport = false
        do {
            let url = try await subscription.createCreditPackCheckout(packId: packId)
            guard NSWorkspace.shared.open(url) else { throw URLError(.cannotOpenFile) }
            phase = .message(
                reason == "authentication_required"
                    ? "Your bank wants to confirm this payment — finish it in your browser."
                    : "Finish the purchase in your browser; credits appear here right after."
            )
        } catch {
            canContactSupport = ErrorPresentation.shouldContactSupport(for: error)
            let message = ErrorPresentation.message(for: error, fallback: "Couldn’t open checkout. Try again, or open Subscription in Settings.")
            phase = .message(canContactSupport
                ? message + " Contact support if it keeps failing."
                : message)
        }
    }

    private func price(_ cents: Int?) -> String {
        let value = Double(cents ?? 0) / 100
        return value.formatted(.currency(code: "USD"))
    }
}


private extension String {
    /// Upper-cases only the first character ("about 12 min" -> "About 12 min").
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// The check that confirms a purchase. It arrives from `badgeScale` rather than
/// from nothing, so the one rare, high-stakes beat in this strip reads as
/// something landing instead of something blinking on.
private struct PurchaseDoneMark: View {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(Color.statusSuccess)
            .scaleEffect(shown || reduceMotion ? 1 : OverlayMotion.badgeScale)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: OverlayMotion.quick) : OverlayMotion.surface()) { shown = true }
            }
    }
}
