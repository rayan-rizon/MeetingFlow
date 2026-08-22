import SwiftUI

/// Ambient background glow component for auth screen.
struct AuthGlowView: View {
    var body: some View {
        ZStack {
            // Top-center brand orange radial glow (primary)
            RadialGradient(
                gradient: Gradient(colors: [
                    Color.brandOrange.opacity(0.12),
                    .clear
                ]),
                center: .init(x: 0.5, y: 0.05),
                startRadius: 0,
                endRadius: 500
            )
            .scaleEffect(x: 1.4, y: 1.0)
            .offset(y: -80)

            // Middle-left soft brand highlight
            RadialGradient(
                gradient: Gradient(colors: [
                    Color.brandOrangeSoft.opacity(0.09),
                    .clear
                ]),
                center: .leading,
                startRadius: 0,
                endRadius: 420
            )
            .offset(x: -80, y: 80)
            .blur(radius: 50)

            // Middle-right warm brand highlight
            RadialGradient(
                gradient: Gradient(colors: [
                    Color.brandOrange.opacity(0.06),
                    .clear
                ]),
                center: .trailing,
                startRadius: 0,
                endRadius: 380
            )
            .offset(x: 120, y: -30)
            .blur(radius: 45)

            // Bottom subtle amber warmth
            RadialGradient(
                gradient: Gradient(colors: [
                    Color.brandOrange.opacity(0.05),
                    .clear
                ]),
                center: .bottom,
                startRadius: 0,
                endRadius: 400
            )
            .offset(y: 60)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

#Preview {
    ZStack {
        Color.adaptiveBackground.ignoresSafeArea()
        AuthGlowView()
    }
}
