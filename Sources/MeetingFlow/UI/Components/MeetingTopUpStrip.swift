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
        case done(credits: Int)
        case message(String)
    }

    @State private var phase: Phase = .idle
    /// Dismissed for the rest of this meeting.
    @State private var dismissed = false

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
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: isVisible)
        .animation(.easeOut(duration: 0.2), value: phase)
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
        case .confirm(let preview, let requestID):
            confirmation(preview, requestID: requestID)
        case .charging(let preview):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Charging \(price(preview.amount_cents)) to \(preview.cardLabel)…")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
            }
        case .done(let credits):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.statusSuccess)
                Text("Added \(credits.formatted()) credits. Keep going.")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                Spacer()
            }
        case .message(let text):
            HStack(spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(Color.brandOrange)
                Text(text)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("OK") { phase = .idle }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.brandOrange)
            }
        }
    }

    private var headline: String {
        if subscription.isOutOfCredits {
            return "Out of credits — this meeting is on reserve"
        }
        if let remaining = subscription.creditsRemainingIncludingPacks {
            return "\(Int(remaining).formatted()) credits left"
        }
        return "Running low on credits"
    }

    private var packPicker: some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.brandOrange)
            Text(headline)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .lineLimit(1)
            Spacer(minLength: 6)
            ForEach(subscription.creditPacks.prefix(3)) { pack in
                Button {
                    Task { await start(pack) }
                } label: {
                    HStack(spacing: 4) {
                        if case .loading(let id) = phase, id == pack.id {
                            ProgressView().controlSize(.mini)
                        }
                        Text("+\(pack.credits.formatted()) · \(price(pack.price_usd_cents))")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.brandOrange.opacity(0.16)))
                    .overlay(Capsule().stroke(Color.brandOrange.opacity(0.45), lineWidth: 0.5))
                    .foregroundStyle(Color.brandOrange)
                }
                .buttonStyle(.plain)
                .disabled(phase != .idle)
                .help("Add \(pack.credits.formatted()) credits for \(price(pack.price_usd_cents))")
            }
            Button {
                dismissed = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Hide for this meeting")
        }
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
            .buttonStyle(.plain)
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
        phase = .loading(packId: pack.id)
        do {
            let preview = try await subscription.quickTopUpPreview(packId: pack.id)
            if preview.isReady {
                phase = .confirm(preview, requestID: UUID())
            } else {
                await openCheckout(packId: pack.id, reason: preview.reason)
            }
        } catch {
            phase = .message("Couldn't load your payment details. Try again, or add credits in Settings › Subscription.")
        }
    }

    private func charge(_ preview: QuickTopUpPreview, requestID: UUID) async {
        guard let packId = preview.pack_id else { return }
        phase = .charging(preview)
        do {
            let result = try await subscription.quickTopUp(packId: packId, requestID: requestID)
            switch result.status {
            case "succeeded":
                phase = .done(credits: result.credits ?? preview.credits ?? 0)
                try? await Task.sleep(for: .seconds(3))
                if case .done = phase { phase = .idle }
            case "processing":
                phase = .message("Payment is processing — your credits arrive in a moment.")
            case "use_checkout":
                await openCheckout(packId: packId, reason: result.reason)
            default:
                phase = .message(
                    (result.message ?? "Your card was declined.")
                        + " Add credits with another card in Settings › Subscription."
                )
            }
        } catch {
            // The request id makes a retry the same charge, so it is safe to try again.
            phase = .message("Couldn't reach billing. Nothing was charged twice — try again in a moment.")
        }
    }

    private func openCheckout(packId: String, reason: String?) async {
        do {
            let url = try await subscription.createCreditPackCheckout(packId: packId)
            NSWorkspace.shared.open(url)
            phase = .message(
                reason == "authentication_required"
                    ? "Your bank wants to confirm this payment — finish it in your browser."
                    : "Finish the purchase in your browser; credits appear here right after."
            )
        } catch {
            phase = .message(error.localizedDescription)
        }
    }

    private func price(_ cents: Int?) -> String {
        let value = Double(cents ?? 0) / 100
        return value.formatted(.currency(code: "USD"))
    }
}
