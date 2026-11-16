import AVFoundation
import CoreGraphics
import SwiftUI

// MARK: - OnboardingView

/// First-run setup. Two panes: the left asks one thing at a time, the right
/// shows what that choice does (the product clip, a live preview, the macOS
/// prompt about to appear, the profile that will be saved, the real shortcut).
///
/// The palette follows the system appearance: Ember in dark mode, Paper in light.
/// The current step is saved, so a relaunch (macOS can require one after screen
/// recording is allowed) resumes where the person left off.
struct OnboardingView: View {

    static let windowContentSize = NSSize(width: 940, height: 640)
    /// Smallest size at which every step's content and the footer both fit.
    static let minimumContentSize = NSSize(width: 880, height: 600)
    static let leftPaneWidth: CGFloat = 380

    typealias Step = OnboardingStep

    /// How long the signed-in confirmation stays up before setup moves on.
    static let signedInHold: Duration = .milliseconds(900)

    @State private var step: Step
    @State private var forward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Observed so a sign-in that completes on the account step re-renders this
    /// view. Reading `isAuthenticated` without observing it left the form on
    /// screen after a successful sign-in.
    @ObservedObject private var auth = SupabaseService.shared

    @State private var permissions: OnboardingPermissions
    @State private var fineTuneOpen = false
    @State private var overlayVisible = true
    @State private var keysDown = false
    @State private var shortcutPresses = 0

    /// Reports each step the flow lands on, so a test can observe navigation
    /// without reading private state.
    private let onStepChange: ((Step) -> Void)?
    /// Opened only to sign back in (setup was finished before): close once signed in.
    private let closesAfterSignIn: Bool

    @AppStorage(OnboardingFlowPolicy.useCaseKey) private var useCaseRaw: String = ""
    @AppStorage("onboardingOutputLanguage") private var outputLanguage: String = OnboardingFlowPolicy.suggestedLanguageName()
    @AppStorage("onboardingMeetingAudioLanguage") private var meetingAudioLanguage: String = OnboardingFlowPolicy.suggestedLanguageName()
    @AppStorage("onboardingTargetRole") private var targetRole: String = ""
    @AppStorage("onboardingYearsOfExperience") private var yearsOfExperience: String = ""
    @AppStorage("onboardingCustomRole") private var customRole: String = ""

    init(
        permissions: OnboardingPermissions = OnboardingPermissions(),
        initialStep: Step? = nil,
        closesAfterSignIn: Bool = false,
        onStepChange: ((Step) -> Void)? = nil
    ) {
        _permissions = State(initialValue: permissions)
        let stored = UserDefaults.standard.object(forKey: OnboardingFlowPolicy.stepKey) as? Int
        _step = State(initialValue: initialStep ?? OnboardingFlowPolicy.resumeStep(stored: stored, signedIn: SupabaseService.shared.isAuthenticated))
        self.onStepChange = onStepChange
        self.closesAfterSignIn = closesAfterSignIn
    }

    private var useCase: OnboardingUseCase? { OnboardingUseCase(rawValue: useCaseRaw) }
    private var resolvedRole: String { (targetRole == "Other" ? customRole : targetRole).trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(spacing: 0) {
            leftPane
                .frame(width: Self.leftPaneWidth)
            Rectangle().fill(OB.line).frame(width: 1)
            ZStack {
                OnboardingStageBackground()
                stage.id(step)
                    .transition(.obStage(reduceMotion: reduceMotion))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .background(OB.bg)
        // The content runs under the transparent title bar, so there is no empty strip above
        // it and the window controls sit over the left pane.
        .ignoresSafeArea()
        .onAppear {
            permissions.refresh()
            advancePastAuthIfNeeded(after: .zero)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.didBecomeActive()
        }
        // Permission switches flip as soon as macOS reports access, including
        // when the person turns one on in System Settings beside this window.
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            if step == .access || step == .ready { permissions.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .onboardingShortcutPressed)) { _ in
            if step == .ready { pressShortcut() }
        }
        .alert("Relaunch Meeting Flow?", isPresented: $permissions.showRestartGuidance) {
            Button("Relaunch") { Task { await permissions.restart() } }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text("Relaunch so macOS applies it. Setup resumes on this screen.")
        }
        .onChange(of: step) { _, newStep in
            UserDefaults.standard.set(newStep.rawValue, forKey: OnboardingFlowPolicy.stepKey)
            onStepChange?(newStep)
            if newStep == .account { advancePastAuthIfNeeded(after: .zero) }
        }
        .onChange(of: auth.isAuthenticated) { _, isAuthenticated in
            guard isAuthenticated else { return }
            // Signed in on this screen: let the confirmation play, then move on.
            advancePastAuthIfNeeded(after: Self.signedInHold)
        }
    }

    // MARK: Left pane

    private var leftPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar.padding(.top, 44)

            ScrollView(.vertical) {
                stepContent
                    .id(step)
                    .transition(.obStep(forward: forward, reduceMotion: reduceMotion))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled(false)
            .padding(.top, 22)
            .frame(maxHeight: .infinity, alignment: .top)

            footer.padding(.top, 14).layoutPriority(1)
        }
        .padding(.horizontal, 36)
        .padding(.bottom, 28)
        .background(OB.bg)
        .overlay(alignment: .top) { progressLine }
    }

