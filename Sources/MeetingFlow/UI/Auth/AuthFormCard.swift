import SwiftUI

// MARK: - AuthFormCard

/// Email/password, Google and Apple sign-in card.
///
/// Visual language matches the marketing site and the in-app overlay: one flat
/// surface, a single hairline, amber reserved for the primary action and focus.
/// The previous version stacked three fills plus a gradient stroke and a 40pt
/// shadow on the card, another gradient plus a 12pt amber glow on the button,
/// and a third on every field — which is what made it read as heavy.
struct AuthFormCard: View {
    @ObservedObject var auth = SupabaseService.shared
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private enum Field { case fullName, email, password, confirm }

    /// When true the card's rows arrive one after another on first appearance.
    /// Off by default: the onboarding step supplies its own entrance.
    private let staggerEntrance: Bool
    /// Reports the current tab so a parent can retitle itself in step with it.
    private let onModeChange: ((Bool) -> Void)?

    @State private var isSignUp = false
    @State private var email = ""
    @State private var password = ""
    @State private var fullName = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var canContactSupport = false
    @State private var successMessage: String?
    @State private var isSubmitting = false
    @State private var submittingProvider: SupabaseService.OAuthProvider?
    @State private var showForgotPassword = false
    @State private var revealed = false
    @State private var shakeCount: CGFloat = 0
    @State private var cardSize: CGSize = .zero
    @State private var glowPoint: CGPoint?
    @State private var isSubmitHovered = false
    @Namespace private var tabNamespace
    @FocusState private var focus: Field?

    init(staggerEntrance: Bool = false, onModeChange: ((Bool) -> Void)? = nil) {
        self.staggerEntrance = staggerEntrance
        self.onModeChange = onModeChange
    }

    private var isBusy: Bool { isSubmitting || submittingProvider != nil }
    private var isRevealed: Bool { revealed || !staggerEntrance }

    var body: some View {
        VStack(spacing: 14) {
            modeTabs
                .reveal(isRevealed, index: 4, reduceMotion: reduceMotion)

            VStack(spacing: 14) {
                VStack(spacing: 9) {
                    if isSignUp {
                        AuthTextField(
                            placeholder: "Full name",
                            text: $fullName,
                            icon: "person",
                            contentType: .name
                        )
                        .focused($focus, equals: .fullName)
                        .transition(fieldTransition)
                    }

                    AuthTextField(
                        placeholder: "Email address",
                        text: $email,
                        icon: "envelope",
                        contentType: .username
                    )
                    .focused($focus, equals: .email)

                    AuthTextField(
                        placeholder: isSignUp ? "At least 8 characters" : "Password",
                        text: $password,
                        icon: "lock",
                        isSecure: true,
                        contentType: isSignUp ? .newPassword : .password
                    )
                    .focused($focus, equals: .password)

                    // Only once there is something to score — three empty segments
                    // under an untouched field is noise, not feedback.
                    if isSignUp && !password.isEmpty {
                        passwordStrengthBar
                            .transition(.opacity)
                    }

                    if isSignUp {
                        AuthTextField(
                            placeholder: "Confirm password",
                            text: $confirmPassword,
                            icon: "lock.shield",
                            isSecure: true,
                            contentType: .newPassword
                        )
                        .focused($focus, equals: .confirm)
                        .transition(fieldTransition)
                    }

                    if !isSignUp {
                        HStack {
                            Spacer()
                            Button("Forgot password?") { showForgotPassword = true }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.brandOrange)
                                .buttonStyle(.plain)
                        }
                        .transition(.opacity)
                    }
                }
                .modifier(ShakeEffect(travel: reduceMotion ? 0 : 6, animatableData: shakeCount))

                if let error = errorMessage {
                    feedbackRow(icon: "exclamationmark.circle.fill", text: error, tint: .statusDanger)
                    if canContactSupport, let url = URL(string: "https://meetingflow.app/contact") {
                        Link("Contact support", destination: url)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.brandOrange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.revealRise)
                    }
                }
                if let success = successMessage {
                    feedbackRow(icon: "checkmark.circle.fill", text: success, tint: .statusSuccess)
                }

                submitButton
            }
            .reveal(isRevealed, index: 5, reduceMotion: reduceMotion)

