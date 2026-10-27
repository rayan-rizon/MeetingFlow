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
    /// The stage the user hid; a more urgent stage shows the strip again.
    @State private var dismissedStage: MeetingCreditStage?
    /// The packs replace the notice once the user taps Top up.
    @State private var showsPacks = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMeetingRunning: Bool {
        #if DEBUG
        if subscription.debugTopUpPreview != nil { return true }
        #endif
        return stt.isListening
    }

    private var isVisible: Bool {
        guard isMeetingRunning else { return false }
        if phase != .idle { return true }
        guard subscription.showsMeetingTopUp else { return false }
        if let dismissedStage, stage <= dismissedStage { return false }
        return true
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
        .animation(reduceMotion ? .easeOut(duration: OverlayMotion.quick) : OverlayMotion.surface(), value: showsPacks)
        .animation(reduceMotion ? .easeOut(duration: OverlayMotion.quick) : OverlayMotion.surface(), value: stage)
        #if DEBUG
        .onChange(of: subscription.debugTopUpPreview) { _, preview in
            showsPacks = preview?.showsPacks ?? false
            dismissedStage = nil
        }
        #endif
        .onChange(of: stt.isListening) { _, listening in
            // A new meeting starts with the strip available again.
            if !listening {
                dismissedStage = nil
                showsPacks = false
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
    // One quiet row, so a meeting is not crowded by billing: what is left, in
    // minutes, and one Top up button. The row escalates through
    // `MeetingCreditStage` — running low, ending soon, on the reserve, reserve
    // ending — and each step may show again after the previous one was hidden.
    // The packs appear only when asked for.

    private var engine: TranscriptionEngine { STTService.shared.currentTranscriptionEngine() }

    private var remainingCredits: Double? { subscription.creditsRemainingIncludingPacks }

    private var minutesLeft: Double? {
        remainingCredits.flatMap { MeetingCreditEstimate.minutes(credits: $0, engine: engine) }
    }

    private var reserveCredits: Double { subscription.meetingReserveCreditsLeft }

    private var reserveMinutesLeft: Double? {
        MeetingCreditEstimate.minutes(credits: reserveCredits, engine: engine)
    }

    private var stage: MeetingCreditStage {
        MeetingCreditStage.current(
            isOutOfCredits: subscription.meetingIsOutOfCredits,
            minutesLeft: minutesLeft,
            reserveCreditsLeft: reserveCredits,
            reserveMinutesLeft: reserveMinutesLeft
        )
    }

    private var tint: Color { stage.isCritical ? Color.statusDanger : Color.brandOrange }

    /// Filled controls need more weight than text: the softer dark-mode red read
    /// as pink under white type.
    private var fillTint: Color { stage.isCritical ? Color.destructiveAction : Color.brandOrange }

    private var hasStopped: Bool { stage == .reserveEnding && reserveCredits <= 0 }

    /// The minutes this stage counts down: the allowance before the reserve, the
    /// reserve after it.
    private var stageMinutes: Double? {
        stage.isCritical ? reserveMinutesLeft : minutesLeft
    }

    /// The ring empties with the time left. A full ring is half an hour of
    /// allowance, or fifteen minutes of reserve, so the last stretch is visible.
    private var gaugeFraction: Double {
        if hasStopped { return 0 }
        guard let minutes = stageMinutes else { return stage.isCritical ? 0.15 : 0.35 }
        let span = stage.isCritical ? 15.0 : 30.0
        return min(1, max(0.04, minutes / span))
    }

    /// "25 min", "1 h 5 min": the number people plan with, leading the row.
    private var timeValue: String {
        if hasStopped { return "Out of credits" }
        guard let minutes = stageMinutes else {
            return stage.isCritical ? "On reserve" : "Low on credits"
        }
        return MeetingCreditEstimate.describe(minutes: minutes)
            .replacingOccurrences(of: "about ", with: "")
            .capitalizedFirst
    }

    /// Auto top-up will buy a pack before the reserve: the row says so and
    /// stops pressing for a manual purchase.
    private var autoTopUpCovers: Bool {
        subscription.autoTopUp?.isActive == true && !stage.isCritical
    }

    private var autoPackCredits: String {
        let id = subscription.autoTopUp?.pack_id
        let credits = subscription.creditPacks.first { $0.id == id }?.credits
        return credits.map { "\($0.formatted()) credits" } ?? "a credit pack"
    }

    /// One short phrase after the number. The fuller explanation is the tooltip.
    private var timeLabel: String {
        if hasStopped { return "captions and answers paused" }
        if autoTopUpCovers {
            return stage == .endingSoon ? "left · auto top-up adds \(autoPackCredits)" : "of credits left · auto top-up on"
        }
        guard stageMinutes != nil else { return stage.isCritical ? "captions stop when it ends" : "top up anytime" }
        switch stage {
        case .low: return "of credits left"
        case .endingSoon: return "until credits run out"
        case .onReserve: return "left on reserve"
        case .reserveEnding: return "of reserve left"
        }
    }

    private var detail: String {
        if autoTopUpCovers {
            return "Auto top-up buys \(autoPackCredits) on your saved card when about 10 minutes are left."
        }
        switch stage {
        case .low: return "Your meeting keeps going. Top up anytime."
        case .endingSoon: return "Top up now so this meeting isn't interrupted."
        case .onReserve: return "Your credits are used up. When the reserve ends, captions and answers stop."
        case .reserveEnding:
            return hasStopped
                ? "Captions and answers have stopped. Add credits to resume."
                : "Captions and answers stop when the reserve runs out."
        }
    }

    private func packMinutes(_ pack: CreditPackRow) -> String? {
        MeetingCreditEstimate.minutes(credits: Double(pack.credits), engine: engine)
            .map { MeetingCreditEstimate.describe(minutes: $0).replacingOccurrences(of: "about ", with: "") }
    }

    @ViewBuilder
    private var packPicker: some View {
        if showsPacks {
            packRow
                .transition(phaseSwap)
        } else {
            noticeRow
                .transition(phaseSwap)
        }
    }

    private var noticeRow: some View {
        HStack(spacing: 10) {
            CreditGauge(fraction: gaugeFraction, tint: tint, stopped: hasStopped)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(timeValue)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(stage.isCritical ? tint : Color.primary)
                    .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                Text(timeLabel)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .help(detail)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(timeValue) \(timeLabel). \(detail)")

            Spacer(minLength: 8)

            Button {
                showsPacks = true
            } label: {
                let filled = stage >= .endingSoon && !autoTopUpCovers
                Text(hasStopped ? "Add credits" : "Top up")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(filled ? fillTint : tint.opacity(0.14)))
                    .overlay(Capsule().stroke(filled ? Color.white.opacity(0.18) : tint.opacity(0.4), lineWidth: 0.5))
                    .foregroundStyle(filled ? Color.white : tint)
            }
            .buttonStyle(.overlayPress)
            .help("Choose a credit pack")

            // Once captions have stopped this row is the only explanation and
            // the only way forward, so it stays (it also stands in for the
            // caption banner, see UnifiedView).
            if !hasStopped { closeButton }
        }
        // One line, but the row keeps the height the two-line version had.
        .frame(minHeight: 32)
    }

    /// The packs, shown in place of the notice once the user asks to top up.
    private var packRow: some View {
        HStack(spacing: 8) {
            Button {
                showsPacks = false
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.overlayPress)
            .accessibilityLabel("Back")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(subscription.creditPacks.prefix(3).enumerated()), id: \.element.id) { index, pack in
                        packButton(pack, index: index)
                    }
                }
                HStack {
                    addCreditsMenu
                    Spacer(minLength: 0)
                }
            }

            closeButton
        }
        .frame(minHeight: 32)
    }

    private var closeButton: some View {
        Button {
            dismissedStage = stage
            showsPacks = false
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.overlayPress)
        .help("Hide until it gets more urgent")
        .accessibilityLabel("Hide low credit notice until it gets more urgent")
    }

    /// Equal-width cards: credits lead, price and the time they buy follow.
    private func packButton(_ pack: CreditPackRow, index: Int) -> some View {
        Button {
            Task { await start(pack) }
        } label: {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    if case .loading(let id) = phase, id == pack.id {
                        ProgressView().controlSize(.mini)
                    }
                    Text("\(pack.credits.formatted()) credits")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                }
                Text([price(pack.price_usd_cents), packMinutes(pack)].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.brandOrange.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.brandOrange.opacity(0.4), lineWidth: 0.5))
            .foregroundStyle(Color.brandOrange)
        }
        .buttonStyle(.overlayPress)
        .disabled(phase != .idle)
        .modifier(PackCardEntrance(index: index, reduceMotion: reduceMotion))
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
                .stroke(tint.opacity(0.35), lineWidth: 0.5)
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
                purchased(credits: preview.credits ?? 0, requestID: preview.requestID)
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
                purchased(credits: result.credits ?? preview.credits ?? 0, requestID: result.requestID ?? requestID)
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

    /// Credits landed: say so, put the notice away, and bring back live
    /// captions if they stopped because the credits ran out.
    private func purchased(credits: Int, requestID: UUID?) {
        phase = .done(credits: credits, requestID: requestID)
        showsPacks = false
        dismissedStage = nil
        STTService.shared.resumeLiveCaptionsAfterTopUp()
    }

    private func checkPayment(requestID: UUID) async {
        do {
            let result = try await subscription.quickTopUpStatus(requestID: requestID)
            if result.status == "succeeded" {
                purchased(credits: result.credits ?? 0, requestID: result.requestID ?? requestID)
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

/// The ring around the bolt empties with the time left, so urgency reads at a
/// glance without another line of text.
private struct CreditGauge: View {
    let fraction: Double
    let tint: Color
    let stopped: Bool

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.10), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: stopped ? "bolt.slash.fill" : "bolt.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 26, height: 26)
        .animation(.easeOut(duration: 0.25), value: fraction)
        .accessibilityHidden(true)
    }
}

/// Pack cards arrive one after another (40 ms apart) from just below, so the
/// row reads as three choices rather than one block. Reduce Motion fades only.
private struct PackCardEntrance: ViewModifier {
    let index: Int
    let reduceMotion: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 4)
            .onAppear {
                withAnimation(.easeOut(duration: 0.2).delay(Double(index) * 0.04)) { shown = true }
            }
    }
}
