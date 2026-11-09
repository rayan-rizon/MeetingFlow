import CoreAudio
import MeetingFlowCore
import XCTest
@testable import MeetingFlow

final class MicrophoneRoutingTests: XCTestCase {
    private let airbuds = MicrophoneRouting.Device(id: 7, name: "AirBuds", transport: kAudioDeviceTransportTypeBluetooth)
    private let builtIn = MicrophoneRouting.Device(id: 3, name: "MacBook Pro Microphone", transport: kAudioDeviceTransportTypeBuiltIn)
    private let usb = MicrophoneRouting.Device(id: 9, name: "USB Mic", transport: kAudioDeviceTransportTypeUSB)

    func testBluetoothDefaultSwitchesToTheBuiltInMicrophone() {
        XCTAssertEqual(MicrophoneRouting.preferredInput(default: airbuds, available: [airbuds, builtIn], avoidBluetooth: true), builtIn)
        let ble = MicrophoneRouting.Device(id: 8, name: "LE", transport: kAudioDeviceTransportTypeBluetoothLE)
        XCTAssertEqual(MicrophoneRouting.preferredInput(default: ble, available: [ble, builtIn], avoidBluetooth: true), builtIn)
    }

    func testOtherDefaultsAndTheOptOutKeepTheSystemChoice() {
        XCTAssertNil(MicrophoneRouting.preferredInput(default: usb, available: [usb, builtIn], avoidBluetooth: true))
        XCTAssertNil(MicrophoneRouting.preferredInput(default: airbuds, available: [airbuds, builtIn], avoidBluetooth: false))
        // Lid closed: no built-in microphone, so the headset is still better than nothing.
        XCTAssertNil(MicrophoneRouting.preferredInput(default: airbuds, available: [airbuds, usb], avoidBluetooth: true))
    }

    /// Mac mini: no built-in microphone, so a Bluetooth default is recorded
    /// through a capture session (the engine is stopped on every profile switch).
    func testBluetoothOnlyDefaultIsRecordedThroughACaptureSession() {
        let headset = MicrophoneRouting.Device(id: 7, name: "AirBuds", transport: kAudioDeviceTransportTypeBluetooth, uid: "airbuds")
        XCTAssertEqual(MicrophoneRouting.captureDevice(default: headset, chosen: nil), headset)
    }

    func testCaptureDeviceNeverOverridesTheSwapOrNonBluetoothDefaults() {
        let headset = MicrophoneRouting.Device(id: 7, name: "AirBuds", transport: kAudioDeviceTransportTypeBluetooth, uid: "airbuds")
        let mac = MicrophoneRouting.Device(id: 3, name: "Mac", transport: kAudioDeviceTransportTypeBuiltIn, uid: "builtin")
        let usbMic = MicrophoneRouting.Device(id: 9, name: "USB", transport: kAudioDeviceTransportTypeUSB, uid: "usb")
        // The built-in swap (or a picked mic) wins over the Bluetooth fallback.
        XCTAssertEqual(MicrophoneRouting.captureDevice(default: headset, chosen: mac), mac)
        // Non-Bluetooth defaults keep the engine path (nil).
        XCTAssertNil(MicrophoneRouting.captureDevice(default: usbMic, chosen: nil))
        XCTAssertNil(MicrophoneRouting.captureDevice(default: mac, chosen: nil))
        XCTAssertNil(MicrophoneRouting.captureDevice(default: nil, chosen: nil))
        // A Bluetooth device without a uid cannot be opened by uid.
        let noUID = MicrophoneRouting.Device(id: 8, name: "BT", transport: kAudioDeviceTransportTypeBluetooth)
        XCTAssertNil(MicrophoneRouting.captureDevice(default: noUID, chosen: nil))
    }

    /// The pinned Bluetooth-only capture must not look stale to the route check,
    /// or every route event would reopen it (the restart loop).
    func testPinnedBluetoothOnlyCaptureIsNotReopenedByRouteEvents() {
        let headset = MicrophoneRouting.Device(id: 7, name: "AirBuds", transport: kAudioDeviceTransportTypeBluetooth, uid: "airbuds")
        XCTAssertFalse(MicrophoneRouting.shouldReopen(.pinned(uid: "airbuds"), default: headset, chosen: nil))
    }

