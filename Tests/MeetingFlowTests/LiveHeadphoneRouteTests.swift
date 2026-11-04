import AVFoundation
import CoreAudio
import Foundation
import XCTest
@testable import MeetingFlow

/// Plugs headphones in and out of a running capture, on real hardware.
///
/// Skipped unless `RUN_LIVE_AUDIO_ROUTE_TESTS=1`, and unless a Bluetooth
/// headset is connected. It changes the Mac's default input and output device
/// the way connecting a headset does, plays a quiet tone, and puts the original
/// devices back afterwards.
///
///     RUN_LIVE_AUDIO_ROUTE_TESTS=1 swift test --filter LiveHeadphoneRouteTests
@MainActor
final class LiveHeadphoneRouteTests: XCTestCase {
    private var original: (input: AudioDeviceID, output: AudioDeviceID, system: AudioDeviceID)?
    private var tone: Process?

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RUN_LIVE_AUDIO_ROUTE_TESTS"] == "1",
                          "Set RUN_LIVE_AUDIO_ROUTE_TESTS=1 to run on real audio hardware")
        try XCTSkipUnless(Hardware.headset != nil, "No Bluetooth headset with input and output is connected")
        try XCTSkipUnless(Hardware.builtInMic != nil && Hardware.builtInSpeakers != nil, "No built-in audio devices")
        original = (Hardware.defaultDevice(kAudioHardwarePropertyDefaultInputDevice),
                    Hardware.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice),
                    Hardware.defaultDevice(kAudioHardwarePropertyDefaultSystemOutputDevice))
    }

    override func tearDown() {
        tone?.terminate()
        if let original {
            Hardware.setDefault(kAudioHardwarePropertyDefaultInputDevice, original.input)
            Hardware.setDefault(kAudioHardwarePropertyDefaultOutputDevice, original.output)
            Hardware.setDefault(kAudioHardwarePropertyDefaultSystemOutputDevice, original.system)
        }
    }

    // MARK: Microphone

    /// The meeting started on the Mac's own devices; the headset connects.
    func testMicrophoneKeepsFlowingWhenAHeadsetConnects() async throws {
        try await assertMicrophoneSurvives(startingOn: .builtIn, thenSwitchingTo: .headset)
    }

    /// The meeting started with the headset on; it is taken off / disconnects.
    func testMicrophoneKeepsFlowingWhenAHeadsetDisconnects() async throws {
        try await assertMicrophoneSurvives(startingOn: .headset, thenSwitchingTo: .builtIn)
    }

    /// Connect, disconnect, connect again, as a headset that cuts in and out.
    func testMicrophoneSurvivesAHeadsetThatKeepsReconnecting() async throws {
        let counter = try await startMicrophone(on: .builtIn)
        for target in [Route.headset, .builtIn, .headset] {
            Hardware.route(target)
            try await Task.sleep(nanoseconds: 4_000_000_000)
        }
        try await assertFlowing(counter, over: 5, "after repeated reconnects")
        counter.service.stopCapture()
    }

    private func assertMicrophoneSurvives(startingOn start: Route, thenSwitchingTo end: Route) async throws {
        let counter = try await startMicrophone(on: start)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertGreaterThan(counter.chunks, 0, "no audio at all before the route change")

        let before = counter.chunks
        Hardware.route(end)
        // Within this window the capture must have recovered and be delivering.
        try await assertFlowing(counter, over: 14, "after switching to \(end)")
        XCTAssertGreaterThan(counter.chunks, before)
        counter.service.stopCapture()
    }

    /// Audio must be arriving at the end of `seconds`, not merely at some point.
    private func assertFlowing(_ counter: MicrophoneCounter, over seconds: Int, _ message: String,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        var timeline: [Int] = []
        var last = counter.chunks
        for _ in 0..<seconds {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            timeline.append(counter.chunks - last)
            last = counter.chunks
        }
        print("🎧 chunks per second \(message): \(timeline)")
        XCTAssertGreaterThanOrEqual(timeline.suffix(3).reduce(0, +), 5,
                                    "microphone is not delivering \(message): \(timeline)", file: file, line: line)
    }

    private func startMicrophone(on route: Route) async throws -> MicrophoneCounter {
        Hardware.route(route)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let service = AudioCaptureService()
        let granted = await service.requestMicrophonePermission()
        try XCTSkipUnless(granted, "Microphone permission is not granted to the test process")
        let counter = MicrophoneCounter(service: service)
        try await service.startCapture()
        return counter
    }

    // MARK: Speaker

    /// The tap must notice each output change and, once rebuilt, hear the tone.
    /// Hearing needs the System Audio Recording grant, which the test process
    /// may not have; noticing the change does not.
    @available(macOS 14.2, *)
    func testSpeakerCaptureFollowsTheHeadset() async throws {
        let canHear = await SystemAudioTapPermission.current() == .granted
        Hardware.route(.builtIn)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        tone = try Hardware.playTone(seconds: 90)

        let hearing = SpeakerCounter()
        var session = try Self.openTap(hearing)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        if canHear { XCTAssertGreaterThan(hearing.loudSamples, 0, "tap hears nothing on the built-in speakers") }

        for target in [Route.headset, .builtIn, .headset] {
            hearing.reset()
            Hardware.route(target)
            // What `MeetingPipeline` does: notice the interruption, wait, rebuild.
            let deadline = Date().addingTimeInterval(8)
            while !hearing.wasInterrupted, Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
            XCTAssertTrue(hearing.wasInterrupted, "tap never noticed the output change to \(target)")
            session.stop()
            try await Task.sleep(nanoseconds: 500_000_000)
            hearing.reset()
            session = try Self.openTap(hearing)
            try await Task.sleep(nanoseconds: 2_500_000_000)
            XCTAssertFalse(hearing.wasInterrupted, "a rebuilt tap should be bound to the current output")
            if canHear { XCTAssertGreaterThan(hearing.loudSamples, 0, "tap hears nothing after switching to \(target)") }
        }
        session.stop()
    }

    @available(macOS 14.2, *)
    private static func openTap(_ hearing: SpeakerCounter) throws -> SystemAudioTapSession {
        let session = SystemAudioTapSession(
            onSamples: { samples, _ in hearing.add(samples) },
            onOutput: {},
            onInterrupted: { hearing.interrupted() })
        try session.start()
        return session
    }
}

