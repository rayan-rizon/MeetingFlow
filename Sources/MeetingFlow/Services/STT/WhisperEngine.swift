import Foundation
@preconcurrency import WhisperKit

@MainActor
public class WhisperState: ObservableObject {
    public static let shared = WhisperState()
    
    @Published public var downloadProgress: Double = 0.0
    @Published public var isDownloading: Bool = false
    @Published public var downloadMessage: String = ""
    /// True once a model has finished downloading + loading and is ready to transcribe.
    /// Drives the "On-device · Ready" badge in settings.
    @Published public var isModelReady: Bool = false
}

/// Thread-safe rate limiter for the download progress callback (runs on
/// WhisperKit's download thread). Reports at most once per ~1% of progress so a
/// high-frequency callback can't flood the main actor.
private final class DownloadProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastReported: Double = -1

    func shouldReport(_ fraction: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fraction >= 1.0 || fraction - lastReported >= 0.01 {
            lastReported = fraction
            return true
        }
        return false
    }
}

// MARK: - WhisperEngine

/// Swift actor wrapping WhisperKit for on-device speech recognition.
/// Runs on a dedicated background actor to avoid blocking the main thread.
/// Supports automatic model download, CoreML/Neural Engine acceleration on Apple Silicon.
public actor WhisperEngine {

    // MARK: - State

    private var whisper: WhisperKit?
    private var currentModelSize: WhisperModelSize = WhisperModelResolver.resolvedModel()
    public private(set) var isLoaded: Bool = false
    public private(set) var isTranscribing: Bool = false

    // MARK: - Singleton

    public static let shared = WhisperEngine()
    private init() {}

    private var loadTask: Task<WhisperKit, Error>?

    /// Load the Whisper model. Downloads from Hugging Face if not cached locally.
    /// Call this during app launch (background priority) so it's warm by the time the user speaks.
    /// - Parameter modelSize: Which Whisper model to load (default: `base.en`).
    public func loadModel(_ modelSize: WhisperModelSize? = nil) async throws {
        let modelSize = modelSize ?? WhisperModelResolver.resolvedModel()
        if let existingTask = loadTask, currentModelSize == modelSize {
            AppLogger.stt.info("Whisper model load already in progress: \(modelSize.rawValue, privacy: .public)")
            _ = try await existingTask.value
            return
        }

        loadTask?.cancel()

        guard !isLoaded || currentModelSize != modelSize else {
            AppLogger.stt.info("Whisper model already loaded: \(modelSize.rawValue, privacy: .public)")
            return
        }

        AppLogger.stt.info("Loading Whisper model: \(modelSize.rawValue, privacy: .public)")
        let start = Date()
        currentModelSize = modelSize
        isLoaded = false
        whisper = nil

        let task = Task { [modelVariant = modelSize.rawValue] () -> WhisperKit in
            // Only clear the HuggingFace cache ONCE after a fresh install / version bump.
            let cacheResetKey = "whisper_cache_reset_v3"
            if !UserDefaults.standard.bool(forKey: cacheResetKey) {
                let fm = FileManager.default
                let supportDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                let hfCache = supportDir.appendingPathComponent("huggingface/models")
                if fm.fileExists(atPath: hfCache.path) {
                    try? fm.removeItem(at: hfCache)
                    AppLogger.stt.info("One-time: wiped HuggingFace cache to clear any corrupted CoreML caches")
                }
                UserDefaults.standard.set(true, forKey: cacheResetKey)
            }

            // Phase 4: Use HardwareInfo to configure optimal compute options
            let computeOptions: ModelComputeOptions
            if HardwareInfo.current.isAppleSilicon {
                // Prefer Neural Engine on Apple Silicon for best performance/watt
                computeOptions = ModelComputeOptions()  // WhisperKit auto-selects ANE/GPU/CPU
            } else {
                // On Intel, CPU-only with maximum threads
                computeOptions = ModelComputeOptions(
                    audioEncoderCompute: .cpuOnly,
                    textDecoderCompute: .cpuOnly
                )
            }
            
            await MainActor.run {
                WhisperState.shared.isDownloading = true
                WhisperState.shared.isModelReady = false
                WhisperState.shared.downloadProgress = 0.0
                WhisperState.shared.downloadMessage = "Preparing download..."
            }
            
            // Download using the ProgressCallback.
            // Throttle to ~1% steps: WhisperKit fires this callback very frequently
            // (per byte-range), and spawning a @MainActor Task per tick floods the
            // main actor and starves SwiftUI rendering (ControlBar + Settings go
            // blank during download). Coalesce on a thread-safe throttle instead.
            let throttle = DownloadProgressThrottle()
            let modelFolder = try await WhisperKit.download(variant: modelVariant) { progress in
                let fraction = progress.fractionCompleted
                guard throttle.shouldReport(fraction) else { return }
                Task { @MainActor in
                    WhisperState.shared.downloadProgress = fraction
                    WhisperState.shared.downloadMessage = "Downloading… \(Int(fraction * 100))%"
                }
            }
            
            // Keep the busy indicator visible through the load/prewarm phase —
            // the model isn't usable until WhisperKit finishes loading below.
            await MainActor.run {
                WhisperState.shared.downloadProgress = 1.0
                WhisperState.shared.downloadMessage = "Loading model…"
            }

            let config = WhisperKitConfig(
                modelFolder: modelFolder.path,
                computeOptions: computeOptions,
                verbose: false,
                logLevel: .error,
                prewarm: true,
                load: true,
                download: false // Handled above
            )

            return try await WhisperKit(config)
        }

        loadTask = task

        do {
            let kit = try await task.value
            self.whisper = kit
            self.isLoaded = true

            await MainActor.run {
                WhisperState.shared.isDownloading = false
                WhisperState.shared.isModelReady = true
                WhisperState.shared.downloadMessage = ""
            }

            if self.loadTask == task {
                self.loadTask = nil
            }
            
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            AppLogger.stt.info("Whisper loaded in \(elapsed, privacy: .public)ms on \(HardwareInfo.current.chipFamily.rawValue, privacy: .public)")
        } catch {
            await MainActor.run { WhisperState.shared.isDownloading = false }
            if self.loadTask == task {
                self.loadTask = nil
            }
            throw error
        }
    }

    // MARK: - Transcription

    /// WhisperKit inference is not safe or efficient when partials and finals run
    /// concurrently. Keep one inference lane: latest partial wins, while finals
    /// cancel queued partial work and retain ordering across speech segments.
    private var activeFinalTask: Task<TranscriptionResult, Error>?
    private var activePartialTask: Task<TranscriptionResult, Error>?

    /// Transcribe a batch of 16kHz mono PCM float32 samples.
    /// - Parameters:
    ///   - samples: Raw audio samples (at least 0.3s recommended).
    ///   - isFinal: Whether this is a final transcription (uses higher quality settings)
    ///              or a streaming partial (uses faster settings).
    /// - Returns: `TranscriptionResult` with text, confidence, and language.
    /// - Throws: `AppError.modelNotFound` if model not loaded, or transcription failures.
    public func transcribe(_ samples: [Float], isFinal: Bool = true) async throws -> TranscriptionResult {
        guard let whisperKit = whisper, isLoaded else {
            throw AppError.modelNotFound(name: currentModelSize.rawValue)
        }

        guard !samples.isEmpty else {
            return TranscriptionResult(text: "", confidence: 0, isFinal: isFinal)
        }

        if isFinal {
            let previousFinal = activeFinalTask
            let previousPartial = activePartialTask
            previousPartial?.cancel()

            let task = Task<TranscriptionResult, Error> {
                _ = try? await previousPartial?.value
                _ = try? await previousFinal?.value
                try Task.checkCancellation()
                return try await performTranscription(samples, whisperKit: whisperKit, isFinal: true)
            }
            activeFinalTask = task
            return try await task.value
        }

        let previousPartial = activePartialTask
        let activeFinal = activeFinalTask
        previousPartial?.cancel()
        let task = Task<TranscriptionResult, Error> {
            _ = try? await previousPartial?.value
            _ = try? await activeFinal?.value
            try Task.checkCancellation()
            let result = try await performTranscription(samples, whisperKit: whisperKit, isFinal: false)
            try Task.checkCancellation()
            return result
        }
        activePartialTask = task
        return try await task.value
    }
    
    private func performTranscription(_ samples: [Float], whisperKit: WhisperKit, isFinal: Bool) async throws -> TranscriptionResult {

        isTranscribing = true
        defer { isTranscribing = false }

        let start = Date()

        let isEnglishOnly = currentModelSize.rawValue.hasSuffix(".en")
        
        // Differentiate decoding options for partials vs finals:
        // - Partials: faster (fewer fallbacks, no word timestamps, no language detection)
        // - Finals: higher quality (full fallbacks, word timestamps)
        //
        // NOTE: usePrefillPrompt is intentionally DISABLED.
        // Providing prior transcription text as a Whisper prompt causes the decoder to
        // try to "continue" from that text. When the audio doesn't match the prompt,
        // Whisper hallucinates or produces wrong output. Disabling it gives cleaner,
        // independent transcriptions for each segment.
        //
        // noSpeechThreshold lowered to 0.3 (from 0.6) — the higher value was too
        // aggressive and caused valid speech segments to return empty results.
        // Default to English if the model is english-only, otherwise use user preference
        var targetLangCode: String? = nil
        if !isEnglishOnly {
            let savedAudioLang = UserDefaults.standard.string(forKey: "onboardingMeetingAudioLanguage") ?? "English"
            if let matched = SupportedLanguage.all.first(where: { savedAudioLang.contains($0.displayName) }) {
                targetLangCode = matched.code
            } else {
                targetLangCode = "en" // Fallback
            }
        }

        let options: DecodingOptions
        if isFinal {
            options = DecodingOptions(
                verbose: false,
                task: .transcribe,
                language: targetLangCode,
                temperature: 0.0,
                temperatureIncrementOnFallback: 0.2,
                temperatureFallbackCount: 2,
                topK: 5,
                usePrefillPrompt: false,
                usePrefillCache: false,
                detectLanguage: false,
                skipSpecialTokens: true,
                withoutTimestamps: false,
                wordTimestamps: true,
                suppressBlank: true,
                supressTokens: nil,
                compressionRatioThreshold: 2.4,
                logProbThreshold: -1.0,
                noSpeechThreshold: 0.3,
                concurrentWorkerCount: 4,
                chunkingStrategy: nil
            )
        } else {
            // Partial: prioritize speed over accuracy
            options = DecodingOptions(
                verbose: false,
                task: .transcribe,
                language: targetLangCode,
                temperature: 0.0,
                temperatureIncrementOnFallback: 0.3,
                temperatureFallbackCount: 2,
                topK: 3,
                usePrefillPrompt: false,
                usePrefillCache: false,
                detectLanguage: false,
                skipSpecialTokens: true,
                withoutTimestamps: true,
                wordTimestamps: false,
                suppressBlank: true,
                supressTokens: nil,
                compressionRatioThreshold: 2.4,
                logProbThreshold: -1.0,
                noSpeechThreshold: 0.3,
                concurrentWorkerCount: 4,
                chunkingStrategy: nil
            )
        }

        let results = try await whisperKit.transcribe(audioArray: samples, decodeOptions: options)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)

        guard let firstResult = results.first else {
            return TranscriptionResult(text: "", confidence: 0, latencyMs: elapsed)
        }

        let language = firstResult.language
        
        // Filter out extreme repetition hallucinations that WhisperKit couldn't mitigate
        if let ratio = firstResult.segments.first?.compressionRatio, ratio > 2.4 {
            AppLogger.stt.warning("Discarding hallucinated text (compressionRatio: \(ratio))")
            return TranscriptionResult(text: "", confidence: 0, latencyMs: elapsed)
        }

        // WhisperKit returns segments; combine them
        let fullText = firstResult.segments
            .map { $0.text }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)

        // Derive confidence from average logprob (higher = better; cap at 1.0)
        let avgLogProb = firstResult.segments
            .compactMap { $0.avgLogprob }
            .reduce(0, +) / Float(max(1, firstResult.segments.count))
        let confidence = min(1.0, max(0.0, (avgLogProb + 1.0)))   // Rough normalization

        AppLogger.logTranscription(
            latencyMs: elapsed,
            confidence: confidence,
            language: language,
            isFinal: isFinal
        )

        // Report STT latency to PerformanceProfiler
        await PerformanceProfiler.shared.record(.sttLatency, valueMs: Double(elapsed))

        return TranscriptionResult(
            text: fullText,
            confidence: confidence,
            detectedLanguage: language,
            isFinal: isFinal,
            latencyMs: elapsed
        )
    }

    // MARK: - Model Management

    /// Unload the model from memory (e.g., to free RAM under memory pressure).
    public func unload() {
        whisper = nil
        isLoaded = false
        AppLogger.stt.info("Whisper model unloaded")
    }

    // MARK: - Warmup

    /// Pre-heat the compute pipeline by running a tiny silent inference.
    /// Call after `loadModel()` to ensure the Neural Engine / GPU is primed.
    public func warmup() async {
        guard isLoaded else { return }
        // Generate 0.5s of silence at 16kHz
        let silentSamples = [Float](repeating: 0, count: 8000)
        _ = try? await transcribe(silentSamples)
        AppLogger.stt.info("Whisper warmup complete")
    }
}
