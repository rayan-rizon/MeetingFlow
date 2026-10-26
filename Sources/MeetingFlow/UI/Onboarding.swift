import AVFoundation
import CoreGraphics
import SwiftUI

/// Keeps the authentication hand-off deterministic when a session is restored
/// before onboarding reaches the account step, or when sign-in completes while
/// that step is visible.
enum OnboardingFlowPolicy {
    static func shouldAdvancePastAuth(
        from step: OnboardingView.Step,
        isAuthenticated: Bool
    ) -> Bool {
        step == .auth && isAuthenticated
    }
}

// MARK: - OnboardingView

struct OnboardingView: View {

    static let windowContentSize = NSSize(width: 500, height: 600)
    /// Smallest size at which a step's content and the Continue bar both fit.
    static let minimumContentSize = NSSize(width: 480, height: 560)

    enum Step: Int, CaseIterable {
        case permissions, auth, personalize, hotkey, preview, done
    }

    /// How long the signed-in confirmation stays up before setup moves on.
    static let signedInHold: Duration = .milliseconds(1500)

    @State private var step: Step = .permissions
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    /// Observed so a sign-in that completes on the account step re-renders this
    /// view. Reading `SupabaseService.shared.isAuthenticated` without observing
    /// it left `onChange` below dead: nothing invalidated the body, so the
    /// account form stayed on screen after a successful sign-in.
    @ObservedObject private var auth = SupabaseService.shared

    @State private var permissions: OnboardingPermissions

    /// Reports each step the flow lands on. Lets a test observe navigation
    /// without reading private state.
    private let onStepChange: ((Step) -> Void)?

    init(
        permissions: OnboardingPermissions = OnboardingPermissions(),
        initialStep: Step = .permissions,
        onStepChange: ((Step) -> Void)? = nil
    ) {
        _permissions = State(initialValue: permissions)
        _step = State(initialValue: initialStep)
        self.onStepChange = onStepChange
    }

    // AppStorage bindings for tailored settings
    @AppStorage("onboardingOutputLanguage") private var outputLanguage: String = "English"
    @AppStorage("onboardingMeetingAudioLanguage") private var meetingAudioLanguage: String = "English"
    @AppStorage("onboardingTargetRole") private var targetRole: String = ""
    @AppStorage("onboardingYearsOfExperience") private var yearsOfExperience: String = ""
    @AppStorage("onboardingCustomRole") private var customRole: String = ""