    func testRouteChangeRestartsBackOffAfterThreeInAMinute() {
        var limiter = MicrophoneRestartLimiter()
        let start = Date()
        XCTAssertTrue(limiter.allowRestart(now: start))
        XCTAssertTrue(limiter.allowRestart(now: start.addingTimeInterval(3)))
        XCTAssertTrue(limiter.allowRestart(now: start.addingTimeInterval(6)))
        XCTAssertFalse(limiter.allowRestart(now: start.addingTimeInterval(9)))
        XCTAssertTrue(limiter.allowRestart(now: start.addingTimeInterval(61)))
    }

    /// A Bluetooth headset reconfigures the engine each time its microphone is
    /// opened; restarting on every such event looped forever.
    func testEngineReconfigurationKeepsAHealthyRunningMicrophone() {
        XCTAssertFalse(MicrophoneRecoveryPolicy.engineChangeNeedsRestart(engineIsRunning: true, secondsSinceLastFrame: 0.1))
        // The engine stopped itself, or audio stopped arriving: reopen.
        XCTAssertTrue(MicrophoneRecoveryPolicy.engineChangeNeedsRestart(engineIsRunning: false, secondsSinceLastFrame: 0.1))
        XCTAssertTrue(MicrophoneRecoveryPolicy.engineChangeNeedsRestart(engineIsRunning: true, secondsSinceLastFrame: 3))
    }

    func testRefusedRestartsWaitLongerEachTimeUpToEightSeconds() {
        let waits = (1...6).map { MicrophoneRecoveryPolicy.backoff(streak: $0) }
        XCTAssertEqual(waits, [4, 8, 8, 8, 8, 8])
    }

    // MARK: Reopen decision

    private func device(_ id: UInt32, _ uid: String, _ transport: UInt32) -> MicrophoneRouting.Device {
        MicrophoneRouting.Device(id: id, name: uid, transport: transport, uid: uid)
    }

    func testAHeadsetConnectingWhileFollowingTheDefaultReopensOnTheBuiltInMic() {
        let builtInDevice = device(3, "builtin", kAudioDeviceTransportTypeBuiltIn)
        let headset = device(7, "headset", kAudioDeviceTransportTypeBluetooth)
        let chosen = MicrophoneRouting.preferredInput(default: headset, available: [headset, builtInDevice], avoidBluetooth: true)
        XCTAssertTrue(MicrophoneRouting.shouldReopen(.followingDefault(uid: "builtin"), default: headset, chosen: chosen))
    }

    func testAHeadsetComingAndGoingLeavesTheBuiltInMicAlone() {
        let builtInDevice = device(3, "builtin", kAudioDeviceTransportTypeBuiltIn)
        let headset = device(7, "headset", kAudioDeviceTransportTypeBluetooth)
        // Pinned to the built-in mic: the default flipping either way changes nothing.
        XCTAssertFalse(MicrophoneRouting.shouldReopen(.pinned(uid: "builtin"), default: headset, chosen: builtInDevice))
        // Headset gone: the default is the built-in mic again, which is open already.
        XCTAssertFalse(MicrophoneRouting.shouldReopen(.pinned(uid: "builtin"), default: builtInDevice, chosen: nil))
    }

    func testAWiredHeadsetPluggedInWhilePinnedToTheBuiltInMicIsPickedUp() {
        let wired = device(9, "wired", kAudioDeviceTransportTypeUSB)
        XCTAssertTrue(MicrophoneRouting.shouldReopen(.pinned(uid: "builtin"), default: wired, chosen: nil))
        XCTAssertFalse(MicrophoneRouting.shouldReopen(.followingDefault(uid: "wired"), default: wired, chosen: nil))
    }

    func testAPickedMicrophoneBeingUnpluggedOrReplugged() {
        let usbDevice = device(9, "usb", kAudioDeviceTransportTypeUSB)
        let builtInDevice = device(3, "builtin", kAudioDeviceTransportTypeBuiltIn)
        // Unplugged: the choice falls back to the default, which is not what is open.
        XCTAssertTrue(MicrophoneRouting.shouldReopen(.pinned(uid: "usb"), default: builtInDevice, chosen: nil))
        // Plugged back in mid-meeting: the picked mic is chosen again.
        XCTAssertTrue(MicrophoneRouting.shouldReopen(.followingDefault(uid: "builtin"), default: builtInDevice, chosen: usbDevice))
        XCTAssertFalse(MicrophoneRouting.shouldReopen(.pinned(uid: "usb"), default: builtInDevice, chosen: usbDevice))
    }

