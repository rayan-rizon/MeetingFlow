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

            // Middle-Left soft indigo glow
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.31, green: 0.27, blue: 0.9, opacity: 0.09),
                    .clear
                ]),
                center: .leading,
                startRadius: 0,
                endRadius: 420
            )
            .offset(x: -80, y: 80)
            .blur(radius: 50)

            // Middle-Right muted purple
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.5, green: 0.1, blue: 0.8, opacity: 0.06),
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
        Color(red: 0.03, green: 0.03, blue: 0.06).ignoresSafeArea()
        AuthGlowView()
    }
}