    var body: some View {
        ZStack {
            // ─── Background ───────────────────────────────────────────
            // Warm near-black, matching the marketing site's --surface-base
            // (#07070a). Keeps the onboarding surface aligned with the auth gate.
            Color(red: 0x07 / 255, green: 0x07 / 255, blue: 0x0A / 255)
                .ignoresSafeArea()

            LiquidBackground(style: .onboarding)
            DotGridOverlay(spacing: 26, dotSize: 1.0, opacity: 0.05)

            // ─── Layout ───────────────────────────────────────────────
            VStack(spacing: 0) {

                // Step dots
                stepDots
                    .padding(.top, 30)

                // Replace pages atomically. Animating the identity replacement
                // inside a ScrollView overlaps pages of different heights and
                // briefly fades out both the content and navigation labels.
                ScrollView(.vertical) {
                    stepView(for: step)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 440)
                        .id(step.rawValue)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Nav buttons
                ZStack {
                    Color.black.opacity(0.15)
                        .background(.ultraThinMaterial.opacity(0.5))
                        .overlay(
                            Rectangle()
                                .fill(Color.white.opacity(0.08))
                                .frame(height: 1),
                            alignment: .top
                        )

                    navBar
                        .padding(.horizontal, 36)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 60)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            permissions.refresh()
            advancePastAuthIfNeeded(after: .zero)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.didBecomeActive()
        }
        .alert("Restart to apply screen recording access?", isPresented: $permissions.showRestartGuidance) {
            Button("I've enabled access — Restart") {
                Task { await permissions.restart() }
            }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text("If you enabled Meeting Flow in System Settings, restart the app to apply access. Your setup choices are saved. If you haven't enabled it yet, choose Not yet, then click Open Settings.")
        }
        .onChange(of: step) { _, newStep in
            onStepChange?(newStep)
            guard newStep == .auth else { return }
            // A persisted session can already be valid when the user reaches
            // this screen. Do not leave the account form visible in that case.
            advancePastAuthIfNeeded(after: .zero)
        }
        .onChange(of: auth.isAuthenticated) { _, isAuthenticated in
            guard isAuthenticated else { return }
            // Signed in on this screen: let the confirmation play, then move on.
            advancePastAuthIfNeeded(after: Self.signedInHold)
        }
    }

    // ─── Logic ────────────────────────────────────────────────────────

    private func advancePastAuthIfNeeded(after delay: Duration) {
        guard OnboardingFlowPolicy.shouldAdvancePastAuth(
            from: step,
            isAuthenticated: auth.isAuthenticated
        ) else { return }

        // Always defer: the mutation must wait for the publisher/view update to
        // finish. The guards re-check after the wait, so a user who continues
        // manually (or signs out) in the meantime is not skipped past a step.
        Task { @MainActor in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard OnboardingFlowPolicy.shouldAdvancePastAuth(
                from: step,
                isAuthenticated: auth.isAuthenticated
            ) else { return }
            advance()
        }
    }

    // ─── Step Dots ────────────────────────────────────────────────────

    private var stepDots: some View {
        HStack(spacing: 8) {
            ForEach(Step.allCases.filter { $0 != .done }, id: \.rawValue) { s in
                Capsule()
                    .fill(s.rawValue <= step.rawValue ? Color.brandOrange : Color.white.opacity(0.18))
                    .frame(width: s == step ? 24 : 8, height: 5)
                    .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: step)
            }
        }
    }

    // ─── Step Views ────────────────────────────────────────────────────

    @ViewBuilder
    private func stepView(for s: Step) -> some View {
        switch s {
        case .permissions:
            PermissionsStep(permissions: permissions)
        case .auth:
            AuthStep()
        case .personalize:
            PersonalizeStep(
                outputLang: $outputLanguage,
                meetingAudioLang: $meetingAudioLanguage,
                role: $targetRole,
                experience: $yearsOfExperience,
                customRole: $customRole
            )
        case .hotkey:     HotkeyStep()
        case .preview:    PreviewStep()
        case .done:       DoneStep()
        }
    }

    // ─── Navigation Bar ────────────────────────────────────────────────

    private var navBar: some View {
        HStack {
            if step != .permissions && step != .done {
                Button { goBack() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .foregroundStyle(.white.opacity(0.45))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // Say why Continue is unavailable instead of leaving a dim button.
            if let blockedReason {
                Text(blockedReason)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.trailing, 6)
                    .transition(.opacity)
            }

            Button { primaryAction() } label: {
                HStack(spacing: 6) {
                    Text(primaryLabel)
                        .font(.system(size: 14, weight: .semibold))
                    if step != .done {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 12, weight: .bold))
                    }
                }
                .foregroundStyle(canProceed ? .white : .white.opacity(0.3))
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(
                    ZStack {
                        Capsule().fill(canProceed ? Color.brandOrange : Color.white.opacity(0.1))
                        // Light from above and a touch of depth below.
                        if canProceed {
                            Capsule().fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.16), .clear, Color.black.opacity(0.10)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        }
                    }
                )
                // Inset hairline, bright on top and faintly dark underneath,
                // so the edge stays crisp against the dark card.
                .overlay(
                    Capsule().strokeBorder(
                        LinearGradient(
                            colors: canProceed
                                ? [Color.white.opacity(0.42), Color.white.opacity(0.06), Color.black.opacity(0.18)]
                                : [Color.white.opacity(0.10), Color.white.opacity(0.03)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                )
                .shadow(color: canProceed ? Color.brandOrange.opacity(0.28) : .clear, radius: 8, x: 0, y: 3)
                .scaleEffect(reduceMotion ? 1.0 : (canProceed ? 1.0 : 0.98))
            }
            .buttonStyle(.plain)
            .disabled(!canProceed)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: canProceed)
        }
    }

