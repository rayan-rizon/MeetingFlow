import SwiftUI

// An admin-controlled offer, drawn two ways: a slim strip across the top of the
// main window (A) and a small card in its bottom corner (C). Neither appears in
// the live overlay or the control bar, and neither appears during a meeting.

private enum PromoMotion {
    /// Enter and exit: short, ease-out, so the response is instant and the
    /// settle is gentle.
    static func animation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? .easeOut(duration: 0.15) : OverlayMotion.surface(0.22)
    }
}

/// A pressable control: confirms the click with a slight squeeze.
private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct OfferTag: View {
    var body: some View {
        Text("Offer")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.brandOrange, in: Capsule())
            .accessibilityHidden(true)
    }
}

private struct OfferCountdown: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.brandOrange)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.brandOrange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct OfferCTA: View {
    let label: String
    var fillsWidth = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .background(Color.brandOrange, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }
}

private struct DismissButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Dismiss offer")
    }
}

// MARK: A. Strip

struct PromoStripView: View {
    let offer: PromoOffer
    let now: Date
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            OfferTag()
            Text(offer.title)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 8)
            OfferCountdown(text: PromoOfferPolicy.remainingText(endsAt: offer.endsAt, now: now))
            if let label = offer.ctaLabel, offer.ctaURL != nil {
                OfferCTA(label: label, action: onOpen)
            }
            if offer.dismissible { DismissButton(action: onDismiss) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.brandOrange.opacity(0.10))
        .overlay(alignment: .bottom) { Divider().opacity(0.6) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Offer: \(offer.title)")
    }
}

/// Reserves no space when there is no offer; slides and fades in when one is live.
struct PromoStripHost: View {
    @ObservedObject private var center = PromoOfferCenter.shared
    // Observed so an offer hides the moment a meeting starts.
    @ObservedObject private var stt = STTService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let offer = center.offer(for: .strip)
            VStack(spacing: 0) {
                if let offer {
                    PromoStripView(
                        offer: offer, now: context.date,
                        onOpen: { center.open(offer) },
                        onDismiss: { withAnimation(PromoMotion.animation(reduceMotion: reduceMotion)) { center.dismiss(offer) } })
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
                }
            }
            .animation(PromoMotion.animation(reduceMotion: reduceMotion), value: offer?.id)
        }
    }
}

// MARK: C. Toast

struct PromoToastView: View {
    let offer: PromoOffer
    let now: Date
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                OfferTag()
                OfferCountdown(text: PromoOfferPolicy.remainingText(endsAt: offer.endsAt, now: now))
                Spacer(minLength: 0)
                if offer.dismissible { DismissButton(action: onDismiss) }
            }
            Text(offer.title)
                .font(.system(size: 14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let body = offer.body {
                Text(body)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let label = offer.ctaLabel, offer.ctaURL != nil {
                OfferCTA(label: label, fillsWidth: true, action: onOpen)
            }
        }
        .padding(12)
        .frame(width: 280, alignment: .leading)
        .background(Color.settingsSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Offer: \(offer.title)")
    }
}

/// Bottom-trailing card. It leaves the rest of the window clickable.
struct PromoToastHost: View {
    @ObservedObject private var center = PromoOfferCenter.shared
    @ObservedObject private var stt = STTService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let offer = center.offer(for: .toast)
            ZStack(alignment: .bottomTrailing) {
                Color.clear.allowsHitTesting(false)
                if let offer {
                    PromoToastView(
                        offer: offer, now: context.date,
                        onOpen: { center.open(offer) },
                        onDismiss: { withAnimation(PromoMotion.animation(reduceMotion: reduceMotion)) { center.dismiss(offer) } })
                    .padding(16)
                    .transition(reduceMotion
                        ? .opacity
                        : .opacity.combined(with: .scale(scale: 0.97, anchor: .bottomTrailing)).combined(with: .offset(y: 8)))
                }
            }
            .animation(PromoMotion.animation(reduceMotion: reduceMotion), value: offer?.id)
        }
    }
}
