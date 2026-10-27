import SwiftUI

/// "Auto top-up" under Credit boosts: buy the chosen pack on the saved card when
/// about ten minutes of credits are left, at most three times a month.
///
/// Off, it is one quiet line and a switch. Flipping the switch opens the row in
/// place: pick a pack, read the one line naming the price and the limit, press
/// Turn on. No dialog — the consent is the row itself, and nothing is enabled
/// until that button. While on, a chip is already priced, so choosing another
/// pack applies at once with a brief check. A pause from the server (declined
/// card, bank confirmation) takes the meter's place with the reason and one way
/// back.
struct AutoTopUpSettingRow: View {
    @ObservedObject private var subscription = SubscriptionService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The switch was flipped on; waiting for Turn on.
    @State private var isConfirming = false
    /// The pack picked before turning on (the server keeps it once saved).
    @State private var draftPackId: String?
    /// Brief confirmation after a pack change while on.
    @State private var justSaved = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var status: AutoTopUpStatus? { subscription.autoTopUp }
    private var isOn: Bool { status?.enabled == true && status?.paused_reason == nil }
    private var isPaused: Bool { status?.enabled == true && status?.paused_reason != nil }
    private var isExpanded: Bool { status?.enabled == true || isConfirming }
    private var selectedPackId: String { draftPackId ?? status?.pack_id ?? subscription.creditPacks.first?.id ?? "boost" }

    private func pack(_ id: String) -> CreditPackRow? { subscription.creditPacks.first { $0.id == id } }

    private func price(_ pack: CreditPackRow) -> String {
        subscription.formatPrice(usdCents: pack.price_usd_cents)
    }

    private var motion: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.22)
    }

    var body: some View {
        if status != nil, !subscription.creditPacks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                header
                if isExpanded {
                    VStack(alignment: .leading, spacing: 10) {
                        packChips
                        footer
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.statusDanger)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isOn ? Color.brandOrange.opacity(0.35) : Color.primary.opacity(0.10), lineWidth: 0.6)
            }
            .animation(motion, value: isExpanded)
            .animation(motion, value: isOn)
            .animation(motion, value: isConfirming)
        }
    }

    // MARK: - Header: what it is, and the switch

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill((isPaused ? Color.statusWarning : Color.brandOrange).opacity(0.16))
                Image(systemName: isPaused ? "pause.fill" : "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isPaused ? Color.statusWarning : Color.brandOrange)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text("Auto top-up")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                Text(isOn ? "On · when about 10 min are left" : isPaused ? "Paused" : isConfirming ? "Choose a pack" : "Never run out mid-meeting")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.settingsSecondary)
                    .contentTransition(.opacity)
            }

            Spacer(minLength: 12)

            if isSaving {
                ProgressView().controlSize(.small)
            }
            Toggle("Auto top-up", isOn: Binding(
                get: { isOn || isConfirming },
                set: { on in
                    errorMessage = nil
                    if on {
                        isConfirming = true
                    } else if isConfirming {
                        isConfirming = false
                        draftPackId = nil
                    } else {
                        save(enabled: false, packId: selectedPackId)
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Color.brandOrange)
            .controlSize(.small)
            .disabled(isSaving)
        }
    }

    // MARK: - Pack choice

    private var packChips: some View {
        HStack(spacing: 6) {
            ForEach(subscription.creditPacks.prefix(3)) { pack in
                let selected = pack.id == selectedPackId
                Button {
                    guard !selected else { return }
                    // On: the chip names the price, so the pick is the consent
                    // and applies now. Otherwise it is a draft until Turn on.
                    if isOn { save(enabled: true, packId: pack.id, confirmChange: true) } else { draftPackId = pack.id }
                } label: {
                    VStack(spacing: 1) {
                        Text("\(pack.credits.formatted()) credits")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(price(pack))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(selected ? Color.brandOrange.opacity(0.85) : Color.settingsSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .foregroundStyle(selected ? Color.brandOrange : Color.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(selected ? Color.brandOrange.opacity(0.14) : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(selected ? Color.brandOrange.opacity(0.55) : Color.primary.opacity(0.10),
                                          lineWidth: selected ? 1 : 0.6)
                    )
                }
                .buttonStyle(.overlayPress)
                .disabled(isSaving)
                .accessibilityLabel("\(pack.name), \(pack.credits.formatted()) credits for \(price(pack))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    // MARK: - This month, or why it stopped

    @ViewBuilder
    private var footer: some View {
        if isConfirming, let pack = pack(selectedPackId) {
            HStack(spacing: 10) {
                Text("Charges \(price(pack)) on your saved card when about 10 min are left · up to \(status?.monthly_limit ?? 3)× a month")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.numericText())
                Spacer(minLength: 8)
                Button {
                    save(enabled: true, packId: pack.id)
                } label: {
                    Text("Turn on")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.brandOrange))
                }
                .buttonStyle(.overlayPress)
                .disabled(isSaving)
                .keyboardShortcut(.defaultAction)
            }
        } else if isPaused, let explanation = status?.pauseExplanation {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.statusWarning)
                Text(explanation)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.statusWarning)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Turn on again") { save(enabled: true, packId: selectedPackId) }
                    .buttonStyle(.overlayPress)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.brandOrange)
                    .disabled(isSaving)
            }
        } else if let status {
            HStack(spacing: 8) {
                // One dot per automatic purchase this month.
                HStack(spacing: 4) {
                    ForEach(0..<status.monthly_limit, id: \.self) { index in
                        Circle()
                            .fill(index < status.used_this_month ? Color.brandOrange : Color.primary.opacity(0.14))
                            .frame(width: 6, height: 6)
                    }
                }
                .accessibilityHidden(true)
                Text(status.hasReachedMonthlyLimit
                     ? "All \(status.monthly_limit) used this month · resumes next month"
                     : "\(status.used_this_month) of \(status.monthly_limit) this month · saved card")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.settingsSecondary)
                if justSaved {
                    Label("Saved", systemImage: "checkmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.statusSuccess)
                        .transition(.opacity)
                }
            }
            .animation(motion, value: justSaved)
        }
    }

    private func save(enabled: Bool, packId: String, confirmChange: Bool = false) {
        isSaving = true
        errorMessage = nil
        Task {
            defer { isSaving = false }
            do {
                try await subscription.setAutoTopUp(enabled: enabled, packId: packId)
                isConfirming = false
                draftPackId = nil
                if confirmChange {
                    justSaved = true
                    try? await Task.sleep(for: .seconds(1.6))
                    justSaved = false
                }
            } catch {
                errorMessage = ErrorPresentation.message(for: error, fallback: "Couldn't change auto top-up. Try again.")
            }
        }
    }
}
