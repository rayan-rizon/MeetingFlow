import SwiftUI

// MARK: - AuthGateView

/// Full-screen authentication gate. Users must sign in before using the app.
/// Supports email/password sign-in/sign-up and Google OAuth.
struct AuthGateView: View {

    @ObservedObject var auth = SupabaseService.shared

    @State private var isSignUp = false
    @State private var email = ""
    @State private var password = ""
    @State private var fullName = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var isSubmitting = false
    @State private var showForgotPassword = false

    var body: some View {
        ZStack {
            // Premium dynamic background
            LiquidBackground(style: .onboarding)
                .background(Color(red: 0.04, green: 0.03, blue: 0.08))
                .ignoresSafeArea()
            
            DotGridOverlay(spacing: 30, dotSize: 1.2, opacity: 0.08)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 40)

                        // Logo & Title
                        VStack(spacing: 12) {
                            Image(systemName: "waveform.circle.fill")
                                .font(.system(size: 56, weight: .light))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [.purple, .blue],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )

                            Text("Meeting Flow")
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .foregroundColor(.white)

                            Text("AI-Powered Interview Assistant")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.bottom, 40)

                        // Auth Card
                        VStack(spacing: 20) {
                            // Toggle Sign In / Sign Up
                            HStack(spacing: 0) {
                                authTabButton("Sign In", isSelected: !isSignUp) { isSignUp = false }
                                authTabButton("Sign Up", isSelected: isSignUp) { isSignUp = true }
                            }
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                            // Form fields
                            VStack(spacing: 16) {
                                if isSignUp {
                                    AuthTextField(placeholder: "Full Name", text: $fullName, icon: "person.fill")
                                }

                                AuthTextField(placeholder: "Email Address", text: $email, icon: "envelope.fill")

                                AuthTextField(placeholder: "Password", text: $password, icon: "lock.fill", isSecure: true)

                                if isSignUp {
                                    AuthTextField(placeholder: "Confirm Password", text: $confirmPassword, icon: "lock.shield.fill", isSecure: true)
                                }
                            }

                            // Error / Success messages
                            if let error = errorMessage {
                                Text(error)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.red)
                                    .multilineTextAlignment(.center)
                                    .transition(.opacity)
                            }

                            if let success = successMessage {
                                Text(success)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.green)
                                    .multilineTextAlignment(.center)
                                    .transition(.opacity)
                            }

                            // Submit Button
                            Button(action: submit) {
                                HStack(spacing: 12) {
                                    if isSubmitting {
                                        ProgressView()
                                            .scaleEffect(0.6)
                                            .tint(.white)
                                    }
                                    Text(isSignUp ? "Create Account" : "Sign In")
                                        .font(.system(size: 15, weight: .bold, design: .rounded))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color(red: 1.0, green: 0.62, blue: 0.04))
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .shadow(color: Color.orange.opacity(0.2), radius: 10, x: 0, y: 5)
                            }
                            .buttonStyle(.plain)
                            .disabled(isSubmitting)
                            .opacity(isSubmitting ? 0.7 : 1)

                            // Divider
                            HStack {
                                Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
                                Text("or").font(.system(size: 12)).foregroundStyle(.secondary)
                                Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
                            }

                            // Google OAuth
                            Button(action: signInWithGoogle) {
                                HStack(spacing: 10) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 14, weight: .bold))
                                    Text("Continue with Google")
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.white.opacity(0.04))
                                .foregroundColor(.primary)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)

                            // Forgot Password
                            if !isSignUp {
                                Button("Forgot Password?") {
                                    showForgotPassword = true
                                }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.blue.opacity(0.8))
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(32)
                        .background(
                            GlassCard(cornerRadius: 24) {
                                EmptyView()
                            }
                            .shadow(color: Color.black.opacity(0.3), radius: 30, x: 0, y: 20)
                        )
                        .frame(maxWidth: 400)

                        Spacer(minLength: 40)
                    }
                    .padding()
                }
            }
            .padding()
        }
        .animation(.easeInOut(duration: 0.2), value: isSignUp)
        .animation(.easeInOut(duration: 0.2), value: errorMessage)
        .sheet(isPresented: $showForgotPassword) {
            forgotPasswordSheet
        }
    }

    // MARK: - Components

    private func authTabButton(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.15)) { action() }
        }) {
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                .foregroundColor(isSelected ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(isSelected ? Color.white.opacity(0.1) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }


    private var forgotPasswordSheet: some View {
        VStack(spacing: 20) {
            Text("Reset Password")
                .font(.system(size: 18, weight: .bold))

            TextField("Email", text: $email)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)

            Button("Send Reset Link") {
                Task {
                    do {
                        try await SupabaseService.shared.resetPassword(email: email)
                        successMessage = "Check your email for the reset link."
                        showForgotPassword = false
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(40)
        .frame(width: 400, height: 200)
    }

    // MARK: - Actions

    private func submit() {
        errorMessage = nil
        successMessage = nil

        guard !email.isEmpty, !password.isEmpty else {
            errorMessage = "Please fill in all fields."
            return
        }

        if isSignUp {
            guard !fullName.isEmpty else {
                errorMessage = "Please enter your full name."
                return
            }
            guard password == confirmPassword else {
                errorMessage = "Passwords do not match."
                return
            }
            guard password.count >= 8 else {
                errorMessage = "Password must be at least 8 characters."
                return
            }
        }

        isSubmitting = true

        Task {
            do {
                if isSignUp {
                    let _ = try await SupabaseService.shared.signUp(email: email, password: password, fullName: fullName)
                    await MainActor.run {
                        successMessage = "Account created! Check your email to confirm."
                        isSubmitting = false
                    }
                } else {
                    let _ = try await SupabaseService.shared.signIn(email: email, password: password)
                    await MainActor.run { isSubmitting = false }
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isSubmitting = false
                }
            }
        }
    }

    private func signInWithGoogle() {
        isSubmitting = true
        errorMessage = nil

        Task {
            do {
                try await SupabaseService.shared.signInWithGoogle()
                await MainActor.run { isSubmitting = false }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isSubmitting = false
                }
            }
        }
    }
}
