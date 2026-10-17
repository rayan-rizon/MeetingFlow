import SwiftUI

// MARK: - AuthGateView

/// Full-screen authentication gate. Users must sign in before using the app.
/// Supports email/password sign-in/sign-up and Google OAuth.
struct AuthGateView: View {

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isVisible = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: authBackgroundColors,
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            // One warm source behind the mark. The pulsing scale animation was
            // removed — a login screen that breathes is a distraction, and it
            // kept a timer running for as long as the window was open.
            RadialGradient(
                colors: [Color.brandOrange.opacity(0.10), .clear],
                center: .init(x: 0.5, y: 0.16),
                startRadius: 0,
                endRadius: 300
            )
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: 28)

                    // ── Hero ─────────────────────────────────────────
                    VStack(spacing: 14) {
                        AuthLogoView(size: 56)
                            .scaleEffect(isVisible || reduceMotion ? 1 : 0.85)
                            .opacity(isVisible || reduceMotion ? 1 : 0)

                        VStack(spacing: 5) {
                            Text("Meeting Flow")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(primaryTextColor)

                            Text("Your AI meeting co-pilot")
                                .font(.system(size: 12.5))
                                .foregroundStyle(subtitleColor)
                        }
                        .offset(y: isVisible || reduceMotion ? 0 : 8)
                        .opacity(isVisible || reduceMotion ? 1 : 0)

                        HStack(spacing: 6) {
                            featurePill(icon: "waveform", label: "Live transcription")
                            featurePill(icon: "sparkles", label: "AI answers")
                            featurePill(icon: "eye.slash", label: "Stealth mode")
                        }
                        .opacity(isVisible || reduceMotion ? 1 : 0)
                    }
                    .padding(.bottom, 22)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.82).delay(0.05),
                        value: isVisible
                    )

                    // ── Card ─────────────────────────────────────────
                    AuthFormCard()
                        .frame(maxWidth: 380)
                        .opacity(isVisible || reduceMotion ? 1 : 0)
                        .offset(y: isVisible || reduceMotion ? 0 : 12)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.82).delay(0.14),
                            value: isVisible
                        )

                    // ── Footer ───────────────────────────────────────
                    // Real links: the policy names read as plain text with no
                    // way to open what was being agreed to.
                    Text(.init("By continuing you agree to our [Terms of Service](https://meetingflow.app/terms) and [Privacy Policy](https://meetingflow.app/privacy)."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(footerTextColor)
                        .tint(Color.brandOrangeSoft)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                        .padding(.top, 16)

                    Spacer(minLength: 28)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
            }
        }
        .onAppear { isVisible = true }
    }

    private func featurePill(icon: String, label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.brandOrange)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(subtitleColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(colorScheme == .light ? Color.black.opacity(0.04) : Color.white.opacity(0.05))
        )
        .overlay(
            Capsule().stroke(colorScheme == .light ? Color.black.opacity(0.07) : Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    private var authBackgroundColors: [Color] {
        if colorScheme == .light {
            return [
                Color(red: 0.96, green: 0.96, blue: 0.97),
                Color(red: 0.92, green: 0.92, blue: 0.94)
            ]
        }

        // Warm near-black, matching the site's --surface-base (#07070a) and the
        // onboarding window. Was a blue-leaning near-black.
        return [
            Color(red: 0x0D / 255, green: 0x0D / 255, blue: 0x11 / 255),
            Color(red: 0x07 / 255, green: 0x07 / 255, blue: 0x0A / 255),
            Color.black
        ]
    }

    private var primaryTextColor: Color {
        colorScheme == .light ? Color.black.opacity(0.90) : Color.white.opacity(0.95)
    }

    private var subtitleColor: Color {
        colorScheme == .light ? Color.black.opacity(0.52) : Color.white.opacity(0.45)
    }

    private var footerTextColor: Color {
        colorScheme == .light ? Color.black.opacity(0.38) : Color.white.opacity(0.28)
    }
}

#Preview("Auth gate — latest palette") {
    AuthGateView()
        .frame(width: 460, height: 620)
}