            VStack(spacing: 14) {
                dividerRow
                HStack(spacing: 9) {
                    googleButton
                    appleButton
                }
            }
            .reveal(isRevealed, index: 6, reduceMotion: reduceMotion)
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(hairline, lineWidth: 1)
        )
        // A highlight on the border that follows the pointer. Decorative, so
        // it eases toward the cursor on a critically damped spring and fades
        // out on leave.
        .overlay(pointerGlow)
        .shadow(color: Color.black.opacity(colorScheme == .light ? 0.10 : 0.35), radius: 24, y: 12)
        .reveal(isRevealed, index: 3, reduceMotion: reduceMotion)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { cardSize = $0 }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): glowPoint = point
            case .ended: glowPoint = nil
            }
        }
        // Return submits from any field — previously the form could only be
        // completed by clicking, which is unusual for a two-field login.
        .onSubmit(submit)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88), value: isSignUp)
        .animation(reduceMotion ? nil : OverlayMotion.surface(0.28), value: errorMessage)
        .animation(reduceMotion ? nil : OverlayMotion.surface(0.28), value: successMessage)
        .sheet(isPresented: $showForgotPassword) { forgotPasswordSheet }
        .onAppear { revealed = true }
    }

    private var fieldTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : AnyTransition.crossBlur.combined(with: .scale(scale: 0.96, anchor: .top))
    }

    @ViewBuilder
    private var pointerGlow: some View {
        if !reduceMotion, cardSize.width > 0 {
            let point = glowPoint ?? CGPoint(x: cardSize.width / 2, y: cardSize.height / 2)
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    RadialGradient(
                        colors: [Color.brandOrange.opacity(0.65), Color.brandOrange.opacity(0)],
                        center: UnitPoint(x: point.x / cardSize.width, y: point.y / cardSize.height),
                        startRadius: 0,
                        endRadius: 170
                    ),
                    lineWidth: 1
                )
                .opacity(glowPoint == nil ? 0 : 1)
                .animation(.spring(response: 0.35, dampingFraction: 1), value: glowPoint)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Pieces

    private var modeTabs: some View {
        HStack(spacing: 2) {
            tab("Sign in", selected: !isSignUp) { setMode(signUp: false) }
            tab("Sign up", selected: isSignUp) { setMode(signUp: true) }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(tabTrackFill)
        )
        // One indicator that slides between tabs rather than two fills that
        // cross-fade, so the selection reads as a single object moving.
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: isSignUp)
    }

    private func tab(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? primaryTextColor : secondaryTextColor)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selectedTabFill)
                            .shadow(color: .black.opacity(colorScheme == .light ? 0.08 : 0.25), radius: 2, y: 1)
                            .matchedGeometryEffect(id: "selectedTab", in: tabNamespace)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Length + character variety. A nudge, not a gate — the only hard rule is
    /// the 8-character minimum enforced in `submit()`.
    private var passwordStrengthBar: some View {
        let score = passwordScore
        let tint: Color = score <= 1 ? .statusDanger : (score == 2 ? .brandOrange : .statusSuccess)
        let label = password.count < 8 ? "Too short" : (score == 1 ? "Weak" : score == 2 ? "Good" : "Strong")

        return HStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(1...3, id: \.self) { step in
                    Capsule()
                        .fill(score >= step ? tint : Color.primary.opacity(0.12))
                        .frame(height: 2)
                }
            }
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 58, alignment: .trailing)
        }
        .animation(.easeOut(duration: 0.2), value: score)
    }

    private var passwordScore: Int {
        guard password.count >= 8 else { return 0 }
        var variety = 0
        if password.rangeOfCharacter(from: .lowercaseLetters) != nil { variety += 1 }
        if password.rangeOfCharacter(from: .uppercaseLetters) != nil { variety += 1 }
        if password.rangeOfCharacter(from: .decimalDigits) != nil { variety += 1 }
        if password.rangeOfCharacter(from: .punctuationCharacters.union(.symbols)) != nil { variety += 1 }
        if password.count >= 14 && variety >= 3 { return 3 }
        if password.count >= 10 && variety >= 2 { return 2 }
        return 1
    }

    private var submitButton: some View {
        Button(action: submit) {
            ZStack {
                Text(isSignUp ? "Create account" : "Sign in")
                    .font(.system(size: 14, weight: .semibold))
                    .opacity(isSubmitting ? 0 : 1)
                    .scaleEffect(isSubmitting ? 0.92 : 1)

                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .opacity(isSubmitting ? 1 : 0)
                    .scaleEffect(isSubmitting ? 1 : 0.8)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isSubmitting)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.brandOrange)
                    // Light from above and a touch of depth below, so the
                    // button reads as a surface rather than a flat swatch.
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.14), .clear, Color.black.opacity(0.10)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
                .brightness(isSubmitHovered && !isBusy ? 0.05 : 0)
            )
            // Inset hairline all the way round: bright on top, faintly dark
            // underneath. The old top-only edge faded out and left the sides
            // and bottom undefined against the glow.
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.40), Color.white.opacity(0.06), Color.black.opacity(0.18)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            // A short, tight shadow reads as a raised control. The old 12pt
            // 0.4-opacity amber blur read as a light source.
            .shadow(color: Color.brandOrange.opacity(isSubmitHovered && !isBusy ? 0.32 : 0.22), radius: 8, y: 3)
            .opacity(isBusy && !isSubmitting ? 0.6 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isSubmitHovered)
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isBusy)
        .keyboardShortcut(.defaultAction)
        .onHover { isSubmitHovered = $0 }
    }

    private var dividerRow: some View {
        HStack(spacing: 10) {
            Rectangle().fill(hairline).frame(height: 1)
            Text("or")
                .font(.system(size: 11))
                .foregroundStyle(secondaryTextColor)
                .fixedSize()
            Rectangle().fill(hairline).frame(height: 1)
        }
    }

    private var googleButton: some View {
        Button { signIn(with: .google) } label: {
            HStack(spacing: 8) {
                ZStack {
                    GoogleLogoView(size: 15)
                        .opacity(submittingProvider == .google ? 0 : 1)
                    ProgressView()
                        .controlSize(.small)
                        .opacity(submittingProvider == .google ? 1 : 0)
                }
                .frame(width: 16, height: 16)
                Text("Google")
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(primaryTextColor)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(secondaryButtonFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(hairline, lineWidth: 1)
            )
            .opacity(isBusy && submittingProvider != .google ? 0.6 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isBusy)
        .accessibilityLabel("Continue with Google")
    }

    private var appleButton: some View {
        Button { signIn(with: .apple) } label: {
            HStack(spacing: 8) {
                ZStack {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 16))
                        .accessibilityHidden(true)
                        .opacity(submittingProvider == .apple ? 0 : 1)
                    ProgressView()
                        .controlSize(.small)
                        .tint(colorScheme == .light ? .white : .black)
                        .opacity(submittingProvider == .apple ? 1 : 0)
                }
                .frame(width: 16, height: 16)
                Text("Apple")
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(colorScheme == .light ? Color.white : Color.black)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(colorScheme == .light ? Color.black : Color.white, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .opacity(isBusy && submittingProvider != .apple ? 0.6 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isBusy)
        .accessibilityLabel("Continue with Apple")
    }

    private func feedbackRow(icon: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon).font(.system(size: 12))
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint.opacity(0.95))
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(tint.opacity(0.22), lineWidth: 1)
        )
        .transition(.revealRise)
    }

    // MARK: - Style tokens

    /// Press feedback: a small scale-down on a critically damped spring, so
    /// release settles at full size without wobbling.
    struct PressableButtonStyle: ButtonStyle {
        @Environment(\.accessibilityReduceMotion) var reduceMotion
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : 1))
                .animation(OverlayMotion.press, value: configuration.isPressed)
        }
    }

    /// Horizontal shake for a rejected submit. Driven by an animatable
    /// counter: each whole step is one full shake, ending back at rest.
    struct ShakeEffect: GeometryEffect {
        var travel: CGFloat
        var animatableData: CGFloat

        func effectValue(size: CGSize) -> ProjectionTransform {
            ProjectionTransform(
                CGAffineTransform(translationX: travel * sin(animatableData * .pi * 3), y: 0)
            )
        }
    }

    private var cardFill: Color {
        colorScheme == .light ? Color.white.opacity(0.92) : Color(white: 0.08)
    }

    private var hairline: Color {
        colorScheme == .light ? Color.black.opacity(0.10) : Color.white.opacity(0.10)
    }

    private var primaryTextColor: Color {
        colorScheme == .light ? Color.black.opacity(0.90) : Color.white.opacity(0.94)
    }

    private var secondaryTextColor: Color {
        colorScheme == .light ? Color.black.opacity(0.50) : Color.white.opacity(0.45)
    }

    private var tabTrackFill: Color {
        colorScheme == .light ? Color.black.opacity(0.05) : Color.white.opacity(0.05)
    }

    private var selectedTabFill: Color {
        colorScheme == .light ? Color.white : Color.white.opacity(0.13)
    }

    private var secondaryButtonFill: Color {
        colorScheme == .light ? Color.white.opacity(0.80) : Color.white.opacity(0.05)
    }

    // MARK: - Forgot password

    private var forgotPasswordSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Reset password")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(primaryTextColor)
                Text("We'll email a secure reset link to your address.")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryTextColor)
            }

            AuthTextField(
                placeholder: "name@company.com",
                text: $email,
                icon: "envelope",
                contentType: .username
            )

            HStack(spacing: 8) {
                Button("Cancel") { showForgotPassword = false }
                    .font(.system(size: 13))
                    .foregroundStyle(secondaryTextColor)
                    .buttonStyle(.plain)

                Spacer()

                Button {
                    Task {
                        do {
                            try await SupabaseService.shared.resetPassword(email: email)
                            await MainActor.run {
                                successMessage = "Check your email for the reset link."
                                showForgotPassword = false
                            }
                        } catch {
                            await MainActor.run { presentError(error) }
                        }
                    }
                } label: {
                    Text("Send link")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.brandOrange)
                        )
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(email.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 360)
        .background(colorScheme == .light ? Color.white : Color(white: 0.09))
    }

    // MARK: - Actions

    private func setMode(signUp: Bool) {
        guard isSignUp != signUp else { return }
        isSignUp = signUp
        onModeChange?(signUp)
        errorMessage = nil
        canContactSupport = false
        successMessage = nil
        focus = signUp ? .fullName : .email
    }

    private func submit() {
        guard !isBusy else { return }
        errorMessage = nil
        canContactSupport = false
        successMessage = nil

        guard !email.isEmpty, !password.isEmpty else {
            errorMessage = "Please fill in all fields."
            rejectSubmit()
            return
        }

        if isSignUp {
            guard !fullName.isEmpty else {
                errorMessage = "Please enter your full name."
                rejectSubmit()
                return
            }
            guard password.count >= 8 else {
                errorMessage = "Password must be at least 8 characters."
                rejectSubmit()
                return
            }
            guard password == confirmPassword else {
                errorMessage = "Passwords do not match."
                rejectSubmit()
                return
            }
        }

        isSubmitting = true

        Task {
            do {
                if isSignUp {
                    _ = try await SupabaseService.shared.signUp(
                        email: email, password: password, fullName: fullName
                    )
                    await MainActor.run {
                        successMessage = "Account created. Check your email to confirm."
                        isSubmitting = false
                    }
                } else {
                    _ = try await SupabaseService.shared.signIn(email: email, password: password)
                    await MainActor.run { isSubmitting = false }
                }
            } catch {
                await MainActor.run {
                    presentError(error)
                    isSubmitting = false
                }
            }
        }
    }

    private func signIn(with provider: SupabaseService.OAuthProvider) {
        guard !isBusy else { return }
        submittingProvider = provider
        errorMessage = nil
        canContactSupport = false
        successMessage = nil

        Task {
            defer { submittingProvider = nil }
            do {
                switch provider {
                case .google: try await auth.signInWithGoogle()
                case .apple: try await auth.signInWithApple()
                }
            } catch {
                presentError(error)
            }
        }
    }

    private func rejectSubmit() {
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: 0.38)) { shakeCount += 1 }
    }

    private func presentError(_ error: Error) {
        // A shake says "what you entered is wrong". Only the server rejecting
        // the credentials earns one; an outage or a dropped connection is not
        // the user's mistake and just shows its message.
        if SupabaseService.isDefinitiveAuthRejection(error) { rejectSubmit() }
        errorMessage = ErrorPresentation.message(for: error, fallback: "Couldn't complete sign-in. Try again.")
        canContactSupport = ErrorPresentation.shouldContactSupport(for: error)
    }
}
