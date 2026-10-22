import Foundation
@preconcurrency import WhisperKit

@MainActor
public class WhisperState: ObservableObject {
    public static let shared = WhisperState()
    
    @Published public var phase: OfflineModelPhase = .idle
    fileprivate var loadToken: UUID?
    @Published public var canRepairDownload = false
    @Published public var failureMessage: String?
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
    public func loadModel(_ modelSize: WhisperModelSize? = nil, retry: Bool = false, repairDownload: Bool = false) async throws {
        let blocked = await MainActor.run { WhisperState.shared.phase == .failed || WhisperState.shared.phase == .paused }
        if blocked && !retry { throw RecoveryError.modelUnavailable }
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

        let token = UUID()
        let task = Task { [modelVariant = modelSize.whisperKitVariant] () -> WhisperKit in
            try Task.checkCancellation()
            let fm = FileManager.default
            let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let destination = documents.appendingPathComponent("huggingface/models/argmaxinc/whisperkit-coreml")
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            if repairDownload {
                for folder in OfflineModelResources.cachedFolders(in: destination, variant: modelVariant) {
                    try fm.removeItem(at: folder)
                }
            }
            let attributes = try fm.attributesOfFileSystem(forPath: destination.path)
            let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
            // Account for already cached files without bypassing the scratch-space reserve.
            let cached = OfflineModelResources.cachedBytes(in: destination, variant: modelVariant)
            try OfflineModelResources.validate(model: modelSize, physicalMemory: ProcessInfo.processInfo.physicalMemory,
                criticalPressure: MemoryPressureHandler.shared.currentLevel == .critical, freeBytes: free, cachedBytes: cached)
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
            
            try Task.checkCancellation()
            await MainActor.run {
                guard !Task.isCancelled else { return }
                WhisperState.shared.loadToken = token
                WhisperState.shared.canRepairDownload = false
                WhisperState.shared.phase = .downloading
                WhisperState.shared.failureMessage = nil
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
                    guard WhisperState.shared.loadToken == token else { return }
                    WhisperState.shared.downloadProgress = fraction
                    WhisperState.shared.downloadMessage = "Downloading… \(Int(fraction * 100))%"
                }
            }
            
            // Keep the busy indicator visible through the load/prewarm phase —
            // the model isn't usable until WhisperKit finishes loading below.
            try Task.checkCancellation()
            await MainActor.run {
                guard WhisperState.shared.loadToken == token else { return }
                WhisperState.shared.phase = .loading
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
            try Task.checkCancellation()
            guard self.loadTask == task else { throw CancellationError() }
            self.whisper = kit
            self.isLoaded = true

            await MainActor.run {
                guard WhisperState.shared.loadToken == token else { return }
                WhisperState.shared.phase = .ready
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
            // An obsolete task must not overwrite a newer model's state.
            if self.loadTask == task {
                let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
                await MainActor.run {
                    WhisperState.shared.isDownloading = false
                    WhisperState.shared.isModelReady = false
                    if WhisperState.shared.phase != .paused {
                        WhisperState.shared.canRepairDownload = !cancelled && WhisperState.shared.phase == .loading && !(error is RecoveryError) && !(error is URLError) && (error as NSError).domain != NSCocoaErrorDomain
                        WhisperState.shared.phase = cancelled ? .cancelled : .failed
                        WhisperState.shared.failureMessage = cancelled
                            ? "Offline model setup was cancelled. Retry in Audio & Models when you’re ready."
                            : ErrorPresentation.message(for: error, fallback: RecoveryError.invalidModel.localizedDescription)
                    }
                }
            }
            if self.loadTask == task {
                self.loadTask = nil
            }
            throw error
        }
    }

    // MARK: - Transcription

    /// Which audio pipeline a transcription belongs to.
    ///
    /// The microphone and the system-audio (speaker) pipelines run at the same
    /// time during a meeting and both stream partials several times a second.
    /// They must not share supersede/cancel state — see `transcribe`.
    public enum Lane: String, Sendable, Hashable {
        case microphone
        case systemAudio
    }

    /// Latest partial/final work *per lane*. Superseding is deliberately scoped
    /// to one lane: a microphone partial cancelling the speaker's in-flight
    /// partial (and vice versa) is what froze the live speaker transcript
    /// mid-sentence — the cancelled request threw, the UI fell back to the empty
    /// confirmed text, and no further partial ever landed until the final.
    private var activeFinalTasks: [Lane: Task<TranscriptionResult, Error>] = [:]
    private var activePartialTasks: [Lane: Task<TranscriptionResult, Error>] = [:]

    /// Tail of the shared inference chain. WhisperKit inference is still run one
    /// at a time — concurrent inference on a single model is neither safe nor
    /// faster — but lanes now *queue* behind each other instead of cancelling.
    /// Decoder worker threads WhisperKit may use for one transcription.
    ///
    /// One, not four. The workers parallelize across the 30-second windows of a
    /// single `transcribe` call, and this engine is fed short realtime chunks —
    /// one window each — so the extra three have no work to divide and exist
    /// only to allocate per-worker decoder state and contend for the same ANE.
    /// Concurrency here is already provided at a higher level: lanes are
    /// serialized deliberately through `inferenceTail`, because two Whisper runs
    /// racing for one neural engine finish later than the same two in sequence.
    private static let decodingWorkerCount = 1

    private var inferenceTail: Task<Void, Never>?

    /// Finals are the hand-off that makes a live turn real. Once one is
    /// pending, accepting more partial requests only extends the shared
    /// inference tail and can leave the speaker row stuck on its last words.
    /// Keep this counter (rather than a Boolean) because the microphone and
    /// system-audio lanes can finish at the same time.
    private var pendingFinalRequests = 0

    /// A partial must yield while a final is waiting. The caller already has
    /// the last rendered hypothesis, so returning an empty partial is safer
    /// than queueing stale work behind the final.
    nonisolated static func shouldSkipPartialWhileFinalPending(_ count: Int) -> Bool {
        count > 0
    }

    /// Transcribe a batch of 16kHz mono PCM float32 samples.
    /// - Parameters:
    ///   - samples: Raw audio samples (at least 0.3s recommended).
    ///   - isFinal: Whether this is a final transcription (uses higher quality settings)
    ///              or a streaming partial (uses faster settings).
    ///   - lane: Which capture pipeline the audio came from. Work is superseded
    ///           only within a lane.
    /// - Returns: `TranscriptionResult` with text, confidence, and language.
    /// - Throws: `AppError.modelNotFound` if model not loaded, or transcription failures.
    public func transcribe(
        _ samples: [Float],
        isFinal: Bool = true,
        lane: Lane = .microphone,
        translateToEnglish: Bool = false
    ) async throws -> TranscriptionResult {
        guard let whisperKit = whisper, isLoaded else {
            throw AppError.modelNotFound(name: currentModelSize.rawValue)
        }

        guard !samples.isEmpty else {
            return TranscriptionResult(text: "", confidence: 0, isFinal: isFinal)
        }

        if !isFinal, Self.shouldSkipPartialWhileFinalPending(pendingFinalRequests) {
            return TranscriptionResult(text: "", confidence: 0, isFinal: false)
        }

        if isFinal {
            pendingFinalRequests += 1
            // Do not let new partial hypotheses from either capture lane keep
            // extending the queue ahead of this final. A running WhisperKit
            // call remains serialized by `inferenceTail`; cancellation is
            // cooperative, but all queued stale partials are removed from the
            // per-lane supersede chain immediately.
            for task in activePartialTasks.values { task.cancel() }
            activePartialTasks.removeAll()
        }

        defer {
            if isFinal {
                pendingFinalRequests = max(0, pendingFinalRequests - 1)
            }
        }

        // A newer request from the same lane always supersedes the older partial
        // for that lane — its audio window is a strict superset.
        let previousPartial = activePartialTasks[lane]
        previousPartial?.cancel()
        let previousFinal = isFinal ? activeFinalTasks[lane] : nil
        let queuedAhead = inferenceTail

        let task = Task<TranscriptionResult, Error> {
            _ = try? await previousPartial?.value
            _ = try? await previousFinal?.value
            _ = await queuedAhead?.value
            try Task.checkCancellation()
            let result = try await self.performTranscription(
                samples,
                whisperKit: whisperKit,
                isFinal: isFinal,
                translateToEnglish: translateToEnglish
            )
            try Task.checkCancellation()
            return result
        }

        if isFinal {
            activeFinalTasks[lane] = task
        } else {
            activePartialTasks[lane] = task
        }
        inferenceTail = Task { _ = try? await task.value }

        defer { clearCompletedTask(task, isFinal: isFinal, lane: lane) }
        return try await task.value
    }

    private func clearCompletedTask(
        _ task: Task<TranscriptionResult, Error>,
        isFinal: Bool,
        lane: Lane
    ) {
        if isFinal {
            if activeFinalTasks[lane] == task { activeFinalTasks[lane] = nil }
        } else {
            if activePartialTasks[lane] == task { activePartialTasks[lane] = nil }
        }
    }
    
    private func performTranscription(
        _ samples: [Float],
        whisperKit: WhisperKit,
        isFinal: Bool,
        translateToEnglish: Bool = false
    ) async throws -> TranscriptionResult {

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
        // Pin the decoder to the configured meeting language, except when the
        // user explicitly selected Auto-detect. `.en` models only speak English,
        // so they are pinned to it outright.
        //
        // In translate mode Whisper always targets English, and passing the
        // *source* language would fight that — leave it to auto-detect.
        let configuredLanguage = WhisperModelResolver.currentLanguageCode()
        let shouldDetectLanguage = configuredLanguage == WhisperModelResolver.automaticLanguageCode
        var targetLangCode: String? = translateToEnglish
            ? nil
            : (isEnglishOnly ? "en" : (shouldDetectLanguage ? nil : configuredLanguage))

        if isEnglishOnly && translateToEnglish {
            // An English-only model cannot translate; it just decodes English.
            targetLangCode = "en"
        }

        let decodingTask: DecodingTask = (translateToEnglish && !isEnglishOnly) ? .translate : .transcribe

        let options: DecodingOptions
        if isFinal {
            options = DecodingOptions(
                verbose: false,
                task: decodingTask,
                language: targetLangCode,
                temperature: 0.0,
                temperatureIncrementOnFallback: 0.2,
                temperatureFallbackCount: Self.temperatureFallbackCount,
                topK: 5,
                usePrefillPrompt: false,
                usePrefillCache: false,
                detectLanguage: shouldDetectLanguage,
                skipSpecialTokens: true,
                withoutTimestamps: false,
                wordTimestamps: true,
                suppressBlank: true,
                supressTokens: nil,
                compressionRatioThreshold: 2.4,
                logProbThreshold: -1.0,
                noSpeechThreshold: 0.3,
                concurrentWorkerCount: Self.decodingWorkerCount,
                chunkingStrategy: nil
            )
        } else {
            // Partial: prioritize speed over accuracy
            options = DecodingOptions(
                verbose: false,
                task: decodingTask,
                language: targetLangCode,
                temperature: 0.0,
                temperatureIncrementOnFallback: 0.3,
                temperatureFallbackCount: Self.temperatureFallbackCount,
                topK: 3,
                usePrefillPrompt: false,
                usePrefillCache: false,
                detectLanguage: shouldDetectLanguage,
                skipSpecialTokens: true,
                withoutTimestamps: true,
                wordTimestamps: false,
                suppressBlank: true,
                supressTokens: nil,
                compressionRatioThreshold: 2.4,
                logProbThreshold: -1.0,
                noSpeechThreshold: 0.3,
                concurrentWorkerCount: Self.decodingWorkerCount,
                chunkingStrategy: nil
            )
        }

        let results = try await whisperKit.transcribe(audioArray: samples, decodeOptions: options)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)

        guard let firstResult = results.first else {
            return TranscriptionResult(text: "", confidence: 0, latencyMs: elapsed)
        }

        let language = firstResult.language

        let segments = Self.speechSegments(firstResult.segments)
        if segments.count < firstResult.segments.count {
            AppLogger.stt.warning("Discarding \(firstResult.segments.count - segments.count, privacy: .public) of \(firstResult.segments.count, privacy: .public) Whisper segments as non-speech")
        }
        guard !segments.isEmpty else {
            return TranscriptionResult(
                text: "",
                confidence: 0,
                isFinal: isFinal,
                latencyMs: elapsed,
                rejectedAsNonSpeech: !firstResult.segments.isEmpty
            )
        }

        // WhisperKit returns segments; combine them
        let fullText = segments
            .map { $0.text }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)

