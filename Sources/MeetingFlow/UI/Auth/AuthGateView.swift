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
            Color(red: 0.03, green: 0.03, blue: 0.06)
                .ignoresSafeArea()

            // ── Ambient glows ────────────────────────────────────────
            if !reduceMotion {
                // Brand amber glow behind logo
                RadialGradient(
                    colors: [
                        Color.brandOrange.opacity(0.18),
                        Color.clear
                    ],
                    center: .init(x: 0.5, y: 0.15),
                    startRadius: 0,
                    endRadius: 320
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
                        Spacer(minLength: 20)

                        // ── Hero Section ─────────────────────────────
                        VStack(spacing: 20) {
                            // App Icon — macOS style
                            ZStack {
                                // Outer glow ring
                                Circle()
                                    .fill(Color.brandOrange.opacity(0.15))
                                    .frame(width: 100, height: 100)
                                    .blur(radius: 16)

                                // macOS-style icon with rounded square + gradient
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                Color.brandOrange,
                                                Color(red: 0.88, green: 0.52, blue: 0.0)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 72, height: 72)
                                    .shadow(color: Color.brandOrange.opacity(0.5), radius: 18, x: 0, y: 8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                                            .stroke(Color.white.opacity(0.18), lineWidth: 1)
                                    )

                                // Waveform icon inside
                                Image(systemName: "waveform.path")
                                    .font(.system(size: 32, weight: .bold))
                                    .foregroundStyle(
                                        LinearGradient(
                                            colors: [Color.white, Color.white.opacity(0.85)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .symbolRenderingMode(.hierarchical)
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
                        .padding(.bottom, 28)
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
                            .frame(maxWidth: 390)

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
