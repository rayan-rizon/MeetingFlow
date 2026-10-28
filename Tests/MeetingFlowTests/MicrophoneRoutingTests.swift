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

    func testRouteChangeRestartsBackOffAfterThreeInAMinute() {
        var limiter = MicrophoneRestartLimiter()
        let start = Date()
        XCTAssertTrue(limiter.allowRestart(now: start))
        XCTAssertTrue(limiter.allowRestart(now: start.addingTimeInterval(3)))
        XCTAssertTrue(limiter.allowRestart(now: start.addingTimeInterval(6)))
        XCTAssertFalse(limiter.allowRestart(now: start.addingTimeInterval(9)))
        XCTAssertTrue(limiter.allowRestart(now: start.addingTimeInterval(61)))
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
