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

    enum Step: Int, CaseIterable {
        case permissions, auth, personalize, hotkey, preview, done
    }

    @State private var step: Step = .permissions
    @State private var slideDirection: Int = 1   // 1 = forward, -1 = back
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    // Permissions
    @State private var micGranted: Bool = false
    @State private var screenGranted: Bool = false
    @State private var isCheckingMic: Bool = false
    @State private var isCheckingScreen: Bool = false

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

                // Sliding step content
                ZStack {
                    stepView(for: step)
                        .id(step.rawValue)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .offset(x: CGFloat(slideDirection) * 400).combined(with: .opacity),
                            removal:   .offset(x: CGFloat(-slideDirection) * 400).combined(with: .opacity)
                        ))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: step)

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
        .frame(width: 540, height: 620)
        .preferredColorScheme(.dark)
        .onAppear {
            checkPermissionsSilently()
            advancePastAuthIfNeeded()
        }
        .onChange(of: step) { _, newStep in
            guard newStep == .auth else { return }
            // A persisted session can already be valid when the user reaches
            // this screen. Do not leave the account form visible in that case.
            advancePastAuthIfNeeded()
        }
        .onChange(of: SupabaseService.shared.isAuthenticated) { _, isAuthenticated in
            guard isAuthenticated else { return }
            advancePastAuthIfNeeded()
        }
    }

    // ─── Logic ────────────────────────────────────────────────────────

    private func checkPermissionsSilently() {
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        screenGranted = CGPreflightScreenCaptureAccess()
    }

    private func advancePastAuthIfNeeded() {
        guard OnboardingFlowPolicy.shouldAdvancePastAuth(
            from: step,
            isAuthenticated: SupabaseService.shared.isAuthenticated
        ) else { return }

        // Defer the mutation until the publisher/view update has finished.
        // The guards also prevent a delayed callback from skipping the
        // personalize step if the user manually continues first.
        DispatchQueue.main.async {
            guard OnboardingFlowPolicy.shouldAdvancePastAuth(
                from: step,
                isAuthenticated: SupabaseService.shared.isAuthenticated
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
            PermissionsStep(
                micGranted: $micGranted,
                screenGranted: $screenGranted,
                isCheckingMic: $isCheckingMic,
                isCheckingScreen: $isCheckingScreen
            )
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
                    Capsule().fill(canProceed ? Color.brandOrange : Color.white.opacity(0.1))
                )
                .shadow(color: canProceed ? Color.brandOrange.opacity(0.35) : .clear, radius: 10, x: 0, y: 5)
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
        case .permissions: return (micGranted && screenGranted) ? "Continue →" : "Continue anyway →"
        case .auth:        return "Continue →"
        case .personalize: return "Continue →"
        case .hotkey:      return "Continue →"
        case .preview:     return "Finish Setup →"
        case .done:        return "Start Using"
        }
    }

    private var canProceed: Bool {
        switch step {
        case .permissions: return !isCheckingMic && !isCheckingScreen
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

    private func advance() {
        slideDirection = 1
        withAnimation(reduceMotion ? nil : .default) { step = Step(rawValue: step.rawValue + 1) ?? .done }
    }

    private func goBack() {
        slideDirection = -1
        withAnimation(reduceMotion ? nil : .default) { step = Step(rawValue: step.rawValue - 1) ?? .permissions }
    }

    private func primaryAction() {
        switch step {
        case .permissions, .auth, .personalize, .hotkey, .preview:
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
    @Binding var micGranted: Bool
    @Binding var screenGranted: Bool
    @Binding var isCheckingMic: Bool
    @Binding var isCheckingScreen: Bool
    
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Text("Let's get you set up")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(.white)
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))

                Text("Meeting Flow needs two permissions before it can hear a call.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                PermissionRow(
                    icon: "mic.fill",
                    title: "Microphone",
                    subtitle: "Hears your side of the conversation.",
                    isGranted: micGranted,
                    isChecking: isCheckingMic
                ) {
                    requestMic()
                }

                PermissionRow(
                    icon: "display",
                    title: "System audio",
                    subtitle: "Hears the other side, through your speakers.",
                    isGranted: screenGranted,
                    isChecking: isCheckingScreen
                ) {
                    requestScreen()
                }
            }

            // Says why the second prompt mentions screen recording — macOS has
            // no separate system-audio permission, which otherwise looks alarming.
            Text("macOS bundles system-audio capture into the screen-recording permission. Meeting Flow does not record your screen.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.34))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(.horizontal, 40)
    }

    private func requestMic() {
        isCheckingMic = true
        Task {
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                withAnimation(reduceMotion ? nil : .default) { micGranted = true }
                isCheckingMic = false
                return
            }
            let ok = await AVCaptureDevice.requestAccess(for: .audio)
            withAnimation(reduceMotion ? nil : .default) { micGranted = ok }
            isCheckingMic = false
        }
    }

    private func requestScreen() {
        isCheckingScreen = true
        Task {
            let ok = CGRequestScreenCaptureAccess()
            withAnimation(reduceMotion ? nil : .default) { screenGranted = ok }
            isCheckingScreen = false
        }
    }
}

