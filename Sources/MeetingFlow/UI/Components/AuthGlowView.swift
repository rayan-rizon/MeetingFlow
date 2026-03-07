import SwiftUI

/// Top radial glow component matching the reference design.
struct AuthGlowView: View {
    var body: some View {
        ZStack {
            // Top Indigo Glow
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.31, green: 0.27, blue: 0.9, opacity: 0.15),
                    .clear
                ]),
                center: .top,
                startRadius: 0,
                endRadius: 600
            )
            .scaleEffect(x: 1.5, y: 1.0)
            .offset(y: -100)
            
            // Middle-Left Deep Purple Glow
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.5, green: 0.1, blue: 0.8, opacity: 0.08),
                    .clear
                ]),
                center: .leading,
                startRadius: 0,
                endRadius: 500
            )
            .offset(x: -100, y: 100)
            .blur(radius: 60)
            
            // Middle-Right Subtle Amber Glow
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 1.0, green: 0.6, blue: 0.0, opacity: 0.05),
                    .clear
                ]),
                center: .trailing,
                startRadius: 0,
                endRadius: 400
            )
            .offset(x: 150, y: -50)
            .blur(radius: 40)
            
            // Bottom Center Muted Amber Glow
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 1.0, green: 0.75, blue: 0.0, opacity: 0.04),
                    .clear
                ]),
                center: .bottom,
                startRadius: 0,
                endRadius: 450
            )
            .offset(y: 50)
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