// MARK: - Helpers

private enum Route: CustomStringConvertible {
    case builtIn, headset
    var description: String { self == .builtIn ? "built-in" : "headset" }
}

private final class MicrophoneCounter: @unchecked Sendable {
    let service: AudioCaptureService
    private let lock = NSLock()
    private var count = 0
    private var subscription: Any?

    init(service: AudioCaptureService) {
        self.service = service
        subscription = EventBus.shared.subscribeToAudioChunks { [weak self] _ in
            guard let self else { return }
            self.lock.lock(); self.count += 1; self.lock.unlock()
        }
    }
    var chunks: Int { lock.lock(); defer { lock.unlock() }; return count }
}

private final class SpeakerCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var loud = 0
    private var interruptions = 0
    func add(_ samples: [Float]) {
        let peak = samples.lazy.map(abs).max() ?? 0
        lock.lock(); if peak > 0.001 { loud += samples.count }; lock.unlock()
    }
    func interrupted() { lock.lock(); interruptions += 1; lock.unlock() }
    func reset() { lock.lock(); loud = 0; interruptions = 0; lock.unlock() }
    var loudSamples: Int { lock.lock(); defer { lock.unlock() }; return loud }
    var wasInterrupted: Bool { lock.lock(); defer { lock.unlock() }; return interruptions > 0 }
}

private enum Hardware {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID {
        var a = address(selector); var id = AudioDeviceID(0); var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }

    static func setDefault(_ selector: AudioObjectPropertySelector, _ id: AudioDeviceID) {
        var a = address(selector); var value = id
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &value)
    }

    private static func hasStreams(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Bool {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope); var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16); defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return false }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
            .contains { $0.mNumberChannels > 0 }
    }

    private static func all() -> [AudioDeviceID] {
        var a = address(kAudioHardwarePropertyDevices); var size: UInt32 = 0
        AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size)
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids)
        return ids
    }

    private static func transport(_ id: AudioDeviceID) -> UInt32 {
        var a = address(kAudioDevicePropertyTransportType); var value: UInt32 = 0; var size: UInt32 = 4
        AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value)
        return value
    }

    private static func isBluetooth(_ id: AudioDeviceID) -> Bool {
        MicrophoneRouting.isBluetooth(transport: transport(id))
    }

    static var builtInMic: AudioDeviceID? {
        all().first { transport($0) == kAudioDeviceTransportTypeBuiltIn && hasStreams($0, kAudioDevicePropertyScopeInput) }
    }
    static var builtInSpeakers: AudioDeviceID? {
        all().first { transport($0) == kAudioDeviceTransportTypeBuiltIn && hasStreams($0, kAudioDevicePropertyScopeOutput) }
    }
    static var headset: (input: AudioDeviceID, output: AudioDeviceID)? {
        let bluetooth = all().filter(isBluetooth)
        guard let input = bluetooth.first(where: { hasStreams($0, kAudioDevicePropertyScopeInput) }),
              let output = bluetooth.first(where: { hasStreams($0, kAudioDevicePropertyScopeOutput) }) else { return nil }
        return (input, output)
    }

    /// Makes the chosen devices the system defaults, as connecting a headset does.
    static func route(_ route: Route) {
        let input: AudioDeviceID, output: AudioDeviceID
        switch route {
        case .builtIn: (input, output) = (builtInMic!, builtInSpeakers!)
        case .headset: (input, output) = (headset!.input, headset!.output)
        }
        setDefault(kAudioHardwarePropertyDefaultOutputDevice, output)
        setDefault(kAudioHardwarePropertyDefaultSystemOutputDevice, output)
        setDefault(kAudioHardwarePropertyDefaultInputDevice, input)
    }

    /// A quiet 440 Hz tone played by a separate process, so the tap hears it.
    static func playTone(seconds: Int) throws -> Process {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("route-tone.caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let frames = AVAudioFrameCount(44_100 * 2)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) { buffer.floatChannelData![0][i] = 0.08 * sinf(Float(i) * 2 * .pi * 440 / 44_100) }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "end=$((SECONDS+\(seconds))); while [ $SECONDS -lt $end ]; do /usr/bin/afplay '\(url.path)'; done"]
        try process.run()
        return process
    }
}