    // ─── Actions ──────────────────────────────────────────────────────

    private var primaryLabel: String {
        switch step {
        // The button draws its own arrow icon; no arrow in the text.
        case .permissions: return (permissions.micGranted && permissions.screenGranted) ? "Continue" : "Continue anyway"
        case .auth:        return "Continue"
        case .personalize: return "Continue"
        case .hotkey:      return "Continue"
        case .preview:     return "Finish Setup"
        case .done:        return "Start Using"
        }
    }

    private var canProceed: Bool {
        switch step {
        case .permissions: return !permissions.isBusy
        case .auth:        return true // Allow skipping auth — enforce at first "Start Meeting" click
        case .personalize:
            let isRoleSelected = !targetRole.isEmpty
            let isExperienceSelected = !yearsOfExperience.isEmpty
            if targetRole == "Other" {
                return !customRole.isEmpty && isExperienceSelected
            }
            return isRoleSelected && isExperienceSelected
        default:           return true
        }
    }

    private var blockedReason: String? {
        guard step == .personalize, !canProceed else { return nil }
        if targetRole.isEmpty { return "Pick a role to continue" }
        if targetRole == "Other" && customRole.isEmpty { return "Type your role to continue" }
        return "Pick your experience to continue"
    }

    private func advance() {
        step = Step(rawValue: step.rawValue + 1) ?? .done
    }

    private func goBack() {
        step = Step(rawValue: step.rawValue - 1) ?? .permissions
    }

    private func primaryAction() {
        switch step {
        case .auth:
            UserDefaults.standard.set(
                !SupabaseService.shared.isAuthenticated,
                forKey: "onboardingAuthSkipped"
            )
            advance()
        case .permissions, .personalize, .hotkey, .preview:
            advance()
        case .done:
            // Apply locally FIRST so the profile is correct even if the network
            // call below fails — the local profile is what drives the prompts.
            applyOnboardingToActiveProfile()
            syncOnboardingPreferences()
            clearSensitiveOnboardingMirrors()
            UserDefaults.standard.set(true, forKey: "onboardingComplete")
            // Auto-show the control bar so user sees "Start Meeting" immediately
            NotificationCenter.default.post(name: .showTranscript, object: nil)
            NSApp.keyWindow?.close()
        }
    }

    /// Writes the personalize answers into the profile the assistant actually
    /// reads.
    ///
    /// Previously these lived only in `onboarding*` UserDefaults keys and in
    /// Supabase user metadata, neither of which is consulted when building a
    /// prompt — so picking "Product Manager · 8-12 years" during onboarding
    /// left the assistant still answering as a mid-level software engineer.
    private func applyOnboardingToActiveProfile() {
        var profile = ProfileManager.shared.activeProfile

        let resolvedRole = (targetRole == "Other" ? customRole : targetRole)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !resolvedRole.isEmpty {
            profile.role = resolvedRole
        }

        let resolvedExperience = yearsOfExperience
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !resolvedExperience.isEmpty {
            profile.experienceLevel = resolvedExperience
        }

        profile.interviewLanguage = Self.languageCode(for: outputLanguage)

        ProfileManager.shared.saveProfile(profile)
        AppLogger.app.debug("Onboarding applied to active profile: \(profile.role, privacy: .public)")
    }

    private func clearSensitiveOnboardingMirrors() {
        targetRole = ""
        customRole = ""
        yearsOfExperience = ""
    }

    /// Maps the onboarding's display names to the ISO codes `UserProfile`
    /// stores (and WhisperKit selects its model variant from).
    private static func languageCode(for displayName: String) -> String {
        switch displayName {
        case "Spanish":    return "es"
        case "French":     return "fr"
        case "German":     return "de"
        case "Japanese":   return "ja"
        case "Chinese":    return "zh"
        case "Hindi":      return "hi"
        case "Portuguese": return "pt"
        default:           return "en"
        }
    }

