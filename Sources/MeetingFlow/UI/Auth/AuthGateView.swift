import SwiftUI

// MARK: - AuthGateView

/// Full-screen authentication gate. Users must sign in before using the app.
/// Supports email/password sign-in/sign-up and Google OAuth.
struct AuthGateView: View {

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var isVisible = false

    var body: some View {
        ZStack {
            // New premium background effects
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.06, blue: 0.1), // Deep navy
                    Color(red: 0.01, green: 0.01, blue: 0.02)  // Near-black
                ],
                startPoint: .top,
                endPoint: .bottom
            ).ignoresSafeArea()
            
            if !reduceMotion {
                AuthGlowView()
            }

            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 5)

                        // Logo & Title
                        VStack(spacing: 16) {
                            AuthLogoView()
                                .shadow(color: Color(red: 1.0, green: 0.75, blue: 0.0).opacity(0.3), radius: 20)
                                .scaleEffect(isVisible || reduceMotion ? 1 : 0.8)
                                .opacity(isVisible || reduceMotion ? 1 : 0)

                            Text("Meeting Flow")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundColor(.white)
                                .offset(y: isVisible || reduceMotion ? 0 : 10)
                                .opacity(isVisible || reduceMotion ? 1 : 0)

                            Text("Elevate your workspace synchronization")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                                .offset(y: isVisible || reduceMotion ? 0 : 10)
                                .opacity(isVisible || reduceMotion ? 1 : 0)
                        }
                        .padding(.bottom, 12)
                        .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8).delay(0.1), value: isVisible)

                        // Auth Card
                        AuthFormCard()
                            .scaleEffect(isVisible || reduceMotion ? 1 : 0.95)
                            .opacity(isVisible || reduceMotion ? 1 : 0)
                            .offset(y: isVisible || reduceMotion ? 0 : 20)
                            .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.75).delay(0.2), value: isVisible)
                            .frame(maxWidth: 380)

                        // Footer
                        VStack(spacing: 4) {
                            Text("By continuing, you agree to Meeting Flow's")
                            HStack(spacing: 4) {
                                Button("Terms of Service") {}.underline()
                                Text("and")
                                Button("Privacy Policy") {}.underline()
                            }
                        }
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .padding(.top, 24)

                        Spacer(minLength: 40)
                    }
                    .padding()
                }
            }
        }
        .onAppear {
            if !reduceMotion {
                isVisible = true
            }
        }
    }
}

