import AVFoundation
import XCTest
@testable import MeetingFlow

@MainActor
final class OnboardingPermissionTests: XCTestCase {
    @MainActor private final class Fixture {
        var microphone: AVAuthorizationStatus = .notDetermined
        var screen = false
        var screenRequested = false
        var micRequests = 0
        var screenRequests = 0
        var settings: [OnboardingPermissions.Permission] = []
        var canOpenSettings = true
        var restarts = 0
        var restartFails = false
        var systemAudio: SystemAudioTapPermission.State = .granted
        var systemAudioRequests = 0

        func model() -> OnboardingPermissions {
            OnboardingPermissions(dependencies: .init(
                microphoneStatus: { self.microphone },
                requestMicrophone: {
                    self.micRequests += 1
                    self.microphone = .denied
                    return false
                },
                screenGranted: { self.screen },
                requestScreen: { self.screenRequests += 1; return self.screen },
                screenWasRequested: { self.screenRequested },
                rememberScreenRequest: { self.screenRequested = true },
                openSettings: { self.settings.append($0); return self.canOpenSettings },
                restart: {
                    self.restarts += 1
                    if self.restartFails { throw NSError(domain: "test", code: 1) }
                },
                systemAudioStatus: { self.systemAudio },
                requestSystemAudio: {
                    self.systemAudioRequests += 1
                    self.systemAudio = .denied
                }
            ))
        }
    }

    func testDenyThenRetryOpensSettingsWithoutRepeatingRequestOrCheckingLoop() async {
        let fixture = Fixture()
        let model = fixture.model()
        await model.requestMicrophone()
        XCTAssertEqual(fixture.micRequests, 1)
        XCTAssertTrue(model.microphoneNeedsSettings)
        XCTAssertFalse(model.isBusy)
        for _ in 0..<3 { await model.requestMicrophone() }
        XCTAssertEqual(fixture.micRequests, 1)
        XCTAssertEqual(fixture.settings, [.microphone, .microphone, .microphone])
        XCTAssertFalse(model.isCheckingMic)
    }

    func testRestrictedMicrophoneNeverRequestsAgain() async {
        let fixture = Fixture()
        fixture.microphone = .restricted
        let model = fixture.model()
        await model.requestMicrophone()
        XCTAssertEqual(fixture.micRequests, 0)
        XCTAssertEqual(fixture.settings, [.microphone])
    }

    func testScreenDenialRetriesUseSettingsAndRememberAcrossNewModel() {
        let fixture = Fixture()
        let model = fixture.model()
        model.requestScreen()
        XCTAssertEqual(fixture.screenRequests, 1)
        XCTAssertFalse(model.isBusy)
        model.requestScreen()
        fixture.model().requestScreen()
        // Each retry asks again first (a no-op once macOS has an answer, and the
        // prompt that lists the app when the remembered flag is stale), then
        // sends the person to Settings.
        XCTAssertEqual(fixture.screenRequests, 3)
        XCTAssertEqual(fixture.settings, [.screenRecording, .screenRecording])
    }

    func testReturnFromSettingsRefreshesGrantedStateWithoutRestartDialog() async {
        let fixture = Fixture()
        fixture.microphone = .denied
        fixture.screenRequested = true
        let model = fixture.model()
        model.requestScreen()
        fixture.screen = true
        fixture.microphone = .authorized
        model.didBecomeActive()
        XCTAssertTrue(model.micGranted)
        XCTAssertTrue(model.screenGranted)
        XCTAssertFalse(model.showRestartGuidance)
        await model.requestMicrophone()
        model.requestScreen()
        XCTAssertEqual(fixture.micRequests, 0)
        XCTAssertEqual(fixture.screenRequests, 1, "only the earlier press asked; once granted nothing asks again")
    }

    func testStillBlockedAfterScreenSettingsOffersOneRestartDialogWithoutClaimingGrant() {
        let fixture = Fixture()
        fixture.screenRequested = true
        let model = fixture.model()
        model.requestScreen()
        XCTAssertFalse(model.showRestartGuidance)
        model.didBecomeActive()
        XCTAssertTrue(model.showRestartGuidance)
        XCTAssertFalse(model.screenGranted)
        model.showRestartGuidance = false
        model.didBecomeActive()
        XCTAssertFalse(model.showRestartGuidance)
        XCTAssertEqual(fixture.restarts, 0)
    }

    func testMicrophoneSettingsNeverOffersScreenRestartDialog() async {
        let fixture = Fixture()
        fixture.microphone = .denied
        let model = fixture.model()
        await model.requestMicrophone()
        model.didBecomeActive()
        XCTAssertFalse(model.showRestartGuidance)
    }

