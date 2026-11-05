#if DEBUG
import AppKit
import AVFoundation
import Combine
import Foundation

/// Development-only: plays a scripted meeting through the real audio pipeline.
///
/// `meetingflow://debug/replay?mic=START|GAIN|TEXT&sys=START|GAIN|TEXT…` speaks
/// each line with the system voice, places it on the microphone or speaker
/// timeline, and publishes both timelines as the capture services would
/// (0.3s chunks, in real time) while real capture is muted. A mic line at low
/// gain that repeats a sys line is loudspeaker bleed. Everything the candidate
/// lane does is logged at notice level under "🧪 replay" so `log show` keeps it.
@MainActor
final class DebugAudioReplay {
    static let shared = DebugAudioReplay()

    /// Read by the capture services on their own queues.
    nonisolated(unsafe) static var isActive = false

    struct Line {
        let isMic: Bool
        let start: Double
        let gain: Float
        let text: String
    }

    private var synthesizer: AVSpeechSynthesizer?
    private var cancellables = Set<AnyCancellable>()
    private var task: Task<Void, Never>?

    static func parse(_ url: URL) -> [Line] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.compactMap { item in
            guard item.name == "mic" || item.name == "sys", let value = item.value else { return nil }
            let parts = value.split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count == 3, let start = Double(parts[0]), let gain = Float(parts[1]) else { return nil }
            return Line(isMic: item.name == "mic", start: start, gain: gain, text: parts[2])
        }
    }

    /// `begin=1` starts the meeting only after the voices are synthesized, so
    /// speech overlaps the lanes connecting, as on a real first sentence.
    static func startsMeeting(_ url: URL) -> Bool {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains { $0.name == "begin" && $0.value == "1" } == true
    }

    /// `micfloor=RMS` lays steady room noise under the whole microphone
    /// timeline, loud enough that the voice detector never goes quiet (live
    /// test: a mic reading 0.2–0.5 RMS between sentences).
    static func micNoiseFloor(_ url: URL) -> Float {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "micfloor" }?.value.flatMap(Float.init) ?? 0
    }

    /// `echo=GAIN|DELAY` copies the whole speaker timeline onto the microphone,
    /// as a loudspeaker playing the meeting into the room does: the same audio,
    /// quieter and a little late, not a second voice reading the same words.
    static func speakerEcho(_ url: URL) -> (gain: Float, delay: Double)? {
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "echo" })?.value else { return nil }
        let parts = value.split(separator: "|").compactMap { Double($0) }
        guard let gain = parts.first else { return nil }
        return (Float(gain), parts.count > 1 ? parts[1] : 0.05)
    }

    /// Low-passed noise: its zero-crossing rate sits in the detector's speech
    /// band, as a fan or a hiss picked up by a hot mic does.
    private static func roomNoise(count: Int, rms: Float) -> [Float] {
        var level: Float = 0
        var noise = (0..<count).map { _ -> Float in
            level = 0.9 * level + Float.random(in: -1...1)
            return level
        }
        let current = STTService.computeRMS(.init(samples: noise))
        guard current > 0 else { return noise }
        for i in noise.indices { noise[i] *= rms / current }
        return noise
    }

    func run(
        _ lines: [Line],
        startMeeting: Bool = false,
        micFloor: Float = 0,
        echo: (gain: Float, delay: Double)? = nil
    ) {
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            var mic: [Float] = []
            var sys: [Float] = []
            for line in lines {
                // "~noise" is a burst the VAD hears as speech but holds no words
                // (a cough, a chair): 0.9s of noise.
                let samples = line.text == "~noise"
                    ? (0..<Int(0.9 * AppConfig.audioSampleRate)).map { _ in Float.random(in: -0.15...0.15) }
                    : await self.synthesize(line.text, voiceIndex: line.isMic ? 0 : 1)
                let offset = Int(line.start * AppConfig.audioSampleRate)
                if line.isMic { Self.mix(samples, gain: line.gain, at: offset, into: &mic) }
                else { Self.mix(samples, gain: line.gain, at: offset, into: &sys) }
                let rms = STTService.computeRMS(.init(samples: samples))
                AppLogger.stt.notice("🧪 replay rms=\(rms * line.gain, privacy: .public) peak=\((samples.map(abs).max() ?? 0) * line.gain, privacy: .public)")
                AppLogger.stt.notice("🧪 replay line \(line.isMic ? "MIC" : "SYS", privacy: .public) @\(line.start, privacy: .public)s ×\(line.gain, privacy: .public) \(String(format: "%.2f", Double(samples.count) / AppConfig.audioSampleRate), privacy: .public)s: \(line.text, privacy: .public)")
            }
            if let echo {
                Self.mix(sys, gain: echo.gain, at: Int(echo.delay * AppConfig.audioSampleRate), into: &mic)
                AppLogger.stt.notice("🧪 replay speaker echo on mic ×\(echo.gain, privacy: .public) +\(echo.delay, privacy: .public)s")
            }
            let tail = Int(8 * AppConfig.audioSampleRate)
            let total = max(mic.count, sys.count) + tail
            mic += [Float](repeating: 0, count: total - mic.count)
            sys += [Float](repeating: 0, count: total - sys.count)
            if micFloor > 0 {
                for (i, sample) in Self.roomNoise(count: mic.count, rms: micFloor).enumerated() { mic[i] += sample }
                AppLogger.stt.notice("🧪 replay mic noise floor rms=\(micFloor, privacy: .public)")
            }
            if startMeeting, let delegate = NSApp.delegate as? AppDelegate {
                guard await delegate.meetingPipeline.start() else { return }
            }
            await self.stream(mic: mic, sys: sys)
        }
    }

    /// Replays one of our paired recordings under the app's diagnostic folder.
    /// Both lanes use identical samples across providers and before/after DSP.
    func runRecording(_ name: String, startMeeting: Bool = false) {
        guard PCMReplayRecording.isValidName(name),
              let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        task?.cancel()
        task = Task { [weak self] in
            let folder = downloads.appendingPathComponent("meetingflow-aec-debug").appendingPathComponent(name)
            let recording = await Task.detached(priority: .utility) { PCMReplayRecording.load(from: folder) }.value
            guard let self, !Task.isCancelled, let recording else {
                AppLogger.stt.notice("🧪 recording rejected or cancelled")
                return
            }
            if startMeeting, let delegate = NSApp.delegate as? AppDelegate {
                guard await delegate.meetingPipeline.start() else { return }
            }
            // Each recorded A/B case starts with the same uncalibrated room.
            STTService.shared.attribution.reset()
            AppLogger.stt.notice("🧪 recording name=\(name, privacy: .public)")
            await self.stream(mic: recording.microphone, sys: recording.system)
        }
    }

    /// `meetingflow://debug/watch?seconds=N`: logs what the overlay shows during
    /// a real meeting (real mic and speakers), ten times a second: the You live
    /// row as displayed, the speaker's live row, and every bubble added to or
    /// removed from the transcript, so a line that flashes and vanishes is seen.
    func watch(seconds: Double, recordTo directory: URL? = nil) {
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            self.observe()
            if let directory { self.record(to: directory) }
            let stt = STTService.shared
            let started = Date()
            var lastYou = "", lastSpeaker = "", lastHistory: [String] = []
            AppLogger.stt.notice("🧪 watch START \(seconds, privacy: .public)s")
            while Date().timeIntervalSince(started) < seconds, !Task.isCancelled {
                let t = String(format: "%.2f", Date().timeIntervalSince(started))
                let hidden = stt.isCandidateLiveTranscriptSuppressed
                let you = hidden ? "" : stt.partialTranscript
                if you != lastYou {
                    lastYou = you
                    AppLogger.stt.notice("🧪 watch t=\(t, privacy: .public) YOU-LIVE \"\(you, privacy: .public)\" raw=\"\(stt.partialTranscript, privacy: .public)\"")
                }
                if stt.speakerPartialTranscript != lastSpeaker {
                    lastSpeaker = stt.speakerPartialTranscript
                    AppLogger.stt.notice("🧪 watch t=\(t, privacy: .public) SPK-LIVE \"\(lastSpeaker, privacy: .public)\"")
                }
                let history = ConversationContextManager.shared.history
                    .filter { $0.speaker == .candidate || $0.speaker == .interviewer }
                    .map { ($0.speaker == .candidate ? "YOU: " : "SPEAKER: ") + $0.text }
                if history != lastHistory {
                    for line in history where !lastHistory.contains(line) {
                        AppLogger.stt.notice("🧪 watch t=\(t, privacy: .public) BUBBLE+ \(line, privacy: .public)")
                    }
                    for line in lastHistory where !history.contains(line) {
                        AppLogger.stt.notice("🧪 watch t=\(t, privacy: .public) BUBBLE- \(line, privacy: .public)")
                    }
                    lastHistory = history
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            for line in lastHistory.suffix(16) {
                AppLogger.stt.notice("🧪 watch HISTORY \(line, privacy: .public)")
            }
            AppLogger.stt.notice("🧪 watch END")
            self.cancellables.removeAll()
        }
    }

    /// `record=NAME` on the watch route: the raw mic and speaker chunks as the
    /// capture services publish them, as float32 files, with each chunk's
    /// publish time in a CSV, so echo removal can be tried offline on real audio.
    private func record(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        AppLogger.stt.notice("🧪 watch recording to \(directory.path, privacy: .public)")
        for (name, mic) in [("mic", true), ("sys", false)] {
            let audio = directory.appendingPathComponent("\(name).f32")
            let times = directory.appendingPathComponent("\(name).csv")
            FileManager.default.createFile(atPath: audio.path, contents: nil)
            FileManager.default.createFile(atPath: times.path, contents: nil)
            guard let audioHandle = try? FileHandle(forWritingTo: audio),
                  let timesHandle = try? FileHandle(forWritingTo: times) else { continue }
            let write: @Sendable (AudioChunk) -> Void = { chunk in
                chunk.samples.withUnsafeBufferPointer { audioHandle.write(Data(buffer: $0)) }
                timesHandle.write(Data(PCMReplayRecording.captureCSVLine(chunk).utf8))
            }
            let subscription = mic
                ? EventBus.shared.subscribeToAudioChunks(handler: write)
                : EventBus.shared.subscribeToSystemAudioChunks(handler: write)
            subscription.store(in: &cancellables)
        }
    }

    private func stream(mic: [Float], sys: [Float]) async {
        observe()
        let previousTurns = Set(ConversationContextManager.shared.history.map(\.id))
        Self.isActive = true
        defer { Self.isActive = false }
        let stt = STTService.shared
        let chunk = Int(AppConfig.audioSampleRate * AppConfig.audioChunkDuration)
        let started = Date()
        AppLogger.stt.notice("🧪 replay START \(String(format: "%.1f", Double(mic.count) / AppConfig.audioSampleRate), privacy: .public)s")
        var lastPartial = stt.partialTranscript
        var lastSuppressed = stt.isCandidateLiveTranscriptSuppressed
        var lastDelivery = stt.voiceDeliveryState
        var lastSpeakerPartial = stt.speakerPartialTranscript
        var index = 0
        while index < mic.count, !Task.isCancelled {
            let end = min(index + chunk, mic.count)
            EventBus.shared.publish(.audioChunkReady(AudioChunk(samples: Array(mic[index..<end]), captureEndTimestamp: started.addingTimeInterval(Double(end) / AppConfig.audioSampleRate))))
            EventBus.shared.publish(.systemAudioChunkReady(AudioChunk(samples: Array(sys[index..<end]), captureEndTimestamp: started.addingTimeInterval(Double(end) / AppConfig.audioSampleRate))))
            index = end
            // Sample the candidate's live line three times per chunk.
            for _ in 0..<3 {
                try? await Task.sleep(for: .seconds(AppConfig.audioChunkDuration / 3))
                let t = String(format: "%.2f", Date().timeIntervalSince(started))
                if stt.partialTranscript != lastPartial {
                    lastPartial = stt.partialTranscript
                    AppLogger.stt.notice("🧪 replay t=\(t, privacy: .public) YOU-LIVE \"\(lastPartial, privacy: .public)\"")
                }
                // The engine's raw speaker line, to compare with what the
                // overlay's live row or ticker shows (`🪟 LIVE SPEAKER`).
                if stt.speakerPartialTranscript != lastSpeakerPartial {
                    lastSpeakerPartial = stt.speakerPartialTranscript
                    AppLogger.stt.notice("🧪 replay t=\(t, privacy: .public) SPEAKER-LIVE \"\(lastSpeakerPartial, privacy: .public)\"")
                }
                if stt.isCandidateLiveTranscriptSuppressed != lastSuppressed {
                    lastSuppressed = stt.isCandidateLiveTranscriptSuppressed
                    AppLogger.stt.notice("🧪 replay t=\(t, privacy: .public) YOU-LIVE suppressed=\(lastSuppressed, privacy: .public) attributionPending=\(stt.isCandidateAttributionPending, privacy: .public)")
                }
                if stt.voiceDeliveryState != lastDelivery {
                    lastDelivery = stt.voiceDeliveryState
                    AppLogger.stt.notice("🧪 replay t=\(t, privacy: .public) DELIVERY \(String(describing: lastDelivery), privacy: .public)")
                }
            }
        }
        let settled = await waitForReplayFinals(stt)
        AppLogger.stt.notice("🧪 replay SETTLED \(settled, privacy: .public)")
        let history = replayHistory(excluding: previousTurns)
        for turn in history {
            AppLogger.stt.notice("🧪 replay HISTORY \(turn.speaker == .candidate ? "YOU" : "SPEAKER", privacy: .public): \(turn.text, privacy: .public)")
        }
        AppLogger.stt.notice("🧪 replay END")
        cancellables.removeAll()
    }

    /// Observe pending work without forcing a successful commit from the test.
    private func waitForReplayFinals(_ stt: STTService) async -> Bool {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            guard !Task.isCancelled, replayFinalsPending(stt) else { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return !replayFinalsPending(stt)
    }

    private func replayFinalsPending(_ stt: STTService) -> Bool {
        stt.micTurn.hasConfirmedText || stt.systemTurn.hasConfirmedText ||
            !stt.micPipeline.finalization.tasks.isEmpty || !stt.systemPipeline.finalization.tasks.isEmpty
    }

    private func replayHistory(excluding previous: Set<UUID>) -> [ConversationTurn] {
        Array(ConversationContextManager.shared.history.filter {
            !previous.contains($0.id) && ($0.speaker == .candidate || $0.speaker == .interviewer)
        }.suffix(12))
    }

    private func observe() {
        cancellables.removeAll()
        let started = Date()
        EventBus.shared.subscribe { event in
            guard case .transcriptionFinal(let turn) = event else { return }
            let t = String(format: "%.2f", Date().timeIntervalSince(started))
            let spokeAt = String(format: "%.2f", turn.timestamp.timeIntervalSince(started))
            AppLogger.stt.notice("🧪 replay t=\(t, privacy: .public) COMMIT \(turn.speaker == .candidate ? "YOU" : "SPEAKER", privacy: .public) voice=\(turn.speakerIdentityID ?? "-", privacy: .public) pause=\(turn.pauseBefore.map { String(format: "%.2f", $0) } ?? "-", privacy: .public) spokeAt=\(spokeAt, privacy: .public):\(turn.text, privacy: .public)")
        }
        .store(in: &cancellables)
    }

    private static func mix(_ samples: [Float], gain: Float, at offset: Int, into timeline: inout [Float]) {
        if timeline.count < offset + samples.count {
            timeline += [Float](repeating: 0, count: offset + samples.count - timeline.count)
        }
        for (i, sample) in samples.enumerated() { timeline[offset + i] += sample * gain }
    }

    private func synthesize(_ text: String, voiceIndex: Int) async -> [Float] {
        let synthesizer = AVSpeechSynthesizer()
        self.synthesizer = synthesizer
        let utterance = AVSpeechUtterance(string: text)
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en-US") }
        utterance.voice = voices.isEmpty ? AVSpeechSynthesisVoice(language: "en-US") : voices[voiceIndex % voices.count]
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AppConfig.audioSampleRate, channels: 1, interleaved: false)!

        return await withCheckedContinuation { continuation in
            var output: [Float] = []
            var converter: AVAudioConverter?
            var finished = false
            synthesizer.write(utterance) { buffer in
                guard !finished else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    finished = true
                    continuation.resume(returning: output)
                    return
                }
                if converter == nil { converter = AVAudioConverter(from: pcm.format, to: target) }
                guard let converter else { return }
                let capacity = AVAudioFrameCount(Double(pcm.frameLength) * target.sampleRate / pcm.format.sampleRate) + 32
                guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
                var supplied = false
                converter.convert(to: out, error: nil) { _, status in
                    if supplied { status.pointee = .noDataNow; return nil }
                    supplied = true
                    status.pointee = .haveData
                    return pcm
                }
                if let data = out.floatChannelData?[0] {
                    output += Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
                }
            }
        }
    }
}
#endif
