import AVFoundation
import SwiftUI

/// A short, self-contained microphone check for Settings: which input macOS
/// will use, and a live level so the user can see it hears them before a
/// meeting rather than discovering silence during one.
///
/// It runs its own engine only while no meeting is listening, reads channel 0
/// of whatever format the device delivers (no conversion, so multi-channel
/// inputs cannot zero it), and stops itself after a few seconds.
@MainActor
final class MicrophoneTestMeter: ObservableObject {
    @Published private(set) var level: Float = 0
    @Published private(set) var isRunning = false
    @Published private(set) var heardSpeech = false

    private var engine: AVAudioEngine?
    private var stopTask: Task<Void, Never>?

    static let testDuration: Duration = .seconds(6)

    /// The input macOS routes to apps by default, e.g. "MacBook Pro Microphone".
    static var currentInputName: String? {
        AVCaptureDevice.default(for: .audio)?.localizedName
    }

    func start() {
        guard !isRunning else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return }

        heardSpeech = false
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let samples = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            var sum: Float = 0
            for index in 0..<count { sum += samples[index] * samples[index] }
            let rms = (sum / Float(count)).squareRoot()
            // Roughly -50 dB → 0, -10 dB → 1: speech fills most of the bar.
            let db = 20 * log10(max(rms, 0.000_01))
            let normalized = min(1, max(0, (db + 50) / 40))
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.level = normalized
                if normalized > 0.45 { self.heardSpeech = true }
            }
        }

        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return
        }
        self.engine = engine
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
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        isRunning = false
        level = 0
    }
}

/// Ten segments, lit from the left as the level rises.
struct MicrophoneLevelBar: View {
    let level: Float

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
        .accessibilityLabel("Microphone level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}
