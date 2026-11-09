import AVFoundation
import CoreGraphics
import Foundation

/// The five onboarding screens, in order.
///
/// Welcome shows the product, Use case is the one required choice, Access gets
/// the two permissions the app cannot work without, Account signs the person in,
/// and Ready lets them try the real shortcut before they leave setup.
enum OnboardingStep: Int, CaseIterable, Sendable {
    case welcome, useCase, access, account, ready

    var title: String {
        switch self {
        case .welcome: return "Welcome"
        case .useCase: return "Use case"
        case .access:  return "Access"
        case .account: return "Account"
        case .ready:   return "Ready"
        }
    }

    var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }
}

/// What the person is using Meeting Flow for. Maps onto the profile's meeting type.
enum OnboardingUseCase: String, CaseIterable, Identifiable, Sendable {
    case interview, meeting, clientCall, presentation

    var id: String { rawValue }

    var meetingType: MeetingType {
        switch self {
        case .interview:    return .interview
        case .meeting:      return .meeting
        case .clientCall:   return .clientCall
        case .presentation: return .presentation
        }
    }

    var title: String {
        switch self {
        case .interview:    return "Interview"
        case .meeting:      return "Business meeting"
        case .clientCall:   return "Client or support call"
        case .presentation: return "Presentation or workshop"
        }
    }

    var detail: String {
        switch self {
        case .interview:    return "Hiring questions and follow-ups"
        case .meeting:      return "Recaps, decisions, owners"
        case .clientCall:   return "Product facts and next steps"
        case .presentation: return "Q&A and tough follow-ups"
        }
    }

    var symbol: String {
        switch self {
        case .interview:    return "person.crop.circle"
        case .meeting:      return "person.2"
        case .clientCall:   return "headphones"
        case .presentation: return "display"
        }
    }

    /// A sample exchange for the preview pane. Written for the use case so the
    /// screen shows what the choice changes.
    var sample: (question: String, answer: String) {
        switch self {
        case .interview:
            return ("Tell me about a time you missed a deadline.",
                    "I flagged the slip to my manager the same day, proposed a new date, and cut one low-value feature to protect it. We shipped four days late with no surprises.")
        case .meeting:
            return ("Can you recap where we landed on the launch date?",
                    "We agreed on the 14th, pending QA sign-off on Thursday. Dana owns the checklist and Priya confirms the vendor window by Wednesday.")
        case .clientCall:
            return ("Does the Team plan include single sign-on?",
                    "Yes. SSO with Okta and Google Workspace is included on Team. I can send the setup guide after the call.")
        case .presentation:
            return ("How did you size the market?",
                    "Bottom-up: 40,000 mid-size teams, about 12% running regular client calls, at the current seat price. Top-down reports landed within 15%.")
        }
    }

    static let defaultSample: (question: String, answer: String) = (
        "Walk me through a project you led.",
        "I led the checkout rebuild: scoped it with design, split it into three releases, and cut payment errors by a third in the first month."
    )
}

/// Decisions about the flow that must not depend on a view: where to resume,
/// what blocks Continue, which permission to ask for next, and whether setup is
/// really finished. Testable without AppKit windows.
enum OnboardingFlowPolicy {
    static let stepKey = "onboardingStep"
    static let useCaseKey = "onboardingUseCase"

    /// Auth hand-off: a session that is valid while the account screen is
    /// showing moves setup on, exactly once.
    static func shouldAdvancePastAuth(from step: OnboardingStep, isAuthenticated: Bool) -> Bool {
        step == .account && isAuthenticated
    }

    /// Where a relaunched wizard picks up. Granting screen recording can force a
    /// relaunch, so the step is saved and restored rather than starting over.
    static func resumeStep(stored: Int?, signedIn: Bool) -> OnboardingStep {
        guard let stored, let step = OnboardingStep(rawValue: stored) else { return .welcome }
        // Signed in somewhere else (or restored): nothing to do on the account screen.
        if step == .account && signedIn { return .ready }
        return step
    }

    /// Only the use case blocks Continue. Everything else has a sensible default.
    static func canContinue(from step: OnboardingStep, useCase: OnboardingUseCase?) -> Bool {
        step != .useCase || useCase != nil
    }

    /// The permission the primary button on the Access screen should ask for next.
    static func nextPermission(micGranted: Bool, screenGranted: Bool, systemAudioGranted: Bool = true) -> OnboardingPermissions.Permission? {
        if !micGranted { return .microphone }
        if !screenGranted { return .screenRecording }
        if !systemAudioGranted { return .systemAudio }
        return nil
    }

    /// Setup counts as personalized once a use case was chosen. A signed-in Mac
    /// with both permissions but no choice must not skip the wizard: the
    /// assistant would answer for the default profile forever.
    static func isPersonalized(_ defaults: UserDefaults = .standard) -> Bool {
        OnboardingUseCase(rawValue: defaults.string(forKey: useCaseKey) ?? "") != nil
    }

    /// Microphone and call audio are both required: without them nothing can be heard.
    static func permissionsGranted() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized && CGPreflightScreenCaptureAccess()
    }

    /// Writes the setup choices into the active profile. Reads the saved `onboarding*`
    /// defaults, so finishing, closing the window and relaunching all commit the same
    /// profile. Setup is only marked complete after this ran.
    @MainActor
    static func commitProfile(defaults: UserDefaults = .standard, profiles: ProfileManager = .shared) {
        guard let useCase = OnboardingUseCase(rawValue: defaults.string(forKey: useCaseKey) ?? "") else { return }
        var profile = profiles.activeProfile
        profile.meetingType = useCase.meetingType
        let picked = defaults.string(forKey: "onboardingTargetRole") ?? ""
        let role = (picked == "Other" ? defaults.string(forKey: "onboardingCustomRole") ?? "" : picked)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !role.isEmpty { profile.role = role }
        let experience = (defaults.string(forKey: "onboardingYearsOfExperience") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !experience.isEmpty { profile.experienceLevel = "\(experience) years" }
        let outputName = defaults.string(forKey: "onboardingOutputLanguage") ?? suggestedLanguageName()
        profile.interviewLanguage = languageCode(forDisplayName: outputName)
        profiles.saveProfile(profile)
    }

    /// A supported language name for a locale, defaulting to English. Used so the
    /// language menus start from the Mac's own setting.
    static func suggestedLanguageName(for locale: Locale = .current) -> String {
        let code = locale.language.languageCode?.identifier ?? "en"
        return SupportedLanguage.all.first { $0.code == code }?.displayName ?? "English"
    }

    static func languageCode(forDisplayName name: String) -> String {
        SupportedLanguage.all.first { $0.displayName == name }?.code ?? "en"
    }

    /// Splits "⌥Space" or "⌃⌥⇧⌘G" into key caps: one per modifier, then the key.
    static func keyCaps(from label: String) -> [String] {
        let modifiers: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        var caps: [String] = []
        var rest = Substring(label)
        while let first = rest.first, modifiers.contains(first) {
            caps.append(String(first))
            rest = rest.dropFirst()
        }
        if !rest.isEmpty { caps.append(String(rest)) }
        return caps
    }
}