private struct PermissionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let isGranted: Bool
    let isChecking: Bool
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
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            } else if isChecking {
                ProgressView()
                    .scaleEffect(0.8)
                    .tint(.white)
            } else {
                Button {
                    action()
                } label: {
                    Text("Grant Access")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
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
                .onHover { isHovering = $0 }
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(.white.opacity(0.04))
                .shadow(color: .black.opacity(0.2), radius: 10, x: 0, y: 5)
        )
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75), value: isGranted)
    }
}

// MARK: Auth Step

private struct AuthStep: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObservedObject var auth = SupabaseService.shared

    @State private var appear = false

    var body: some View {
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

// MARK: Personalize Step (merged language + role)

/*
### Personalize Your Assistant
- **Auto-scroll Logic**: Implemented a `ScrollViewReader` in the `PersonalizeStep`.
- **Improved UX**: When a user selects a role, the view now automatically scrolls to reveal the "Years of Experience" section.
- **PillButton Polish**: Added padding around pill buttons to prevent clipping during hover scale animations.

### How it Works (Interactive Preview)
- **High-Fidelity UI**: Redesigned the mock preview to use high-fidelity glassmorphism styles.
- **Dynamic Animations**: Implemented a multi-stage animation sequence (Speaker Question → Listening → Candidate Transcript → AI Architecting → AI Response).
- **Alignment Fix**: Aligned all transcript bubbles to the left for a cleaner, unified look.
- **Bold Text Support**: Enabled markdown parsing for the demo steps (e.g., **Start Meeting**) to ensure keywords are properly bolded.
*/
private struct PersonalizeStep: View {
    @Binding var outputLang: String
    @Binding var meetingAudioLang: String
    @Binding var role: String
    @Binding var experience: String
    @Binding var customRole: String

    @FocusState private var isFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    let outputLangs = ["English", "Spanish", "French", "German", "Japanese", "Chinese", "Hindi", "Portuguese"]
    let meetingLangs = ["Auto-detect", "English", "Spanish", "French", "German", "Japanese", "Chinese"]

    let roles = [
        "Software Engineer", "Product Manager",
        "Data Scientist", "Data Analyst", "Product Designer",
        "UX Designer", "Business Analyst", "Consultant",
        "Finance / Investment Banking", "Marketing Manager",
        "Sales / Account Executive", "Engineering Manager",
        "Product Leader", "Digital Marketer", "Other"
    ]

    let experiences = [
        "0-1 years", "1-3 years", "3-5 years", "5-8 years",
        "8-12 years", "12+ years"
    ]

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 6) {
                Text("Personalize Your Assistant")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                Text("Configure language and role so we can tailor your experience.")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
            }

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .center, spacing: 16) {
                        // Language settings
                        HStack(alignment: .top, spacing: 12) {
                            DropdownField(
                                title: "Output language",
                                selection: $outputLang,
                                options: outputLangs,
                                icon: "bubble.left.and.exclamationmark.bubble.right.fill"
                            )
                            .frame(maxWidth: .infinity)

                            DropdownField(
                                title: "Meeting audio language",
                                selection: $meetingAudioLang,
                                options: meetingLangs,
                                icon: "ear.and.waveform"
                            )
                            .frame(maxWidth: .infinity)
                        }

                        Divider().opacity(0.15)

                        // Target Role
                        VStack(alignment: .center, spacing: 10) {
                            Text("What's your target role?")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)

                            FlowLayout(spacing: 7, alignment: .center) {
                                ForEach(roles, id: \.self) { pt in
                                    PillButton(title: pt, isSelected: role == pt) {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
                                            role = pt
                                            if pt != "Other" { customRole = "" }
                                        }
                                    
                                    // Auto-scroll to experience if not "Other"
                                    if pt != "Other" {
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                                                proxy.scrollTo("experience-section", anchor: .top)
                                            }
                                        }
                                    } else {
                                        // Scroll to custom role field
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                                                proxy.scrollTo("custom-role-field", anchor: .center)
                                            }
                                        }
                                    }
                                }
                            }
                        } // closes FlowLayout
                    } // closes Target Role VStack

                    if role == "Other" {
                        VStack(spacing: 8) {
                            TextField("Type your custom role...", text: $customRole)
                                .textFieldStyle(.plain)
                                .font(.system(size: 15, weight: .regular))
                                .foregroundColor(.white)
                                .accentColor(.statusInfo)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .focused($isFieldFocused)
                                .submitLabel(.done)
                                .onSubmit {
                                    if !customRole.trimmingCharacters(in: .whitespaces).isEmpty {
                                        // Dismiss keyboard
                                        isFieldFocused = false
                                        // Animate scroll to experience section
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                                                proxy.scrollTo("experience-section", anchor: .top)
                                            }
                                        }
                                    }
                                }
                                .background(
                                    RoundedRectangle(cornerRadius: 16)
                                        .fill(Color.white.opacity(0.06))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16)
                                                .stroke(
                                                    isFieldFocused ? Color.statusInfo.opacity(0.6) : Color.white.opacity(0.2),
                                                    lineWidth: isFieldFocused ? 2 : 1
                                                )
                                        )
                                )
                            
                            // Helper text - only show while actively typing/focused
                            if !customRole.isEmpty && isFieldFocused {
                                HStack {
                                    Spacer()
                                    Text("Press Enter to continue")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(.statusInfo.opacity(0.8))
                                        .transition(.opacity)
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                        .frame(maxWidth: 280, minHeight: 44)
                        .id("custom-role-field")
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }

                        // Years of Experience
                        if !role.isEmpty && (role != "Other" || !customRole.isEmpty) {
                            VStack(alignment: .center, spacing: 10) {
                                Text("How many years of experience do you have?")
                                    .font(.system(size: 16, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.center)
                                    .id("experience-section")

                                FlowLayout(spacing: 7, alignment: .center) {
                                    ForEach(experiences, id: \.self) { exp in
                                        PillButton(title: exp, isSelected: experience == exp) {
                                            withAnimation(reduceMotion ? nil : .default) {
                                                experience = exp
                                            }
                                        }
                                    }
                                }
                            }
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8), value: role)
                            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8), value: customRole)
                        }
                    } // closes VStack(spacing: 28)
                    .padding(.vertical, 2)
                } // closes ScrollView
                .frame(maxHeight: .infinity)
            } // closes ScrollViewReader
        } // closes OUTER VStack
        .padding(.horizontal, 30)
        .onChange(of: role) {
            // Manage focus based on role selection
            if role == "Other" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    isFieldFocused = true
                }
            } else {
                isFieldFocused = false
            }
        }
    } // closes body
} // closes PersonalizeStep