    private func syncOnboardingPreferences() {
        Task {
            do {
                let metadata: [String: Any] = [
                    "targetRole": targetRole,
                    "experience": yearsOfExperience,
                    "outputLang": outputLanguage,
                    "meetingLang": meetingAudioLanguage
                ]
                _ = try await SupabaseService.shared.updateUserMetadata(metadata: metadata)
                AppLogger.app.debug("Onboarding preferences synced")
            } catch {
                AppLogger.logError(error, context: "Onboarding.syncPreferences", logger: AppLogger.app)
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────
// MARK: - Step Subviews
// ─────────────────────────────────────────────────────────────────────

// MARK: Permissions Step

private struct PermissionsStep: View {
    let permissions: OnboardingPermissions

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 52, height: 52)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))

            VStack(spacing: 8) {
                Text("Permissions required")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(.white)
                Text("Allow audio access so Meeting Flow can hear both sides of your call.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                PermissionRow(
                    icon: "display",
                    title: "Screen & system audio",
                    subtitle: permissions.screenGranted
                        ? "Access is enabled."
                        : permissions.screenWasRequested
                            ? "Open Settings and enable Meeting Flow under Screen & System Audio Recording."
                            : "Allows Meeting Flow to hear the other speaker. macOS calls this screen recording.",
                    isGranted: permissions.screenGranted,
                    isChecking: permissions.isCheckingScreen,
                    actionTitle: permissions.screenWasRequested ? "Open Settings" : "Grant Access",
                    isDisabled: permissions.isBusy
                ) {
                    permissions.requestScreen()
                }

                PermissionRow(
                    icon: "mic.fill",
                    title: "Microphone",
                    subtitle: permissions.micGranted
                        ? "Access is enabled."
                        : permissions.microphoneStatus == .restricted
                            ? "Microphone access is restricted on this Mac. Check Screen Time or ask your device administrator."
                            : permissions.microphoneNeedsSettings
                                ? "Access is off. Open Settings → Privacy & Security → Microphone and enable Meeting Flow."
                                : "Allows Meeting Flow to hear your voice.",
                    isGranted: permissions.micGranted,
                    isChecking: permissions.isCheckingMic,
                    actionTitle: permissions.microphoneNeedsSettings ? "Open Settings" : "Grant Access",
                    isDisabled: permissions.isBusy
                ) {
                    Task { await permissions.requestMicrophone() }
                }
            }

            Text(permissions.recoveryMessage ?? "You can finish setup now and enable access later. No call audio is captured during setup.")
                .font(.system(size: 11))
                .foregroundStyle(permissions.recoveryMessage == nil ? .white.opacity(0.5) : .orange)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 14)
        // Permission results replace copy and controls without animating layout.
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}