    func testNoDefaultInputMidSwitchDoesNotTriggerAReopen() {
        XCTAssertFalse(MicrophoneRouting.shouldReopen(.followingDefault(uid: "builtin"), default: nil, chosen: nil))
    }

    func testLostPermissionNeverOpensAnAlertWhileStealthIsOn() {
        XCTAssertEqual(MicrophonePermissionNotice.style(stealth: true), .overlayBanner)
        XCTAssertEqual(MicrophonePermissionNotice.style(stealth: false), .systemAlert)
    }

    func testStealthDefaultsToOnWhenNeverSet() {
        let key = "isStealthMode"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { saved.map { UserDefaults.standard.set($0, forKey: key) } ?? UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(MicrophonePermissionNotice.isStealthOn)
        UserDefaults.standard.set(false, forKey: key)
        XCTAssertFalse(MicrophonePermissionNotice.isStealthOn)
    }

    // MARK: Settings label

    func testConnectedHeadsetStaysSelectedWhileTheMacMicRecords() {
        let builtInDevice = device(3, "MacBook Pro Microphone", kAudioDeviceTransportTypeBuiltIn)
        let headset = device(7, "Oraimo AirBuds 4", kAudioDeviceTransportTypeBluetooth)
        let chosen = MicrophoneRouting.preferredInput(default: headset, available: [headset, builtInDevice], avoidBluetooth: true)
        let summary = MicrophoneRouting.summary(default: headset, available: [headset, builtInDevice], chosen: chosen, pickedUID: nil)
        XCTAssertEqual(summary, .init(selected: "Oraimo AirBuds 4", recordingInstead: "MacBook Pro Microphone"))
    }

    func testNoNoteWhenTheSelectedMicrophoneIsTheOneRecording() {
        let builtInDevice = device(3, "MacBook Pro Microphone", kAudioDeviceTransportTypeBuiltIn)
        let usbDevice = device(9, "USB Mic", kAudioDeviceTransportTypeUSB)
        XCTAssertEqual(MicrophoneRouting.summary(default: builtInDevice, available: [builtInDevice], chosen: nil, pickedUID: nil),
                       .init(selected: "MacBook Pro Microphone", recordingInstead: nil))
        XCTAssertEqual(MicrophoneRouting.summary(default: builtInDevice, available: [builtInDevice, usbDevice], chosen: usbDevice, pickedUID: "USB Mic"),
                       .init(selected: "USB Mic", recordingInstead: nil), "a picked mic is selected and recorded")
    }

    func testHeadphonesAreBluetoothOrTheJackSource() {
        XCTAssertTrue(OutputRouting.isHeadphones(transport: kAudioDeviceTransportTypeBluetooth, dataSource: nil))
        XCTAssertTrue(OutputRouting.isHeadphones(transport: kAudioDeviceTransportTypeBuiltIn, dataSource: OutputRouting.headphonesDataSource))
        XCTAssertFalse(OutputRouting.isHeadphones(transport: kAudioDeviceTransportTypeBuiltIn, dataSource: 0x7370_6B72 /* 'spkr' */))
        XCTAssertFalse(OutputRouting.isHeadphones(transport: kAudioDeviceTransportTypeBuiltIn, dataSource: nil))
        XCTAssertFalse(OutputRouting.isHeadphones(transport: kAudioDeviceTransportTypeUSB, dataSource: nil))
    }

    func testRecoveryRetriesQuicklyThenSlowlyThenStops() {
        XCTAssertEqual(MicrophoneRecoveryPolicy.delay(forAttempt: 1), 1)
        XCTAssertEqual(MicrophoneRecoveryPolicy.delay(forAttempt: 4), 8)
        XCTAssertEqual(MicrophoneRecoveryPolicy.delay(forAttempt: 10), 15)
        XCTAssertNil(MicrophoneRecoveryPolicy.delay(forAttempt: 11))
        XCTAssertNil(MicrophoneRecoveryPolicy.delay(forAttempt: 0))
    }

    func testDeviceListingReadsRealHardware() {
        // No audio is opened; this only checks the Core Audio queries.
        let devices = MicrophoneRouting.inputDevices()
        print("inputs:", devices.map { "\($0.name) bt=\($0.isBluetooth) builtIn=\($0.isBuiltIn)" },
              "default:", MicrophoneRouting.defaultInputDevice()?.name ?? "none",
              "effective:", MicrophoneRouting.effectiveInputName ?? "none")
        XCTAssertTrue(devices.allSatisfy { !$0.name.isEmpty })
    }
}

final class MicrophoneChannelSelectorTests: XCTestCase {
    private func interleave(_ channels: [[Float]]) -> [Float] {
        (0..<channels[0].count).flatMap { frame in channels.map { $0[frame] } }
    }