private struct DropdownField: View {
    let title: String
    @Binding var selection: String
    let options: [String]
    let icon: String

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        VStack(alignment: .center, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white.opacity(0.4))
                .multilineTextAlignment(.center)

            Menu {
                ForEach(options, id: \.self) { opt in
                    Button(opt) {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) {
                            selection = opt
                        }
                    }
                }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: icon)
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 24)

                    Text(selection.isEmpty ? "Select language..." : selection)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white)
                    
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.3))
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(isHovering ? .white.opacity(0.08) : .white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(.white.opacity(isHovering ? 0.2 : 0.1), lineWidth: 1.5)
                        )
                )
                .scaleEffect(reduceMotion ? 1.0 : (isHovering ? 1.01 : 1.0))
            }
            .menuStyle(.borderlessButton)
            .onHover { isHovering = $0 }
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: isHovering)
        }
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
        .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.75), value: isHovering)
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
            VStack(spacing: 20) {
                HStack(spacing: 16) {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("Not visible in any screen recording")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.45))
                }
                
                HStack(spacing: 16) {
                    Image(systemName: "command")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("⌘, opens Settings anytime")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.45))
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
                            Text("AI RESPONSE")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary.opacity(0.55))
                                .tracking(0.6)
                        }
                        
                        if animStep >= 4 {
                            VStack(alignment: .leading, spacing: 8) {
                                if animStep == 4 {
                                    HStack(spacing: 6) {
                                        ProgressView().scaleEffect(0.5).tint(.statusInfo)
                                        Text("Architecting answer...")
                                            .font(.system(size: 9, weight: .medium))
                                            .foregroundStyle(.secondary)
                                    }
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
                                    
                                    Text(streamingText)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.9))
                                        .lineSpacing(4)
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
                demoStep(icon: "3.circle.fill", text: "Press **⌥Space** to show/hide the overlay anytime", active: animStep >= 5)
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
        var currentIdx = 0
        
        Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { timer in
            if currentIdx < words.count {
                streamingText += (currentIdx == 0 ? "" : " ") + words[currentIdx]
                currentIdx += 1
            } else {
                timer.invalidate()
                withAnimation { animStep = 6 }
            }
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