private struct PermissionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let isGranted: Bool
    let isChecking: Bool
    let actionTitle: String
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(isGranted ? Color.statusSuccess.opacity(0.1) : Color.white.opacity(0.05))
                    .frame(width: 40, height: 40)
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundStyle(isGranted ? .statusSuccess : .white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    // Without this the subtitle truncates to "Allow Meeting
                    // Flow to acc…" instead of wrapping to a second line.
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isGranted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.statusSuccess)
                    .frame(width: 128)
            } else {
                Button {
                    action()
                } label: {
                    Text(isChecking ? "Checking…" : actionTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 96)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(isHovering ? .white.opacity(0.12) : .white.opacity(0.06))
                                .overlay(
                                    Capsule()
                                        .stroke(.white.opacity(0.15), lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .onHover { isHovering = $0 }
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(.white.opacity(0.04))
                .shadow(color: .black.opacity(0.2), radius: 10, x: 0, y: 5)
        )

    }
}

// MARK: Auth Step

private struct AuthStep: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObservedObject var auth = SupabaseService.shared

    @State private var appear = false
    /// A restored session advances straight past this step, so only a sign-in
    /// that happens here earns the confirmation.
    @State private var enteredSignedIn = SupabaseService.shared.isAuthenticated

    private var showsConfirmation: Bool { auth.isAuthenticated && !enteredSignedIn }

    var body: some View {
        ZStack {
            form
                .opacity(showsConfirmation ? 0 : 1)
                .scaleEffect(showsConfirmation && !reduceMotion ? 0.98 : 1)
                .blur(radius: showsConfirmation && !reduceMotion ? 4 : 0)
                .allowsHitTesting(!showsConfirmation)
                .accessibilityHidden(showsConfirmation)
                // The form leaves faster than the confirmation arrives.
                .animation(reduceMotion ? .easeOut(duration: 0.12) : OverlayMotion.surface(0.2), value: showsConfirmation)

            if showsConfirmation {
                SignedInConfirmation(
                    user: auth.currentUser,
                    footnote: .init(icon: "arrow.right.circle", text: "Continuing setup…"),
                    primary: .white.opacity(0.95),
                    secondary: .white.opacity(0.55),
                    reduceMotion: reduceMotion
                )
                .padding(.horizontal, 48)
            }
        }
    }

    private var form: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 32) {
                VStack(spacing: 12) {
                    Text("Account Access")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .scaleEffect(appear ? 1 : 0.95)
                        .opacity(appear ? 1 : 0)

                    Text("Sign in or create an account to sync your preferences.")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .opacity(appear ? 1 : 0)
                }
                .padding(.top, 10)
                
                AuthFormCard()
                    .offset(y: appear ? 0 : 20)
                    .opacity(appear ? 1 : 0)

                if !auth.isAuthenticated {
                    Text("You can skip this step and sign in later")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.4))
                        .opacity(appear ? 1 : 0)
                        .padding(.bottom, 20)
                }
            }
            .padding(.horizontal, 48)
        }
        .onAppear {
            if !reduceMotion {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
                    appear = true
                }
            } else {
                appear = true
            }
        }
    }
}

// MARK: Personalize Step

private struct PersonalizeStep: View {
    @Binding var outputLang: String
    @Binding var meetingAudioLang: String
    @Binding var role: String
    @Binding var experience: String
    @Binding var customRole: String

    @FocusState private var isFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let outputLangs = ["English", "Spanish", "French", "German", "Japanese", "Chinese", "Hindi", "Portuguese"]
    private let meetingLangs = ["Auto-detect", "English", "Spanish", "French", "German", "Japanese", "Chinese"]
    private let roles = [
        "Software Engineer", "Product Manager", "Data Scientist", "Data Analyst",
        "Product Designer", "UX Designer", "Business Analyst", "Consultant",
        "Finance / Investment Banking", "Marketing Manager", "Sales / Account Executive",
        "Engineering Manager", "Product Leader", "Digital Marketer", "Other"
    ]
    private let experiences = [
        "0-1 years", "1-3 years", "3-5 years", "5-8 years", "8-12 years", "12+ years"
    ]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 5) {
                Text("Personalize Your Assistant")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("A few details help tailor your meeting guidance.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.58))
            }
            .multilineTextAlignment(.center)
            .padding(.bottom, 24)

            ScrollViewReader { proxy in
                // Indicators on and a faded lower edge: the role list and the
                // experience row run below the footer, and nothing said so.
                ScrollView(showsIndicators: true) {
                    VStack(alignment: .center, spacing: 22) {
                        VStack(alignment: .center, spacing: 10) {
                            sectionHeading("Languages", detail: "Choose how you speak and read responses.")
                            HStack(alignment: .top, spacing: 8) {
                                DropdownField(
                                    title: "Assistant replies",
                                    selection: $outputLang,
                                    options: outputLangs,
                                    icon: "bubble.left.fill"
                                )
                                .frame(maxWidth: .infinity, alignment: .leading)
                                DropdownField(
                                    title: "Meeting audio",
                                    selection: $meetingAudioLang,
                                    options: meetingLangs,
                                    icon: "ear.and.waveform"
                                )
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }

                        VStack(alignment: .center, spacing: 10) {
                            sectionHeading("Your role", detail: "Pick the closest match; you can change it later.")
                            FlowLayout(spacing: 7, alignment: .center) {
                                ForEach(roles, id: \.self) { option in
                                    PillButton(title: option, isSelected: role == option) {
                                        role = option
                                        if option != "Other" { customRole = "" }
                                        DispatchQueue.main.async {
                                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                                                proxy.scrollTo(option == "Other" ? "custom-role" : "experience", anchor: .center)
                                            }
                                        }
                                    }
                                }
                            }

                            if role == "Other" {
                                TextField("Enter your role", text: $customRole)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 14))
                                    .foregroundStyle(.white)
                                    .tint(.brandOrange)
                                    .padding(.horizontal, 14)
                                    .frame(height: 44)
                                    .background(fieldBackground)
                                    .focused($isFieldFocused)
                                    .accessibilityLabel("Custom target role")
                                    .id("custom-role")
                            }
                        }

                        VStack(alignment: .center, spacing: 10) {
                            sectionHeading("Experience", detail: "Select your years in this role.")
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                                ForEach(experiences, id: \.self) { option in
                                    PillButton(title: option, isSelected: experience == option) {
                                        experience = option
                                    }
                                }
                            }
                        }
                        .id("experience")
                    }
                    .padding(18)
                    .background(
                        RoundedRectangle(cornerRadius: 18)
                            .fill(.white.opacity(0.045))
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.09)))
                    )
                    .padding(.bottom, 24)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.9),
                            .init(color: .black.opacity(0.15), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
        }
        .padding(.horizontal, 34)
        .onChange(of: role) { _, newRole in
            isFieldFocused = newRole == "Other"
        }
    }

    private func sectionHeading(_ title: String, detail: String) -> some View {
        VStack(alignment: .center, spacing: 3) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.52))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(.white.opacity(0.055))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.14)))
    }
}

