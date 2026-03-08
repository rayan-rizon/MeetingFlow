import SwiftUI

// MARK: - AuthFormCard

struct AuthFormCard: View {
    @ObservedObject var auth = SupabaseService.shared
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    @State private var isSignUp = false
    @State private var email = ""
    @State private var password = ""
    @State private var fullName = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var isSubmitting = false
    @State private var isGoogleSubmitting = false
    @State private var showForgotPassword = false

    var body: some View {
        VStack(spacing: 20) {
            // Tabs
            HStack(spacing: 0) {
                authTabButton("Sign In", isSelected: !isSignUp) { isSignUp = false }
                authTabButton("Sign Up", isSelected: isSignUp) { isSignUp = true }
            }
            .padding(4)
            .background(Color(white: 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.bottom, 4)

            // Form fields
            VStack(spacing: 16) {
                if isSignUp {
                    AuthTextField(placeholder: "Full Name", text: $fullName, icon: "person.fill")
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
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
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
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
                .padding(.vertical, 14)
                .background(Color(red: 1.0, green: 0.62, blue: 0.04))
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(AuthButtonStyle())
            .disabled(isSubmitting || isGoogleSubmitting)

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
                    if isGoogleSubmitting {
                        ProgressView().scaleEffect(0.8).tint(.white)
                    } else {
                        GoogleLogoView(size: 18)
                    }
                    
                    Text("Continue with Google")
                        .font(.system(size: 15, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color(white: 0.12))
                .foregroundColor(.white)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.05), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(AuthButtonStyle(useScale: true))
            .disabled(isSubmitting || isGoogleSubmitting)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(white: 0.08)) // Solid dark gray
                .shadow(color: Color.black.opacity(0.5), radius: 40, x: 0, y: 20)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.05), lineWidth: 1)
        )
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: isSignUp)
        .sheet(isPresented: $showForgotPassword) {
            forgotPasswordSheet
        }
    }

    // MARK: - Animation Helpers

    struct AuthButtonStyle: ButtonStyle {
        var useScale: Bool = true
        @State private var isHovering = false
        @Environment(\.accessibilityReduceMotion) var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .onHover { hovering in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                        isHovering = hovering
                    }
                }
                .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.98 : (isHovering ? 1.01 : 1.0)))
                .brightness(isHovering ? 0.05 : 0)
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
        }
    }

    private func authTabButton(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { action() }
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
        VStack(spacing: 24) {
            HStack {
                Text("Reset Password")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Button(action: { showForgotPassword = false }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Email Address")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                
                AuthTextField(placeholder: "name@company.com", text: $email, icon: "envelope.fill")
            }

            VStack(spacing: 12) {
                Button(action: {
                    Task {
                        do {
                            try await SupabaseService.shared.resetPassword(email: email)
                            successMessage = "Check your email for the reset link."
                            // Intentionally keeping the sheet open to show success
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }) {
                    Text("Send Reset Link")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color(red: 1.0, green: 0.62, blue: 0.04))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                Button("Cancel") {
                    showForgotPassword = false
                }
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .buttonStyle(.plain)
            }
        }
        .padding(32)
        .background(Color(white: 0.1))
        .frame(width: 400)
        .preferredColorScheme(.dark)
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
        isGoogleSubmitting = true
        errorMessage = nil

        Task {
            do {
                try await SupabaseService.shared.signInWithGoogle()
                try? await Task.sleep(nanoseconds: 2 * 1_000_000_000)
                await MainActor.run { isGoogleSubmitting = false }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isGoogleSubmitting = false
                }
            }
        }
    }
}
