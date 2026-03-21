import AVFoundation
import CoreGraphics
import SwiftUI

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
    @AppStorage("onboardingMeetingAudioLanguage") private var meetingAudioLanguage: String = "English (recommended)"
    @AppStorage("onboardingTargetRole") private var targetRole: String = ""
    @AppStorage("onboardingYearsOfExperience") private var yearsOfExperience: String = ""
    @AppStorage("onboardingCustomRole") private var customRole: String = ""

    var body: some View {
        ZStack {
            // ─── Background ───────────────────────────────────────────
            Color(hue: 0.63, saturation: 0.18, brightness: 0.09)   // near-black indigo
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
                navBar
                    .padding(.horizontal, 36)
                    .padding(.bottom, 32)
            }
        }
        .frame(width: 540, height: 620)
        .preferredColorScheme(.dark)
        .onAppear {
            checkPermissionsSilently()
        }
        .onChange(of: SupabaseService.shared.isAuthenticated) { _, isAuthenticated in
            if step == .auth && isAuthenticated {
                // Short delay to let user see success state
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    advance()
                }
            }
        }
    }

    // ─── Logic ────────────────────────────────────────────────────────

    private func checkPermissionsSilently() {
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        screenGranted = CGPreflightScreenCaptureAccess()
    }

    // ─── Step Dots ────────────────────────────────────────────────────

    private var stepDots: some View {
        HStack(spacing: 8) {
            ForEach(Step.allCases.filter { $0 != .done }, id: \.rawValue) { s in
                Capsule()
                    .fill(s.rawValue <= step.rawValue ? Color.white : Color.white.opacity(0.18))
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
                Text(primaryLabel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(canProceed ? .black : .white.opacity(0.3))
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .background(
                        Capsule().fill(canProceed ? Color.white : Color.white.opacity(0.1))
                    )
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
            syncOnboardingPreferences()
            UserDefaults.standard.set(true, forKey: "onboardingComplete")
            // Auto-show the control bar so user sees "Start Meeting" immediately
            NotificationCenter.default.post(name: .showTranscript, object: nil)
            NSApp.keyWindow?.close()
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
                print("Successfully synced onboarding preferences to Supabase profile.")
            } catch {
                print("Failed to sync onboarding preferences: \(error)")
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
        VStack(spacing: 32) {
            VStack(spacing: 12) {
                Text("Let's get you set up.")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))

                Text("We'll need permission to access your\nscreen and microphone to continue.")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }
            .padding(.bottom, 10)

            VStack(spacing: 20) {
                PermissionRow(
                    icon: "mic.fill",
                    title: "Microphone",
                    subtitle: "Allow Meeting Flow to access your microphone.",
                    isGranted: micGranted,
                    isChecking: isCheckingMic
                ) {
                    requestMic()
                }

                PermissionRow(
                    icon: "display",
                    title: "Screen",
                    subtitle: "Allow Meeting Flow to view your screen.",
                    isGranted: screenGranted,
                    isChecking: isCheckingScreen
                ) {
                    requestScreen()
                }
            }
        }
        .padding(.horizontal, 48)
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
        HStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(isGranted ? Color.green.opacity(0.1) : Color.white.opacity(0.05))
                    .frame(width: 48, height: 48)
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(isGranted ? .green : .white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
            }

            Spacer()

            if isGranted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.green)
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
        VStack(spacing: 44) {
            VStack(spacing: 16) {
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
            
            AuthFormCard()
                .offset(y: appear ? 0 : 20)
                .opacity(appear ? 1 : 0)

            if !auth.isAuthenticated {
                Text("You can skip this step and sign in later")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.4))
                    .opacity(appear ? 1 : 0)
            }
        }
        .padding(.horizontal, 48)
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

private struct PersonalizeStep: View {
    @Binding var outputLang: String
    @Binding var meetingAudioLang: String
    @Binding var role: String
    @Binding var experience: String
    @Binding var customRole: String