private struct DropdownField: View {
    let title: String
    @Binding var selection: String
    let options: [String]
    let icon: String

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        VStack(alignment: .center, spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .frame(maxWidth: .infinity)

            Menu {
                ForEach(options, id: \.self) { opt in
                    Button(opt) {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) {
                            selection = opt
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(isHovering ? 0.7 : 0.45))
                    Text(selection.isEmpty ? "Select language..." : selection)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(isHovering ? 1 : 0.9))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white.opacity(isHovering ? 0.6 : 0.3))
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(title): \(selection)")
            .onHover { isHovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovering)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: Details Step (Role & Experience)


private struct PillButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1 : 0.85))
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.brandOrange : (isHovering ? Color.white.opacity(0.1) : Color.white.opacity(0.05)))
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? Color.clear : Color.white.opacity(0.15), lineWidth: 1)
                        )
                )
                .scaleEffect(reduceMotion ? 1.0 : (isHovering ? 1.03 : 1.0))
                .padding(2) // Give room for scale effect to prevent cutting
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: isSelected)
        .animation(reduceMotion ? nil : OverlayMotion.hover, value: isHovering)
    }
}

// MARK: Hotkey Step

private struct HotkeyStep: View {
    @State private var appear = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            
            // Keycaps
            HStack(spacing: 24) {
                KeyCapView(label: "⌥", wide: false)
                
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white.opacity(0.2))
                
                KeyCapView(label: "Space", wide: true)
            }
            .scaleEffect(appear || reduceMotion ? 1 : 0.8)
            .opacity(appear || reduceMotion ? 1 : 0)
            .padding(.bottom, 60)

            VStack(spacing: 20) {
                Text("Toggle the Overlay")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                
                Text("Press ⌥Space anywhere — over Zoom, Google Meet, Teams, or any other app.")
                    .font(.system(size: 17))
                    .foregroundStyle(.white.opacity(0.5))
                    .multilineTextAlignment(.center)
                    .lineSpacing(6)
                    .padding(.horizontal, 40)
            }
            .offset(y: appear || reduceMotion ? 0 : 20)
            .opacity(appear || reduceMotion ? 1 : 0)
            .padding(.bottom, 60)

            // Mini tips
            // Icons share one fixed-width column so the two rows line up; the
            // second tip used to repeat ⌘ as both its icon and its first word.
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 24)
                    Text("Hidden from screen shares while Stealth Mode is on")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.6))
                }

                HStack(spacing: 14) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 24)
                    Text("Press ⌘, to open Settings anytime")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.6))
                }

                HStack(spacing: 14) {
                    Image(systemName: "keyboard.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 24)
                    Text("\(MeetingShortcut.startStopLabel) starts a meeting · \(MeetingShortcut.cheatSheetLabel) shows every shortcut")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .opacity(appear || reduceMotion ? 1 : 0)
            .offset(y: appear || reduceMotion ? 0 : 10)
            
            Spacer()
        }
        .padding(.horizontal, 48)
        .onAppear {
            if !reduceMotion {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.1)) {
                    appear = true
                }
            } else {
                appear = true
            }
        }
    }
}

