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
    @State private var isGoogleSubmitting = false
    @State private var showForgotPassword = false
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
            
            AuthGlowView()

            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 5)

                        // Logo & Title
                        VStack(spacing: 16) {
                            AuthLogoView()
                                .shadow(color: Color(red: 1.0, green: 0.75, blue: 0.0).opacity(0.3), radius: 20)
                                .scaleEffect(isVisible ? 1 : 0.8)
                                .opacity(isVisible ? 1 : 0)

                            Text("Meeting Flow")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundColor(.white)
                                .offset(y: isVisible ? 0 : 10)
                                .opacity(isVisible ? 1 : 0)

                            Text("Elevate your workspace synchronization")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                                .offset(y: isVisible ? 0 : 10)
                                .opacity(isVisible ? 1 : 0)
                        }
                        .padding(.bottom, 12)
                        .animation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.1), value: isVisible)

                        // Auth Card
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
                        .scaleEffect(isVisible ? 1 : 0.95)
                        .opacity(isVisible ? 1 : 0)
                        .offset(y: isVisible ? 0 : 20)
                        .animation(.spring(response: 0.6, dampingFraction: 0.75).delay(0.2), value: isVisible)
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
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: isSignUp)
        .onAppear {
            isVisible = true
        }
        .sheet(isPresented: $showForgotPassword) {
            forgotPasswordSheet
        }
    }

    // MARK: - Animation Helpers

    struct AuthButtonStyle: ButtonStyle {
        var useScale: Bool = true
        @State private var isHovering = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.15)) {
                        isHovering = hovering
                    }
                }
                .scaleEffect(configuration.isPressed ? 0.98 : (isHovering ? 1.01 : 1.0))
                .brightness(isHovering ? 0.05 : 0)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
        }
    }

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
                            showForgotPassword = false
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
                // On macOS, this opens a browser. We should reset the loading state 
                // shortly after or keep it if we expect a quick return.
                // Usually better to reset after a delay or once the browser is opened.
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