        // Derive confidence from average logprob (higher = better; cap at 1.0)
        let avgLogProb = segments
            .map { $0.avgLogprob }
            .reduce(0, +) / Float(segments.count)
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

    /// No re-decoding at a higher temperature when the greedy pass fails.
    ///
    /// A failed greedy pass on a quiet or noisy microphone is Whisper saying
    /// "no speech here". The fallback then *samples* at 0.3–0.6, and sampling
    /// is what writes fluent invented sentences ("…go back to the city and go
    /// back to the city", "See you in the next video!") that score well enough
    /// to pass every floor below. Measured on base.en over 19 speech-like noise
    /// clips × 3 runs: 9 clips invented text with the fallback, none without it,
    /// and clear or accented English decoded the same either way. Speech too
    /// unclear for a greedy pass now yields an empty final, which the caller
    /// recovers from the latest live caption.
    static let temperatureFallbackCount = 0

    /// The model currently loaded, or nil. For diagnostics.
    public var loadedModel: WhisperModelSize? { isLoaded ? currentModelSize : nil }

    /// Whether the model this meeting's language needs is the one loaded.
    ///
    /// "Some model is loaded" was the old test, so after switching a meeting to
    /// Bangla the microphone kept decoding with the small English or base model,
    /// which wrote Hindi, Arabic and Korean speech as English translations and
    /// Bangla in the wrong script.
    public func isLoaded(_ model: WhisperModelSize) -> Bool {
        isLoaded && currentModelSize == model
    }

