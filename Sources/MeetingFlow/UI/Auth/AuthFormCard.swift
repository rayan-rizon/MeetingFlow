import SwiftUI

// MARK: - AuthFormCard

struct AuthFormCard: View {
    @ObservedObject var auth = SupabaseService.shared
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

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
            // ── Tabs ─────────────────────────────────────────────────
            HStack(spacing: 0) {
                authTabButton("Sign In", isSelected: !isSignUp, icon: "person.fill") { isSignUp = false }
                authTabButton("Sign Up", isSelected: isSignUp, icon: "person.badge.plus.fill") { isSignUp = true }
            }
            .frame(height: 52)
            .padding(5)
            .background(tabContainerFill)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.primary.opacity(colorScheme == .light ? 0.10 : 0.08), lineWidth: 1)
            )
            .padding(.bottom, 2)

            // ── Form Fields ──────────────────────────────────────────
            VStack(spacing: 14) {
                if isSignUp {
                    AuthTextField(placeholder: "Full Name", text: $fullName, icon: "person.fill")
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }

                AuthTextField(placeholder: "Email Address", text: $email, icon: "envelope.fill")

                VStack(alignment: .trailing, spacing: 10) {
                    AuthTextField(placeholder: "Password", text: $password, icon: "lock.fill", isSecure: true)

                    if !isSignUp {
                        Button("Forgot password?") {
                            showForgotPassword = true
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.brandOrange)
                        .buttonStyle(.plain)
                    }
                }

                if isSignUp {
                    AuthTextField(placeholder: "Confirm Password", text: $confirmPassword, icon: "lock.shield.fill", isSecure: true)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }

            // ── Feedback Messages ────────────────────────────────────
            if let error = errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 13))
                    Text(error)
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundColor(.red.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.red.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            if let success = successMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                    Text(success)
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundColor(.green.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.green.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            // ── Primary Submit Button ────────────────────────────────
            Button(action: submit) {
                HStack(spacing: 10) {
                    if isSubmitting {
                        ProgressView().scaleEffect(0.8).tint(.black)
                    } else {
                        Image(systemName: isSignUp ? "person.badge.plus.fill" : "arrow.right.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    Text(isSignUp ? "Create Account" : "Sign In")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    LinearGradient(
                        colors: [Color.brandOrange, Color.brandOrange.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(color: Color.brandOrange.opacity(0.4), radius: 12, x: 0, y: 6)
            }
            .buttonStyle(AuthButtonStyle())
            .disabled(isSubmitting || isGoogleSubmitting)

            // ── Divider ──────────────────────────────────────────────
            HStack(spacing: 12) {
                Rectangle().fill(Color.primary.opacity(colorScheme == .light ? 0.12 : 0.08)).frame(height: 1)
                Text("or")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(secondaryTextColor)
                    .fixedSize()
                Rectangle().fill(Color.primary.opacity(colorScheme == .light ? 0.12 : 0.08)).frame(height: 1)
            }

            // ── Google OAuth ─────────────────────────────────────────
            Button(action: signInWithGoogle) {
                HStack(spacing: 10) {
                    if isGoogleSubmitting {
                        ProgressView().scaleEffect(0.8).tint(.white)
                    } else {
                        GoogleLogoView(size: 17)
                    }
                    Text("Continue with Google")
                        .font(.system(size: 15, weight: .medium))
                }
                .foregroundStyle(primaryTextColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(secondaryButtonFill)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.primary.opacity(colorScheme == .light ? 0.10 : 0.10), lineWidth: 1)
                )
            }
            .buttonStyle(AuthButtonStyle())
            .disabled(isSubmitting || isGoogleSubmitting)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(colorScheme == .light ? Color.white.opacity(0.68) : Color.black.opacity(0.34))
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .light ? 0.42 : 0.12),
                                Color.clear,
                                Color.brandOrange.opacity(colorScheme == .light ? 0.08 : 0.04)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .light ? 0.82 : 0.18),
                            Color.primary.opacity(colorScheme == .light ? 0.10 : 0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .light ? 0.16 : 0.45), radius: 40, x: 0, y: 20)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: isSignUp)
        .sheet(isPresented: $showForgotPassword) {
            forgotPasswordSheet
        }
    }

    // MARK: - Animation Helpers

    struct AuthButtonStyle: ButtonStyle {
        @State private var isHovering = false
        @Environment(\.accessibilityReduceMotion) var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .onHover { hovering in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                        isHovering = hovering
                    }
                }
                .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.97 : (isHovering ? 1.01 : 1.0)))
                .brightness(isHovering ? 0.04 : 0)
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.65), value: configuration.isPressed)
        }
    }

    private func authTabButton(_ title: String, isSelected: Bool, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: {
            guard !isSelected else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) { action() }
        }) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? selectedTabTextColor : secondaryTextColor)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? selectedTabTextColor : secondaryTextColor)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(
                Group {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(selectedTabFill)
                            .shadow(
                                color: Color.black.opacity(colorScheme == .light ? 0.06 : 0.18),
                                radius: 10,
                                x: 0,
                                y: 4
                            )
                    } else {
                        Color.clear
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, minHeight: 42)
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var forgotPasswordSheet: some View {
        VStack(spacing: 24) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reset Password")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(primaryTextColor)
                    Text("We'll email you a secure reset link.")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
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
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 14))
                        Text("Send Reset Link")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.brandOrange)
                    .clipShape(Capsule())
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
        .padding(34)
        .background(colorScheme == .light ? Color.white.opacity(0.80) : Color(white: 0.07))
        .frame(width: 424)
    }

    private var primaryTextColor: Color {
        colorScheme == .light ? Color.black.opacity(0.88) : Color.white.opacity(0.94)
    }

    private var secondaryTextColor: Color {
        colorScheme == .light ? Color.black.opacity(0.58) : Color.white.opacity(0.52)
    }

    private var selectedTabTextColor: Color {
        colorScheme == .light ? Color.black.opacity(0.88) : Color.white.opacity(0.96)
    }

    private var tabContainerFill: Color {
        colorScheme == .light ? Color.white.opacity(0.68) : Color.white.opacity(0.08)
    }

    private var selectedTabFill: Color {
        colorScheme == .light ? Color.white.opacity(0.94) : Color.white.opacity(0.16)
    }

    private var secondaryButtonFill: Color {
        colorScheme == .light ? Color.white.opacity(0.78) : Color.white.opacity(0.08)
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