// MARK: Done Step

// MARK: Preview Step — Interactive Demo

private struct PreviewStep: View {
    @State private var animStep: Int = 0
    @State private var streamingText: String = ""
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme

    let fullAIResponse = "I have 4+ years of Swift experience, building production iOS apps with SwiftUI, Combine, and premium UI animations like this one."

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 12) {
                Text("How it works")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("When you start a meeting, the overlay shows a live transcript and AI-generated answers in real time.")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .padding(.horizontal, 36)
            }

            // Mini overlay preview
            VStack(alignment: .leading, spacing: 0) {
                // Mock header
                HStack(spacing: 8) {
                    Circle()
                        .fill(animStep >= 2 ? Color.statusSuccess : Color.white.opacity(0.2))
                        .frame(width: 6, height: 6)
                        .scaleEffect(animStep == 2 ? 1.2 : 1.0)
                        .animation(.easeInOut(duration: 0.8).repeatForever(), value: animStep)
                    
                    Text(animStep >= 2 ? "Listening…" : "Ready")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                    
                    Spacer()
                    
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.doc").font(.system(size: 8))
                        Image(systemName: "xmark").font(.system(size: 8))
                    }
                    .foregroundStyle(.white.opacity(0.3))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().opacity(0.1)

                HStack(alignment: .top, spacing: 0) {
                    // Mock transcript
                    VStack(alignment: .leading, spacing: 12) {
                        if animStep >= 1 {
                            HStack {
                                mockBubble(speaker: "SPEAKER", text: "Tell me about your experience with Swift.", color: .statusInfo)
                                Spacer(minLength: 12)
                            }
                            .transition(.asymmetric(
                                insertion: .move(edge: .leading).combined(with: .opacity),
                                removal: .opacity
                            ))
                        }
                        
                        if animStep >= 3 {
                            HStack {
                                Spacer(minLength: 12)
                                mockBubble(speaker: "YOU", text: "I've been working with Swift for…", color: .statusSuccess)
                            }
                            .transition(.asymmetric(
                                insertion: .move(edge: .trailing).combined(with: .opacity).combined(with: .scale(scale: 0.95)),
                                removal: .opacity
                            ))
                        }
                        
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)

                    Divider().opacity(0.1).padding(.vertical, 12)

                    // Mock response
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.statusInfo.opacity(0.6))
                            Text("AI ANSWER")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary.opacity(0.55))
                                .tracking(0.6)
                        }
                        
                        if animStep >= 4 {
                            VStack(alignment: .leading, spacing: 8) {
                                // Both branches swap in place. With the default
                                // fade they cross-faded, and "Writing your
                                // answer…" was drawn over the first answer words.
                                if animStep == 4 {
                                    HStack(spacing: 6) {
                                        ProgressView().scaleEffect(0.5).tint(.statusInfo)
                                        Text("Writing your answer…")
                                            .font(.system(size: 9, weight: .medium))
                                            .foregroundStyle(.secondary)
                                    }
                                    .transition(.identity)
                                } else {
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("Q:")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.statusInfo)
                                        Text("Experience with Swift")
                                            .font(.system(size: 9, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .italic()
                                    }
                                    .transition(.identity)
                                    
                                    Text(streamingText)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.9))
                                        .lineSpacing(4)
                                        .transition(.identity)
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(.ultraThinMaterial)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(Color.statusInfo.opacity(0.2), lineWidth: 0.5)
                                    )
                            )
                            .transition(.opacity.combined(with: .scale(0.98)))
                        }
                        
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .frame(height: 180)
            }
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.white.opacity(0.03))
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
            .padding(.horizontal, 24)

            VStack(spacing: 8) {
                demoStep(icon: "1.circle.fill", text: "Click **Start Meeting** in the control bar", active: animStep >= 1)
                demoStep(icon: "2.circle.fill", text: "Speak naturally — AI answers appear automatically", active: animStep >= 3)
                demoStep(icon: "3.circle.fill", text: "Press **\(ToggleHotkeyBinding.current.displayName)** to show/hide the overlay anytime", active: animStep >= 5)
            }
        }
        .onAppear {
            startAnimationSequence()
        }
    }

    private func demoStep(icon: String, text: String, active: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(active ? .brandOrange : Color.white.opacity(0.2))
            Text(.init(text))
                .font(.system(size: 13))
                .foregroundStyle(active ? .white.opacity(0.7) : Color.white.opacity(0.3))
        }
        .animation(.easeInOut(duration: 0.3), value: active)
    }

    private func startAnimationSequence() {
        if reduceMotion {
            animStep = 6
            streamingText = fullAIResponse
            return
        }

        animStep = 0
        streamingText = ""

        // Sequence
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { animStep = 1 }
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation { animStep = 2 }
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { animStep = 3 }
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) {
            withAnimation { animStep = 4 }
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) {
            withAnimation { animStep = 5 }
            streamResponse()
        }
    }

    private func streamResponse() {
        let words = fullAIResponse.components(separatedBy: " ")
        Task { @MainActor in
            for (index, word) in words.enumerated() {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                streamingText += (index == 0 ? "" : " ") + word
            }
            withAnimation { animStep = 6 }
        }
    }

    private func mockBubble(speaker: String, text: String, color: Color) -> some View {
        VStack(alignment: speaker == "YOU" ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(color.opacity(0.15))
                        .frame(width: 12, height: 12)
                    Image(systemName: speaker == "YOU" ? "person.wave.2.fill" : "person.fill")
                        .font(.system(size: 6, weight: .bold))
                        .foregroundStyle(color.opacity(0.8))
                }
                Text(speaker)
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundStyle(color.opacity(0.7))
                    .tracking(0.5)
            }
            .padding(.horizontal, 2)
            
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(speaker == "YOU" ? .trailing : .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.thinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(color.opacity(0.3), lineWidth: 0.5)
                        )
                )
        }
        .shadow(color: .black.opacity(0.1), radius: 4, x: 0, y: 2)
    }
}