    /// Whisper's own failure floors: a segment averaging below -1.0 log-prob per
    /// token, or compressing past 2.4 (repetition), is not a transcript.
    static let minimumSegmentAvgLogProb: Float = -1.0
    static let maximumSegmentCompressionRatio: Float = 2.4

    /// The segments that are speech rather than invented text.
    ///
    /// Whisper's silence rule is `noSpeechProb > threshold && avgLogprob < -1`,
    /// but WhisperKit never computes `noSpeechProb` (it is always 0), so the
    /// `noSpeechThreshold` above does nothing. On a quiet or noisy microphone the
    /// decoder therefore returns fluent invented sentences — "The road to the city
    /// is now closed…" — at near-zero confidence, and they were shown as the
    /// candidate speaking. The log-prob floor is the half of that rule we can
    /// still apply, per segment, so a real sentence keeps its words while a
    /// hallucinated tail after it is dropped.
    static func speechSegments(_ segments: [TranscriptionSegment]) -> [TranscriptionSegment] {
        segments.filter {
            $0.avgLogprob >= minimumSegmentAvgLogProb &&
                $0.compressionRatio <= maximumSegmentCompressionRatio &&
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    // MARK: - Model Management

    /// Unload the model from memory (e.g., to free RAM under memory pressure).
    public func unload() async {
        // Cancel the in-flight load first. `loadModel` assigns `self.whisper`
        // and `self.isLoaded = true` when its task resumes, so an unload that
        // only cleared the fields was undone moments later by a download that
        // was already running — the ~150MB model came back after the memory
        // pressure handler had explicitly released it.
        loadTask?.cancel()
        loadTask = nil

        // Pending inference holds the model alive and is now producing a result
        // nobody will read.
        for task in activePartialTasks.values { task.cancel() }
        for task in activeFinalTasks.values { task.cancel() }
        activePartialTasks.removeAll()
        activeFinalTasks.removeAll()
        inferenceTail?.cancel()
        inferenceTail = nil

        whisper = nil
        isLoaded = false
        await MainActor.run {
            WhisperState.shared.loadToken = nil
            WhisperState.shared.canRepairDownload = false
            WhisperState.shared.isDownloading = false
            WhisperState.shared.isModelReady = false
            WhisperState.shared.phase = .paused
            WhisperState.shared.failureMessage = RecoveryError.memory.localizedDescription
        }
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
