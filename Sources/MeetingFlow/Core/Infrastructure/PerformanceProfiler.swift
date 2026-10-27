import Foundation

// MARK: - PerformanceProfiler

/// Centralized performance benchmarking actor.
/// Tracks latency metrics, memory usage, CPU load, and battery impact
/// across the entire pipeline (STT → AI → UI) with rolling averages.
public actor PerformanceProfiler {

    // MARK: - Singleton

    public static let shared = PerformanceProfiler()
    private init() {}

    // MARK: - Metric Types

    public enum MetricKind: String, Sendable {
        case sttLatency          = "stt_latency_ms"
        case apiLatency          = "api_latency_ms"
        case endToEndLatency     = "e2e_latency_ms"
        case cacheHitLatency     = "cache_hit_latency_ms"
        case prefetchLatency     = "prefetch_latency_ms"
        case ttft                = "time_to_first_token_ms"
        case responseQuality     = "response_quality_score"
        case proxyOverhead       = "proxy_overhead_ms"
        case tokenGenerationRate = "tokens_per_second"
    }

    // MARK: - Snapshot

    /// Point-in-time performance statistics.
    public struct PerformanceSnapshot: Sendable {
        public let avgSTTLatencyMs: Double
        public let avgAPILatencyMs: Double
        public let avgE2ELatencyMs: Double
        public let cacheHitRate: Double
        public let prefetchHitRate: Double
        public let memoryUsageMB: Int
        public let thermalState: String
        public let isLowPowerMode: Bool
        public let totalRequests: Int
    }

    // MARK: - Storage

    private var metrics: [MetricKind: [Double]] = [:]
    private let maxSamplesPerMetric = 100  // Rolling window

    private var cacheHits: Int = 0
    private var cacheMisses: Int = 0
    private var prefetchHits: Int = 0
    private var prefetchTotal: Int = 0
    private var totalRequests: Int = 0
    private var cleanStreamCompletions: Int = 0
    private var totalStreamAttempts: Int = 0
    private var speculativeHits: Int = 0
    private var speculativeAttempts: Int = 0

    // Model-specific latency telemetry (rolling window)
    private var modelE2ELatencyMs: [GeminiModel: [Double]] = [:]
    private var modelTTFTLatencyMs: [GeminiModel: [Double]] = [:]
    private var modelTimeouts: [GeminiModel: Int] = [:]
    private var modelAttempts: [GeminiModel: Int] = [:]

    public struct ModelLatencySnapshot: Sendable {
        public let model: GeminiModel
        public let averageE2EMs: Double
        public let averageTTFTMs: Double
        public let timeoutRatePercent: Double
        public let samples: Int
    }

    // MARK: - Recording

    /// Record a latency sample for the given metric kind.
    public func record(_ kind: MetricKind, valueMs: Double) {
        metrics[kind, default: []].append(valueMs)
        // Trim to rolling window
        if metrics[kind]!.count > maxSamplesPerMetric {
            metrics[kind]!.removeFirst()
        }
        totalRequests += 1
    }

    /// Record a cache hit or miss.
    public func recordCacheAccess(hit: Bool) {
        if hit { cacheHits += 1 } else { cacheMisses += 1 }
    }

    /// Record a prefetch result.
    public func recordPrefetchResult(hit: Bool, count: Int = 1) {
        guard count > 0 else { return }
        prefetchTotal += count
        if hit { prefetchHits += count }
    }

    /// Record a stream completion result (clean vs. truncated/failed).
    public func recordStreamCompletion(clean: Bool) {
        totalStreamAttempts += 1
        if clean { cleanStreamCompletions += 1 }
    }

    /// Record a speculative generation result.
    public func recordSpeculativeResult(hit: Bool) {
        speculativeAttempts += 1
        if hit { speculativeHits += 1 }
    }

    /// Record per-model latency telemetry for adaptive model selection decisions.
    public func recordModelLatency(
        model: GeminiModel,
        e2eMs: Double,
        ttftMs: Double?,
        timedOut: Bool
    ) {
        modelE2ELatencyMs[model, default: []].append(e2eMs)
        if modelE2ELatencyMs[model]!.count > maxSamplesPerMetric {
            modelE2ELatencyMs[model]!.removeFirst()
        }

        if let ttftMs {
            modelTTFTLatencyMs[model, default: []].append(ttftMs)
            if modelTTFTLatencyMs[model]!.count > maxSamplesPerMetric {
                modelTTFTLatencyMs[model]!.removeFirst()
            }
        }

        modelAttempts[model, default: 0] += 1
        if timedOut {
            modelTimeouts[model, default: 0] += 1
        }
    }

    /// Returns true if recent model performance indicates we should downgrade.
    public func shouldDowngrade(model: GeminiModel) -> Bool {
        let attempts = modelAttempts[model, default: 0]
        guard attempts >= 3 else { return false }

        let avgE2E = averageModelE2E(model: model)
        let timeoutRate = modelTimeoutRatePercent(model: model)

        let e2eThreshold: Double
        switch model {
        case .deepSeekV4Flash, .deepSeekV41Flash, .glm53Flash:
            e2eThreshold = 6500
        case .gpt6Luna, .claudeHaiku55:
            // Normal end-to-end is ~2.5 s (first token ~1.2 s); only sustained
            // slowness well past that should trade accuracy for DeepSeek's speed.
            e2eThreshold = 9500
        case .claudeSonnet55:
            // A larger model writing longer code answers; users chose it for
            // accuracy, so it steps down (to GPT-6 Luna) only when far slower.
            e2eThreshold = 15000
        }

        return avgE2E > e2eThreshold || timeoutRate >= 25
    }

    public func averageModelE2E(model: GeminiModel) -> Double {
        let samples = modelE2ELatencyMs[model] ?? []
        guard !samples.isEmpty else { return 0 }
        return samples.reduce(0, +) / Double(samples.count)
    }

    public func averageModelTTFT(model: GeminiModel) -> Double {
        let samples = modelTTFTLatencyMs[model] ?? []
        guard !samples.isEmpty else { return 0 }
        return samples.reduce(0, +) / Double(samples.count)
    }

    public func modelTimeoutRatePercent(model: GeminiModel) -> Double {
        let attempts = modelAttempts[model, default: 0]
        guard attempts > 0 else { return 0 }
        let timeouts = modelTimeouts[model, default: 0]
        return Double(timeouts) / Double(attempts) * 100.0
    }

    public func modelLatencySnapshot(model: GeminiModel) -> ModelLatencySnapshot {
        let attempts = modelAttempts[model, default: 0]
        return ModelLatencySnapshot(
            model: model,
            averageE2EMs: averageModelE2E(model: model),
            averageTTFTMs: averageModelTTFT(model: model),
            timeoutRatePercent: modelTimeoutRatePercent(model: model),
            samples: attempts
        )
    }

    /// Stream completion rate as a percentage (0–100).
    public var streamCompletionRate: Double {
        guard totalStreamAttempts > 0 else { return 100 }
        return Double(cleanStreamCompletions) / Double(totalStreamAttempts) * 100.0
    }

    /// Speculative response hit rate as a percentage (0–100).
    public var speculativeHitRate: Double {
        guard speculativeAttempts > 0 else { return 0 }
        return Double(speculativeHits) / Double(speculativeAttempts) * 100.0
    }

    /// Whether speculative generation should be attempted based on rolling hit rate.
    /// Allows unconditional speculation during the warm-up period, then gates on performance.
    public var shouldAllowSpeculation: Bool {
        speculativeAttempts < AppConfig.speculativeMinAttemptsBeforeGating ||
        speculativeHitRate >= AppConfig.speculativeMinHitRatePercent
    }

    // MARK: - Querying

    /// Rolling average for a metric kind (in ms).
    public func average(for kind: MetricKind) -> Double {
        let samples = metrics[kind] ?? []
        guard !samples.isEmpty else { return 0 }
        return samples.reduce(0, +) / Double(samples.count)
    }

    /// P90 (90th percentile) for a metric kind.
    public func p90(for kind: MetricKind) -> Double {
        let samples = (metrics[kind] ?? []).sorted()
        guard !samples.isEmpty else { return 0 }
        let index = Int(ceil(Double(samples.count) * 0.9)) - 1
        return samples[min(index, samples.count - 1)]
    }

    /// Current cache hit rate as a percentage (0–100).
    public var cacheHitRate: Double {
        let total = cacheHits + cacheMisses
        guard total > 0 else { return 0 }
        return Double(cacheHits) / Double(total) * 100.0
    }

    /// Current prefetch hit rate as a percentage (0–100).
    public var prefetchHitRate: Double {
        guard prefetchTotal > 0 else { return 0 }
        return Double(prefetchHits) / Double(prefetchTotal) * 100.0
    }

    /// Get current resident memory usage in MB.
    public nonisolated func currentMemoryUsageMB() -> Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Int(info.resident_size / (1024 * 1024))
    }

    /// Produce a full performance snapshot.
    public func snapshot() -> PerformanceSnapshot {
        let thermal = ProcessInfo.processInfo.thermalState
        let thermalLabel: String = {
            switch thermal {
            case .nominal:  return "nominal"
            case .fair:     return "fair"
            case .serious:  return "serious"
            case .critical: return "critical"
            @unknown default: return "unknown"
            }
        }()

        return PerformanceSnapshot(
            avgSTTLatencyMs: average(for: .sttLatency),
            avgAPILatencyMs: average(for: .apiLatency),
            avgE2ELatencyMs: average(for: .endToEndLatency),
            cacheHitRate: cacheHitRate,
            prefetchHitRate: prefetchHitRate,
            memoryUsageMB: currentMemoryUsageMB(),
            thermalState: thermalLabel,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            totalRequests: totalRequests
        )
    }

    /// Reset all collected metrics (e.g., new session).
    public func reset() {
        metrics.removeAll()
        cacheHits = 0
        cacheMisses = 0
        prefetchHits = 0
        prefetchTotal = 0
        totalRequests = 0
        cleanStreamCompletions = 0
        totalStreamAttempts = 0
        speculativeHits = 0
        speculativeAttempts = 0
        modelE2ELatencyMs.removeAll()
        modelTTFTLatencyMs.removeAll()
        modelTimeouts.removeAll()
        modelAttempts.removeAll()
    }
}
