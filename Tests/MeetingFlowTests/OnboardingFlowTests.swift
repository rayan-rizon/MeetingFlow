import XCTest
@testable import MeetingFlow

final class OnboardingFlowTests: XCTestCase {

    // MARK: Auth hand-off

    func testAuthenticatedSessionAdvancesOnlyFromAccountStep() {
        XCTAssertTrue(OnboardingFlowPolicy.shouldAdvancePastAuth(from: .account, isAuthenticated: true))
        for step in OnboardingStep.allCases where step != .account {
            XCTAssertFalse(OnboardingFlowPolicy.shouldAdvancePastAuth(from: step, isAuthenticated: true), "\(step)")
        }
    }

    func testUnauthenticatedAccountStepRemainsVisible() {
        XCTAssertFalse(OnboardingFlowPolicy.shouldAdvancePastAuth(from: .account, isAuthenticated: false))
    }

    // MARK: Resuming

    func testAFreshLaunchStartsAtWelcome() {
        XCTAssertEqual(OnboardingFlowPolicy.resumeStep(stored: nil, signedIn: false), .welcome)
        XCTAssertEqual(OnboardingFlowPolicy.resumeStep(stored: 99, signedIn: false), .welcome, "an unknown saved step must not crash or skip")
    }

    func testARelaunchAfterGrantingScreenAccessResumesOnAccess() {
        XCTAssertEqual(OnboardingFlowPolicy.resumeStep(stored: OnboardingStep.access.rawValue, signedIn: false), .access)
    }

    func testAnAlreadySignedInSessionNeverResumesOnTheAccountScreen() {
        XCTAssertEqual(OnboardingFlowPolicy.resumeStep(stored: OnboardingStep.account.rawValue, signedIn: true), .ready)
        XCTAssertEqual(OnboardingFlowPolicy.resumeStep(stored: OnboardingStep.account.rawValue, signedIn: false), .account)
    }

    // MARK: Gates

    func testOnlyTheUseCaseBlocksContinue() {
        XCTAssertFalse(OnboardingFlowPolicy.canContinue(from: .useCase, useCase: nil))
        XCTAssertTrue(OnboardingFlowPolicy.canContinue(from: .useCase, useCase: .meeting))
        for step in OnboardingStep.allCases where step != .useCase {
            XCTAssertTrue(OnboardingFlowPolicy.canContinue(from: step, useCase: nil), "\(step) must not demand a choice")
        }
    }

    func testPermissionsAreAskedForInOrderMicrophoneFirst() {
        XCTAssertEqual(OnboardingFlowPolicy.nextPermission(micGranted: false, screenGranted: false), .microphone)
        XCTAssertEqual(OnboardingFlowPolicy.nextPermission(micGranted: false, screenGranted: true), .microphone)
        XCTAssertEqual(OnboardingFlowPolicy.nextPermission(micGranted: true, screenGranted: false), .screenRecording)
        XCTAssertNil(OnboardingFlowPolicy.nextPermission(micGranted: true, screenGranted: true))
        XCTAssertEqual(OnboardingFlowPolicy.nextPermission(micGranted: true, screenGranted: true, systemAudioGranted: false), .systemAudio)
        XCTAssertEqual(OnboardingFlowPolicy.nextPermission(micGranted: true, screenGranted: false, systemAudioGranted: false), .screenRecording)
    }

    // MARK: Personalization

    func testSetupIsPersonalizedOnlyOnceAUseCaseWasChosen() {
        let defaults = UserDefaults(suiteName: "onboarding-flow-\(UUID().uuidString)")!
        XCTAssertFalse(OnboardingFlowPolicy.isPersonalized(defaults))
        defaults.set("not-a-use-case", forKey: OnboardingFlowPolicy.useCaseKey)
        XCTAssertFalse(OnboardingFlowPolicy.isPersonalized(defaults))
        defaults.set(OnboardingUseCase.clientCall.rawValue, forKey: OnboardingFlowPolicy.useCaseKey)
        XCTAssertTrue(OnboardingFlowPolicy.isPersonalized(defaults))
    }

    func testEveryUseCaseMapsToADistinctMeetingTypeAndHasASample() {
        let types = OnboardingUseCase.allCases.map(\.meetingType)
        XCTAssertEqual(Set(types).count, OnboardingUseCase.allCases.count)
        for useCase in OnboardingUseCase.allCases {
            XCTAssertFalse(useCase.sample.question.isEmpty)
            XCTAssertFalse(useCase.sample.answer.isEmpty)
        }
        XCTAssertEqual(OnboardingUseCase.interview.meetingType, .interview)
    }

    func testLanguagesStartFromTheMacAndFallBackToEnglish() {
        XCTAssertEqual(OnboardingFlowPolicy.suggestedLanguageName(for: Locale(identifier: "fr_FR")), "French")
        XCTAssertEqual(OnboardingFlowPolicy.suggestedLanguageName(for: Locale(identifier: "bn_BD")), "Bengali")
        XCTAssertEqual(OnboardingFlowPolicy.suggestedLanguageName(for: Locale(identifier: "zh_Hans_CN")), "Chinese (Simplified)")
        XCTAssertEqual(OnboardingFlowPolicy.suggestedLanguageName(for: Locale(identifier: "xx")), "English")
        XCTAssertEqual(OnboardingFlowPolicy.languageCode(forDisplayName: "Japanese"), "ja")
        XCTAssertEqual(OnboardingFlowPolicy.languageCode(forDisplayName: "Klingon"), "en")
    }

    func testEveryLanguageOnboardingOffersIsOneTheProductSupports() {
        // Onboarding builds its menus from SupportedLanguage.all; a typed list drifted to 8 of 20 before.
        XCTAssertGreaterThanOrEqual(SupportedLanguage.all.count, 20)
        XCTAssertTrue(SupportedLanguage.all.contains { $0.displayName == "Bengali" })
    }

    // MARK: Shortcut

    func testShortcutLabelSplitsIntoKeyCaps() {
        XCTAssertEqual(OnboardingFlowPolicy.keyCaps(from: "⌥Space"), ["⌥", "Space"])
        XCTAssertEqual(OnboardingFlowPolicy.keyCaps(from: "⌥⌘G"), ["⌥", "⌘", "G"])
        XCTAssertEqual(OnboardingFlowPolicy.keyCaps(from: "⌃⌥⇧⌘F8"), ["⌃", "⌥", "⇧", "⌘", "F8"])
        XCTAssertEqual(OnboardingFlowPolicy.keyCaps(from: ""), [])
    }

    func testStepsAreFiveAndOrdered() {
        XCTAssertEqual(OnboardingStep.allCases, [.welcome, .useCase, .access, .account, .ready])
        XCTAssertNil(OnboardingStep.welcome.previous)
        XCTAssertNil(OnboardingStep.ready.next)
        XCTAssertEqual(OnboardingStep.access.next, .account)
    }
}
