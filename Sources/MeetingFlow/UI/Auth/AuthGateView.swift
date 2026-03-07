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
            // New premium background effects
            Color(red: 0.05, green: 0.05, blue: 0.08).ignoresSafeArea()
            
            AuthGlowView()
            AuthWaveView()

            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 60)

                        // Logo & Title
                        VStack(spacing: 16) {
                            AuthLogoView()
                                .shadow(color: Color(red: 1.0, green: 0.75, blue: 0.0).opacity(0.3), radius: 20)

                            Text("Meeting Flow")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundColor(.white)

                            Text("Elevate your workspace synchronization")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        .padding(.bottom, 40)

                        // Auth Card
                        VStack(spacing: 24) {
                            // Tabs
                            HStack(spacing: 0) {
                                authTabButton("Sign In", isSelected: !isSignUp) { isSignUp = false }
                                authTabButton("Sign Up", isSelected: isSignUp) { isSignUp = true }
                            }
                            .padding(4)
                            .background(Color(white: 0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .padding(.bottom, 8)

                            // Form fields
                            VStack(spacing: 16) {
                                if isSignUp {
                                    AuthTextField(placeholder: "Full Name", text: $fullName, icon: "person.fill")
                                        .transition(.move(edge: .top).combined(with: .opacity))
                                }

                                AuthTextField(placeholder: "Email Address", text: $email, icon: "envelope.fill")

                                VStack(alignment: .trailing, spacing: 12) {
                                    AuthTextField(placeholder: "Password", text: $password, icon: "lock.fill", isSecure: true)
                                    
                                    if !isSignUp {
                                        Button("Forgot password?") {
                                            showForgotPassword = true
                                        }
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(Color(red: 1.0, green: 0.62, blue: 0.04))
                                        .buttonStyle(.plain)
                                    }
                                }

                                if isSignUp {
                                    AuthTextField(placeholder: "Confirm Password", text: $confirmPassword, icon: "lock.shield.fill", isSecure: true)
                                        .transition(.move(edge: .top).combined(with: .opacity))
                                }
                            }

                            // Feedback messages
                            if let error = errorMessage {
                                Text(error)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.red.opacity(0.9))
                                    .multilineTextAlignment(.center)
                            }

                            if let success = successMessage {
                                Text(success)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.green.opacity(0.9))
                                    .multilineTextAlignment(.center)
                            }

                            // Submit Button
                            Button(action: submit) {
                                HStack(spacing: 12) {
                                    if isSubmitting {
                                        ProgressView().scaleEffect(0.8).tint(.white)
                                    }
                                    Text(isSignUp ? "Sign Up" : "Sign In")
                                        .font(.system(size: 15, weight: .semibold))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(Color(red: 1.0, green: 0.62, blue: 0.04))
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .disabled(isSubmitting)

                            // Divider
                            HStack {
                                Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
                                Text("or")
                                    .font(.system(size: 14, weight: .regular))
                                    .foregroundColor(Color(white: 0.5))
                                Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
                            }
                            .padding(.vertical, 8)

                            // Google OAuth
                            Button(action: signInWithGoogle) {
                                HStack(spacing: 12) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 15, weight: .medium))
                                    
                                    Text("Continue with Google")
                                        .font(.system(size: 15, weight: .medium))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(Color(white: 0.12))
                                .foregroundColor(.white)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.05), lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(32)
                        .background(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(Color(white: 0.08)) // Solid dark gray
                                .shadow(color: Color.black.opacity(0.5), radius: 40, x: 0, y: 20)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(Color.white.opacity(0.05), lineWidth: 1)
                        )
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
                        .padding(.top, 32)

                        Spacer(minLength: 60)
                    }
                    .padding()
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: isSignUp)
        .sheet(isPresented: $showForgotPassword) {
            forgotPasswordSheet
        }
    }

    // MARK: - Components

    private func authTabButton(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.2)) { action() }
        }) {
            Text(title)
                .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                .foregroundColor(isSelected ? .white : Color(white: 0.5))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(isSelected ? Color(white: 0.2) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 10))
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