    func testSettingsFailureProvidesManualPathWithoutRestartLoop() {
        let fixture = Fixture()
        fixture.screenRequested = true
        fixture.canOpenSettings = false
        let model = fixture.model()
        model.requestScreen()
        XCTAssertTrue(model.recoveryMessage?.contains("Privacy & Security") == true)
        model.didBecomeActive()
        XCTAssertFalse(model.showRestartGuidance)
    }

    func testRestartFailureKeepsAppAvailableAndExplainsManualRecovery() async {
        let fixture = Fixture()
        fixture.restartFails = true
        let model = fixture.model()
        await model.restart()
        XCTAssertEqual(fixture.restarts, 1)
        XCTAssertFalse(model.isBusy)
        XCTAssertTrue(model.recoveryMessage?.contains("Quit Meeting Flow") == true)
    }

    // MARK: - Guided sequence

    func testOneButtonWalksBothPermissionsInOrder() async {
        let fixture = Fixture()
        let model = fixture.model()
        XCTAssertEqual(model.nextPending, .microphone)
        await model.requestNext()
        XCTAssertEqual(fixture.micRequests, 1, "the first press asks for the microphone")
        fixture.microphone = .authorized
        model.refresh()
        XCTAssertEqual(model.nextPending, .screenRecording)
        await model.requestNext()
        XCTAssertEqual(fixture.screenRequests, 1, "the next press asks for call audio")
        fixture.screen = true
        model.refresh()
        XCTAssertNil(model.nextPending)
        await model.requestNext()
        XCTAssertEqual(fixture.micRequests, 1)
        XCTAssertEqual(fixture.screenRequests, 1, "nothing is asked for twice")
    }

    func testScreenStaysAwaitingSettingsUntilItIsActuallyGranted() {
        let fixture = Fixture()
        let model = fixture.model()
        XCTAssertFalse(model.screenAwaitingSettings, "never asked yet")
        model.requestScreen()
        XCTAssertTrue(model.screenAwaitingSettings, "asked and still off: the person must use System Settings")
        fixture.screen = true
        model.refresh()
        XCTAssertFalse(model.screenAwaitingSettings)
    }

    // MARK: - System Audio Recording (a separate macOS grant from Screen Recording)

    func testScreenAllowedButSystemAudioOffIsNotReportedAsAllowed() {
        let fixture = Fixture()
        fixture.microphone = .authorized
        fixture.screen = true
        fixture.systemAudio = .denied
        let model = fixture.model()
        XCTAssertTrue(model.screenGranted)
        XCTAssertFalse(model.speakerGranted, "the Screen & system audio row must not read Allowed while system audio is off")
        XCTAssertEqual(model.nextPending, .systemAudio)
        XCTAssertTrue(model.systemAudioNeedsSettings)
    }

    func testSystemAudioIsAskedOnceThenSendsThePersonToSettings() async {
        let fixture = Fixture()
        fixture.microphone = .authorized
        fixture.screen = true
        fixture.systemAudio = .notDetermined
        let model = fixture.model()
        await model.requestNext()
        XCTAssertEqual(fixture.systemAudioRequests, 1)
        XCTAssertTrue(model.systemAudioNeedsSettings, "the prompt was refused")
        await model.requestNext()
        await model.requestNext()
        XCTAssertEqual(fixture.systemAudioRequests, 1, "macOS never asks twice")
        XCTAssertEqual(fixture.settings, [.systemAudio, .systemAudio])
        XCTAssertFalse(model.isBusy)
    }

    func testSystemAudioGrantedInSettingsClearsTheStepOnReturn() async {
        let fixture = Fixture()
        fixture.microphone = .authorized
        fixture.screen = true
        fixture.systemAudio = .denied
        let model = fixture.model()
        await model.requestSystemAudio()
        fixture.systemAudio = .granted
        model.didBecomeActive()
        XCTAssertTrue(model.speakerGranted)
        XCTAssertNil(model.nextPending)
        XCTAssertFalse(model.showRestartGuidance)
    }

    func testAnUnresolvableSystemAudioAnswerNeverBlocksSetup() {
        let fixture = Fixture()
        fixture.microphone = .authorized
        fixture.screen = true
        fixture.systemAudio = .unknown
        XCTAssertNil(fixture.model().nextPending)
    }

    func testSettingsPaneForEachPermissionOpensTheRightOne() {
        let fixture = Fixture()
        let model = fixture.model()
        model.openSettingsPane(for: .microphone)
        model.openSettingsPane(for: .screenRecording)
        XCTAssertEqual(fixture.settings, [.microphone, .screenRecording])
    }
}
