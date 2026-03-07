import SwiftUI

/// Top radial glow component matching the reference design.
struct AuthGlowView: View {
    var body: some View {
        ZStack {
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.31, green: 0.27, blue: 0.9, opacity: 0.12),
                    .clear
                ]),
                center: .top,
                startRadius: 0,
                endRadius: 600
            )
            .scaleEffect(x: 1.5, y: 1.0)
            .offset(y: -100)
            
            // Subtle amber glow near bottom
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 1.0, green: 0.75, blue: 0.0, opacity: 0.03),
                    .clear
                ]),
                center: .bottom,
                startRadius: 0,
                endRadius: 400
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

#Preview {
    ZStack {
        Color(red: 0.02, green: 0.02, blue: 0.04).ignoresSafeArea()
        AuthGlowView()
    }
}
