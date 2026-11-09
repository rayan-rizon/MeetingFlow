import AppKit
import AVFoundation
import MeetingFlowCore
import SwiftUI

/// A short, self-contained microphone check for Settings: which input macOS
/// will use, and a live level so the user can see it hears them before a
/// meeting rather than discovering silence during one.
///
/// It runs its own engine only while no meeting is listening, reads channel 0
/// of whatever format the device delivers (no conversion, so multi-channel
/// inputs cannot zero it), and stops itself after a few seconds. The bar shows
/// sound above the room's background (`level_meter.rs`), so a fan reads empty.
@MainActor
final class MicrophoneTestMeter: ObservableObject {
    @Published private(set) var level: Float = 0
    @Published private(set) var isRunning = false
    @Published private(set) var heardSpeech = false

    private let meter = SpeechLevelMeter()
    private var engine: AVAudioEngine?
    private var deviceCapture: DeviceMicrophoneCapture?
    private var stopTask: Task<Void, Never>?

    static let testDuration: Duration = .seconds(6)

    private let hasInputDevice: () -> Bool
    /// Replaces the built-in engine start; set only by tests.
    private let startEngine: ((MicrophoneTestMeter) throws -> Void)?

    init(hasInputDevice: @escaping () -> Bool = { MicrophoneRouting.defaultInputDevice() != nil },
         startEngine: ((MicrophoneTestMeter) throws -> Void)? = nil) {
        self.hasInputDevice = hasInputDevice
        self.startEngine = startEngine
    }

    /// The input macOS routes to apps by default, e.g. "MacBook Pro Microphone".
    static var currentInputName: String? {
        MicrophoneRouting.effectiveInputName ?? AVCaptureDevice.default(for: .audio)?.localizedName
    }

    private func show(rms: Float, seconds: Float) {
        guard isRunning else { return }
        let reading = meter.push(rms: rms, seconds: seconds)
        level = reading.level
        if reading.isSpeech { heardSpeech = true }
    }

    func start() {
        guard !isRunning else { return }
        // No microphone at all (a Mac mini with nothing plugged in): opening the
        // engine would raise an Objective-C exception, so do not touch it.
        guard hasInputDevice() else { return }
        heardSpeech = false
        meter.reset()
        // Test the microphone a meeting would actually use, the same way:
        // opening a Bluetooth headset's mic here would cut its playback too.
        if startEngine == nil,
           let device = MicrophoneRouting.preferredDevice(),
           let capture = DeviceMicrophoneCapture(deviceUID: device.uid, handler: { [weak self] samples, frames, channels, rate, _ in
               var loudest: Float = 0
               for channel in 0..<channels {
                   var sum: Float = 0
                   var index = channel
                   for _ in 0..<frames { sum += samples[index] * samples[index]; index += channels }
                   loudest = max(loudest, (sum / Float(frames)).squareRoot())
               }
               let seconds = Float(frames) / Float(max(rate, 1))
               Task { @MainActor [weak self] in self?.show(rms: loudest, seconds: seconds) }
           }) {
            capture.start()
            deviceCapture = capture
            beginRunning()
            return
        }
        do {
            // AVAudioEngine raises Objective-C exceptions for an unusable input;
            // `SafeAudioEngine` turns them into an error.
            try SafeAudioEngine.perform { try (startEngine ?? { try $0.startBuiltInEngine() })(self) }
        } catch {
            AppLogger.audio.info("Microphone test unavailable: \(error.localizedDescription, privacy: .public)")
            engine = nil
            return
        }
        beginRunning()
    }

    private func startBuiltInEngine() throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw AppError.audioInputUnavailable }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let samples = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            var sum: Float = 0
            for index in 0..<count { sum += samples[index] * samples[index] }
            let rms = (sum / Float(count)).squareRoot()
            let seconds = Float(count) / Float(format.sampleRate)
            Task { @MainActor [weak self] in self?.show(rms: rms, seconds: seconds) }
        }

        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
    }

    private func beginRunning() {
        isRunning = true
        stopTask?.cancel()
        stopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.testDuration)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        stopTask?.cancel()
        stopTask = nil
        if let engine {
            try? SafeAudioEngine.perform {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            }
        }
        engine = nil
        deviceCapture?.stop()
        deviceCapture = nil
        isRunning = false
        level = 0
    }
}

/// A level fed while a meeting already owns the device (the published RMS
/// from capture), on the same above-the-room scale as the tests.
@MainActor
final class LiveLevelMeter: ObservableObject {
    @Published private(set) var level: Float = 0
    private let meter = SpeechLevelMeter()
    private var last = Date()

    func feed(rms: Float) {
        let now = Date()
        let seconds = Float(min(now.timeIntervalSince(last), 1))
        last = now
        level = meter.push(rms: rms, seconds: seconds).level
    }
}

/// Checks that the other side of a meeting can be heard: plays a short sound
/// and listens to the speaker output the way a meeting does, so a wrong output
/// device or a missing permission shows before the call instead of during it.
@MainActor
final class SpeakerTestMeter: ObservableObject {
    enum Outcome: Equatable { case none, heard, silent, noPermission }

    @Published private(set) var level: Float = 0
    @Published private(set) var isRunning = false
    @Published private(set) var outcome: Outcome = .none

    private let meter = SpeechLevelMeter()
    /// Stops the tap (macOS 14.2+, so it is held as a closure).
    private var stopSession: (() -> Void)?
    private var task: Task<Void, Never>?
    private var heard = false
    private var last = Date()

    func start() {
        guard !isRunning else { return }
        meter.reset()
        heard = false
        outcome = .none
        last = Date()
        guard #available(macOS 14.2, *) else {
            outcome = .noPermission
            return
        }
        let session = SystemAudioTapSession(
            hearsOwnAudio: true,
            onSamples: { [weak self] samples, _ in
                guard !samples.isEmpty else { return }
                var sum: Float = 0
                for sample in samples { sum += sample * sample }
                let rms = (sum / Float(samples.count)).squareRoot()
                Task { @MainActor [weak self] in self?.show(rms: rms) }
            },
            onOutput: {},
            onInterrupted: {}
        )
        do {
            try session.start()
        } catch {
            outcome = .noPermission
            return
        }
        stopSession = { session.stop() }
        isRunning = true
        task = Task { @MainActor [weak self] in
            // Three chimes over three seconds, then the verdict.
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(400))
                NSSound(named: "Glass")?.play()
                try? await Task.sleep(for: .milliseconds(600))
            }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    private func show(rms: Float) {
        guard isRunning else { return }
        let now = Date()
        let seconds = Float(min(now.timeIntervalSince(last), 1))
        last = now
        let reading = meter.push(rms: rms, seconds: seconds)
        level = reading.level
        if reading.isSpeech { heard = true }
    }

    private func finish() {
        outcome = heard ? .heard : .silent
        stop()
    }

    func stop() {
        task?.cancel()
        task = nil
        stopSession?()
        stopSession = nil
        isRunning = false
        level = 0
    }
}

/// Ten segments, lit from the left as the level rises.
struct MicrophoneLevelBar: View {
    let level: Float
    var label = "Microphone level"

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<10, id: \.self) { index in
                let lit = level >= Float(index + 1) / 10
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(lit ? Color.statusSuccess : Color.primary.opacity(0.12))
                    .frame(width: 5, height: 10)
            }
        }
        .animation(.easeOut(duration: 0.08), value: level)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}