    @FocusState private var isFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    let outputLangs = ["English", "Spanish", "French", "German", "Japanese", "Chinese", "Hindi", "Portuguese"]
    let meetingLangs = ["English (recommended)", "Spanish", "French", "German", "Japanese", "Chinese"]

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
        "8-12 years", "12+ years", "Other"
    ]

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 14) {
                Text("Personalize Your Assistant")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("Configure language and role so we can tailor your experience.")
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
            }
            .padding(.bottom, 6)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 28) {
                    // Language settings
                    VStack(spacing: 20) {
                        DropdownField(
                            title: "Output language",
                            selection: $outputLang,
                            options: outputLangs,
                            icon: "bubble.left.and.exclamationmark.bubble.right.fill"
                        )

                        DropdownField(
                            title: "Meeting audio language",
                            selection: $meetingAudioLang,
                            options: meetingLangs,
                            icon: "ear.and.waveform"
                        )
                    }

                    Divider().opacity(0.15)

                    // Target Role
                    VStack(alignment: .leading, spacing: 14) {
                        Text("What's your target role?")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)

                        FlowLayout(spacing: 10) {
                            ForEach(roles, id: \.self) { pt in
                                PillButton(title: pt, isSelected: role == pt) {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
                                        role = pt
                                        if pt != "Other" { customRole = "" }
                                    }
                                }
                            }
                        }

                        if role == "Other" {
                            TextField("Type your custom role...", text: $customRole)
                                .textFieldStyle(.plain)
                                .font(.system(size: 15))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.white.opacity(0.06))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(Color.white.opacity(0.2), lineWidth: 1)
                                        )
                                )
                                .focused($isFieldFocused)
                                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                                .onAppear { isFieldFocused = true }
                        }
                    }

                    // Years of Experience
                    if !role.isEmpty && (role != "Other" || !customRole.isEmpty) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("How many years of experience do you have?")
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)

                            FlowLayout(spacing: 10) {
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
                }
                .padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 48)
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
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.leading, 4)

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
                    
                    Spacer()
                    
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.3))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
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
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? .black : .white.opacity(0.85))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.white : (isHovering ? Color.white.opacity(0.1) : Color.white.opacity(0.05)))
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? Color.clear : Color.white.opacity(0.15), lineWidth: 1)
                        )
                )
                .scaleEffect(reduceMotion ? 1.0 : (isHovering ? 1.03 : 1.0))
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
    @State private var showTranscript = false
    @State private var showResponse = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        VStack(spacing: 24) {
            Text("How it works")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text("When you start a meeting, the overlay shows a live transcript and AI-generated answers in real time.")
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.horizontal, 36)

            // Mini overlay preview
            VStack(alignment: .leading, spacing: 0) {
                // Mock header
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text("Listening…")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)

                Divider().opacity(0.1)

                HStack(alignment: .top, spacing: 0) {
                    // Mock transcript
                    VStack(alignment: .leading, spacing: 8) {
                        if showTranscript {
                            mockBubble(speaker: "SPEAKER", text: "Tell me about your experience with Swift.", color: .blue)
                                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                            mockBubble(speaker: "YOU", text: "I've been working with Swift for…", color: .green)
                                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)

                    Divider().opacity(0.08).padding(.vertical, 8)

                    // Mock response
                    VStack(alignment: .leading, spacing: 4) {
                        if showResponse {
                            Text("Q: Tell me about your experience")
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(.blue.opacity(0.7))
                                .italic()
                            Text("I have 4+ years of Swift experience, building production iOS apps with SwiftUI, Combine, and…")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.white.opacity(0.7))
                                .lineSpacing(3)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.1), lineWidth: 0.5)
            )
            .padding(.horizontal, 24)

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "1.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text("Click **Start Meeting** in the control bar")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
                HStack(spacing: 6) {
                    Image(systemName: "2.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text("Speak naturally — AI answers appear automatically")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
                HStack(spacing: 6) {
                    Image(systemName: "3.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text("Press **⌥Space** to show/hide the overlay anytime")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .onAppear {
            if !reduceMotion {
                withAnimation(.easeOut(duration: 0.5).delay(0.3)) { showTranscript = true }
                withAnimation(.easeOut(duration: 0.5).delay(0.9)) { showResponse = true }
            } else {
                showTranscript = true
                showResponse = true
            }
        }
    }

    private func mockBubble(speaker: String, text: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(speaker)
                .font(.system(size: 7, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(0.6))
                .tracking(0.5)
            Text(text)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(color.opacity(0.1))
                )
        }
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
                    .fill(Color.green.opacity(appear || reduceMotion ? 0.08 : 0))
                    .frame(width: 120, height: 120)
                Circle()
                    .fill(Color.green.opacity(appear || reduceMotion ? 0.04 : 0))
                    .frame(width: 160, height: 160)

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Color.green)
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