// MARK: Done Step

private struct DoneStep: View {
    @State private var appear = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        VStack(spacing: 32) {
            ZStack {
                Circle()
                    .fill(Color.statusSuccess.opacity(appear || reduceMotion ? 0.08 : 0))
                    .frame(width: 120, height: 120)
                Circle()
                    .fill(Color.statusSuccess.opacity(appear || reduceMotion ? 0.04 : 0))
                    .frame(width: 160, height: 160)

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Color.statusSuccess)
                    .symbolRenderingMode(.hierarchical)
                    .scaleEffect(appear || reduceMotion ? 1 : 0.5)
                    .opacity(appear || reduceMotion ? 1 : 0)
            }
            .onAppear {
                if !reduceMotion {
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.7).delay(0.2)) {
                        appear = true
                    }
                } else {
                    appear = true
                }
            }

            VStack(spacing: 14) {
                Text("You're all set!")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Meeting Flow is in your menu bar.\nPress ⌥Space whenever you need help.")
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .lineSpacing(5)
            }
        }
        .padding(.horizontal, 48)
    }
}

// ─────────────────────────────────────────────────────────────────────
// MARK: - Small Reusable Sub-components
// ─────────────────────────────────────────────────────────────────────

private struct TipRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(.white.opacity(0.04))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.45))
            }
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.5))
            Spacer()
        }
        .frame(width: 280)
    }
}

#Preview {
    OnboardingView()
}
