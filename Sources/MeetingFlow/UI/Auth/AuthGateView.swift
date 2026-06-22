import SwiftUI

// MARK: - AuthGateView

/// Full-screen authentication gate. Users must sign in before using the app.
/// Supports email/password sign-in/sign-up and Google OAuth.
struct AuthGateView: View {

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var isVisible = false
    @State private var glowPulse = false

    var body: some View {
        ZStack {
            // ── Deep background ──────────────────────────────────────
            // Darker top-to-bottom gradient instead of a flat fill: rich near-black
            // at the top fading to pure black at the bottom for more depth.
            LinearGradient(
                colors: [
                    Color(red: 0.018, green: 0.018, blue: 0.032),
                    Color(red: 0.008, green: 0.008, blue: 0.014),
                    Color.black
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            // ── Ambient glows ────────────────────────────────────────
            if !reduceMotion {
                // Brand amber glow behind logo — subtle, so it reads as a faint
                // halo rather than a brown wash over the whole top.
                RadialGradient(
                    colors: [
                        Color.brandOrange.opacity(0.07),
                        Color.clear
                    ],
                    center: .init(x: 0.5, y: 0.13),
                    startRadius: 0,
                    endRadius: 260
                )
                .ignoresSafeArea()
                .scaleEffect(glowPulse ? 1.1 : 1.0)
                .animation(
                    reduceMotion ? nil : .easeInOut(duration: 4).repeatForever(autoreverses: true),
                    value: glowPulse
                )

                // Indigo edge glow
                AuthGlowView()
            }

            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 6)

                        // ── Hero Section ─────────────────────────────
                        VStack(spacing: 20) {
                            // App Icon — macOS style
                            ZStack {
                                // Outer glow ring
                                Circle()
                                    .fill(Color.brandOrange.opacity(0.15))
                                    .frame(width: 100, height: 100)
                                    .blur(radius: 16)

                                AuthLogoView(size: 84)
                            }
                            .scaleEffect(isVisible || reduceMotion ? 1 : 0.7)
                            .opacity(isVisible || reduceMotion ? 1 : 0)

                            // App Name
                            VStack(spacing: 6) {
                                Text("Meeting Flow")
                                    .font(.system(size: 26, weight: .bold, design: .rounded))
                                    .foregroundStyle(
                                        LinearGradient(
                                            colors: [Color.white, Color.white.opacity(0.8)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )

                                // Tagline with brand accent
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.brandOrange)
                                    Text("Your AI meeting co-pilot")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(Color(white: 0.55))
                                }
                            }
                            .offset(y: isVisible || reduceMotion ? 0 : 12)
                            .opacity(isVisible || reduceMotion ? 1 : 0)

                            // ── Feature Pills ────────────────────────
                            HStack(spacing: 8) {
                                featurePill(icon: "mic.fill", label: "Live Transcription")
                                featurePill(icon: "brain.head.profile", label: "AI Answers")
                                featurePill(icon: "eye.slash.fill", label: "Invisible")
                            }
                            .offset(y: isVisible || reduceMotion ? 0 : 8)
                            .opacity(isVisible || reduceMotion ? 1 : 0)
                        }
                            .padding(.bottom, 18)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.65, dampingFraction: 0.78).delay(0.1),
                            value: isVisible
                        )

                        // ── Auth Card ────────────────────────────────
                        AuthFormCard()
                            .scaleEffect(isVisible || reduceMotion ? 1 : 0.95)
                            .opacity(isVisible || reduceMotion ? 1 : 0)
                            .offset(y: isVisible || reduceMotion ? 0 : 16)
                            .animation(
                                reduceMotion ? nil : .spring(response: 0.65, dampingFraction: 0.75).delay(0.2),
                                value: isVisible
                            )
                            .frame(maxWidth: 424)

                        // ── Footer ───────────────────────────────────
                        VStack(spacing: 4) {
                            Text("By continuing, you agree to Meeting Flow's")
                            HStack(spacing: 4) {
                                Button("Terms of Service") {}.underline()
                                Text("and")
                                Button("Privacy Policy") {}.underline()
                            }
                        }
                        .font(.system(size: 10))
                        .foregroundColor(Color(white: 0.35))
                        .padding(.top, 20)

                        Spacer(minLength: 40)
                    }
                    .padding(.horizontal)
                }
            }
        }
        .onAppear {
            if !reduceMotion {
                isVisible = true
                glowPulse = true
            }
        }
    }

    private func featurePill(icon: String, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.brandOrange)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(Color(white: 0.6))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.07), lineWidth: 1))
    }
}