    func testTheLoudestCapsuleIsUsedNotTheAverage() {
        let speech: [Float] = (0..<480).map { sin(Float($0) / 5) * 0.16 }
        let quiet = speech.map { $0 * 0.05 }
        let frames = interleave([quiet, speech, quiet.map { -$0 }])
        var selector = MicrophoneChannelSelector()
        let channel = selector.select(frames, channels: 3)
        XCTAssertEqual(channel, 1)
        XCTAssertEqual(MicrophoneChannelSelector.extract(channel, from: frames, channels: 3), speech)
    }

    func testChoiceHoldsAgainstSmallDifferences() {
        var selector = MicrophoneChannelSelector()
        let a: [Float] = Array(repeating: 0.10, count: 256)
        _ = selector.select(interleave([a, a.map { $0 * 0.5 }]), channels: 2)
        XCTAssertEqual(selector.current, 0)
        // 1.2x louder is not enough to switch.
        _ = selector.select(interleave([a, a.map { $0 * 1.2 }]), channels: 2)
        XCTAssertEqual(selector.current, 0)
    }
}

/// The picked microphone and the above-the-room level scale (shared core).
final class MicrophonePickAndLevelTests: XCTestCase {
    private let builtIn = MicrophoneRouting.Device(id: 1, name: "MacBook Pro Microphone", transport: kAudioDeviceTransportTypeBuiltIn, uid: "builtin")
    private let usb = MicrophoneRouting.Device(id: 2, name: "Yeti", transport: kAudioDeviceTransportTypeUSB, uid: "usb")

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: MicrophoneRouting.pickedMicrophoneKey)
    }

    func testAPickedMicrophoneIsRecordedWhileConnected() {
        MicrophoneRouting.pickedUID = "usb"
        XCTAssertEqual(MicrophoneRouting.chosenDevice(default: builtIn, available: [builtIn, usb]), usb)
        XCTAssertNil(MicrophoneRouting.chosenDevice(default: builtIn, available: [builtIn]),
                     "unplugged: back to the default, choice kept")
        XCTAssertEqual(MicrophoneRouting.pickedUID, "usb")
        MicrophoneRouting.pickedUID = nil
        XCTAssertNil(MicrophoneRouting.chosenDevice(default: builtIn, available: [builtIn, usb]))
    }

    func testPickingPostsSoALiveMeetingReopensTheMicrophone() {
        let posted = expectation(forNotification: MicrophoneRouting.pickedMicrophoneChanged, object: nil)
        MicrophoneRouting.pickedUID = "usb"
        wait(for: [posted], timeout: 1)
    }

    func testAFanDoesNotLightTheBarButAVoiceDoes() {
        let meter = SpeechLevelMeter()
        var reading = meter.push(rms: 0.025, seconds: 0.1) // about -32 dB, a loud fan
        for _ in 0..<30 { reading = meter.push(rms: 0.025, seconds: 0.1) }
        XCTAssertEqual(reading.level, 0)
        XCTAssertFalse(reading.isSpeech)
        for _ in 0..<5 { reading = meter.push(rms: 0.25, seconds: 0.1) } // -12 dB voice
        XCTAssertGreaterThan(reading.level, 0.5)
        XCTAssertTrue(reading.isSpeech)
    }
}
