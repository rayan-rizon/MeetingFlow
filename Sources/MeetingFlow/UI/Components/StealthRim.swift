import SwiftUI

/// While the overlay is hidden from screen sharing, its edge carries a soft,
/// cool silver line: a quiet sign the panel is shielded, visible wherever the
/// user is looking, without a badge competing with the status line. With
/// stealth off nothing is drawn. Turning stealth on sends one light sweep
/// around the edge.
///
/// The glow is static on purpose: a breathing edge would redraw the overlay
/// on every frame for the whole meeting.
struct StealthRim: View {
    let cornerRadius: CGFloat
    @AppStorage("isStealthMode") private var isStealthMode = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep: Double = 1

    private static let silver = Color(red: 0.80, green: 0.87, blue: 1.00)

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if isStealthMode {
                shape
                    .strokeBorder(Self.silver, lineWidth: 4)
                    .blur(radius: 5)
                    .opacity(0.14)
                    .clipShape(shape)
                shape
                    .strokeBorder(Self.silver.opacity(0.42), lineWidth: 1)
                // One light arc that travels the edge once when stealth turns on.
                shape
                    .trim(from: max(0, sweep - 0.12), to: sweep)
                    .stroke(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .opacity(sweep < 1 ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(OverlayMotion.surface(), value: isStealthMode)
        .onChange(of: isStealthMode) { _, isOn in
            guard isOn, !reduceMotion else { return }
            sweep = 0
            withAnimation(.easeInOut(duration: 0.9)) { sweep = 1.12 }
        }
    }
}