    private var progressLine: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(OB.line)
                Rectangle().fill(OB.accent)
                    .frame(width: proxy.size.width * CGFloat(step.rawValue + 1) / CGFloat(OnboardingStep.allCases.count))
                    .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.5), value: step)
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    private var showsBack: Bool {
        guard step != .welcome else { return false }
        return !(step == .account && auth.isAuthenticated)
    }

    private var topBar: some View {
        HStack {
            if showsBack, let previous = step.previous {
                Button { go(to: previous) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text("Back")
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(OB.muted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(OBPressStyle())
                .keyboardShortcut(.leftArrow, modifiers: .command)
            }
            Spacer()
            Text("\(step.rawValue + 1) / \(OnboardingStep.allCases.count)")
                .font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(OB.faint)
                .accessibilityLabel("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count), \(step.title)")
        }
        .frame(height: 22)
    }

    @ViewBuilder private var stepContent: some View {
        switch step {
        case .welcome:
            WelcomeStep()
        case .useCase:
            UseCaseStep(useCaseRaw: $useCaseRaw, role: $targetRole, experience: $yearsOfExperience,
                        customRole: $customRole, outputLanguage: $outputLanguage,
                        audioLanguage: $meetingAudioLanguage, fineTuneOpen: $fineTuneOpen)
        case .access:
            AccessStep(permissions: permissions, isActive: step == .access)
        case .account:
            AccountStep(signedIn: auth.isAuthenticated, user: auth.currentUser, reduceMotion: reduceMotion)
        case .ready:
            ReadyStep(permissions: permissions, keysDown: keysDown, presses: shortcutPresses,
                      transcriptVisible: overlayVisible, pressShortcut: pressShortcut)
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 4) {
            if let primary = primaryAction {
                Button(action: primary.action) { Text(primary.label) }
                    .buttonStyle(OBPrimaryButtonStyle())
                    .disabled(!primary.enabled)
                    .keyboardShortcut(.defaultAction)
            }
            if let skip = secondaryAction {
                Button(skip.label, action: skip.action)
                    .buttonStyle(OBPressStyle())
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(OB.muted)
                    .padding(.vertical, 6).padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
            if let note = footnote {
                Text(note).font(.system(size: 11.5)).foregroundStyle(OB.faint).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(OB.ease(0.2), value: step)
        .animation(OB.ease(0.2), value: permissions.nextPending)
    }

    private struct FooterAction { var label: String; var enabled = true; var action: () -> Void }

    private var primaryAction: FooterAction? {
        switch step {
        case .welcome:
            return FooterAction(label: "Get started") { go(to: .useCase) }
        case .useCase:
            return FooterAction(label: "Continue", enabled: OnboardingFlowPolicy.canContinue(from: .useCase, useCase: useCase)) { go(to: .access) }
        case .access:
            switch permissions.nextPending {
            case .microphone:
                return FooterAction(label: "Allow microphone", enabled: !permissions.isBusy) { Task { await permissions.requestNext() } }
            case .screenRecording:
                let label = permissions.screenAwaitingSettings ? "Open System Settings" : "Allow screen & audio"
                return FooterAction(label: label, enabled: !permissions.isBusy) {
                    if permissions.screenAwaitingSettings { permissions.openSettingsPane(for: .screenRecording) }
                    else { Task { await permissions.requestNext() } }
                }
            case .systemAudio:
                let label = permissions.systemAudioNeedsSettings ? "Open System Settings" : "Allow system audio"
                return FooterAction(label: label, enabled: !permissions.isBusy) { Task { await permissions.requestNext() } }
            case nil:
                return FooterAction(label: "Continue") { go(to: .account) }
            }
        case .account:
            return nil
        case .ready:
            return FooterAction(label: "Start first meeting") { finish() }
        }
    }

    /// Both permissions and an account are required, so no step offers a way around them.
    /// Setup resumes on the same step until they are in place.
    private var secondaryAction: FooterAction? { nil }

    private var footnote: String? {
        switch step {
        case .welcome: return "About a minute"
        case .useCase: return useCase == nil ? "Choose one to continue" : nil
        case .access: return permissions.nextPending == nil ? nil : "Both are needed. You can change them later in System Settings."
        case .account: return auth.isAuthenticated ? nil : "An account is required to use Meeting Flow."
        case .ready: return nil
        }
    }

    // MARK: Stage

    @ViewBuilder private var stage: some View {
        switch step {
        case .welcome:
            WelcomeStage()
        case .useCase:
            UseCaseStage(useCase: useCase, role: resolvedRole, experience: yearsOfExperience.isEmpty ? "" : "\(yearsOfExperience) yrs",
                         answerLanguage: outputLanguage, audioLanguage: meetingAudioLanguage)
        case .access:
            AccessStage(pending: permissions.nextPending, screenAwaitingSettings: permissions.screenAwaitingSettings,
                        systemAudioAwaitingSettings: permissions.systemAudioNeedsSettings)
        case .account:
            AccountStage(useCase: useCase, role: resolvedRole, experience: yearsOfExperience.isEmpty ? "" : "\(yearsOfExperience) yrs",
                         answerLanguage: outputLanguage, audioLanguage: meetingAudioLanguage,
                         micGranted: permissions.micGranted, screenGranted: permissions.speakerGranted, signedIn: auth.isAuthenticated)
        case .ready:
            ReadyStage(useCase: useCase, overlayVisible: overlayVisible, shortcutDown: keysDown)
        }
    }

    // MARK: Navigation

    private func go(to newStep: Step) {
        forward = newStep.rawValue >= step.rawValue
        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : OB.ease(0.28)) { step = newStep }
    }

    private func advancePastAuthIfNeeded(after delay: Duration) {
        guard OnboardingFlowPolicy.shouldAdvancePastAuth(from: step, isAuthenticated: auth.isAuthenticated) else { return }
        // Always defer: the mutation must wait for the publisher/view update to
        // finish. The guards re-check after the wait, so a person who continues
        // manually (or signs out) in the meantime is not skipped past a step.
        Task { @MainActor in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard OnboardingFlowPolicy.shouldAdvancePastAuth(from: step, isAuthenticated: auth.isAuthenticated) else { return }
            // Someone who finished setup before and only signed back in has
            // nothing left to set up: close the window instead of replaying it.
            if closesAfterSignIn {
                // Not keyWindow: signing in with Google or Apple happens in the browser,
                // so this window is often not key when the session arrives.
                (NSApp.delegate as? AppDelegate)?.closeOnboardingWindow()
                return
            }
            go(to: .ready)
        }
    }

    /// The keycaps press down and the preview toggles. The toggle itself is
    /// instant: a shortcut is used constantly, so it never animates.
    private func pressShortcut() {
        keysDown = true
        shortcutPresses += 1
        overlayVisible.toggle()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            keysDown = false
        }
    }

    // MARK: Finish

    private func finish() {
        // Apply locally FIRST so the profile is correct even if the network
        // call below fails — the local profile is what drives the prompts.
        OnboardingFlowPolicy.commitProfile()
        syncOnboardingPreferences()
        clearSensitiveOnboardingMirrors()
        UserDefaults.standard.removeObject(forKey: OnboardingFlowPolicy.stepKey)
        UserDefaults.standard.set(true, forKey: "onboardingComplete")
        // Auto-show the control bar so the person sees "Start Meeting" immediately.
        NotificationCenter.default.post(name: .showTranscript, object: nil)
        NSApp.keyWindow?.close()
        // The profile still needs its details (name, résumé, company), so land on
        // Meeting Setup instead of leaving the person at an empty control bar.
        (NSApp.delegate as? AppDelegate)?.showSettings(tabIdentifier: SettingsView.SettingsTab.interviewSetup.rawValue)
    }

    private func clearSensitiveOnboardingMirrors() {
        targetRole = ""
        customRole = ""
        yearsOfExperience = ""
    }

    private func syncOnboardingPreferences() {
        let metadata: [String: Any] = [
            "useCase": useCaseRaw,
            "targetRole": resolvedRole,
            "experience": yearsOfExperience,
            "outputLang": outputLanguage,
            "meetingLang": meetingAudioLanguage
        ]
        Task {
            do {
                _ = try await SupabaseService.shared.updateUserMetadata(metadata: metadata)
                AppLogger.app.debug("Onboarding preferences synced")
            } catch {
                AppLogger.logError(error, context: "Onboarding.syncPreferences", logger: AppLogger.app)
            }
        }
    }
}

#Preview {
    OnboardingView()
}
