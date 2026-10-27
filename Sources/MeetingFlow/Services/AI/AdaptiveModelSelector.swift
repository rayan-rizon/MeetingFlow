import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — adaptive model-selection logic
#endif

// MARK: - Network Quality Tier

/// Abstracted network quality classification based on measured latency.
public enum NetworkQualityTier: String, Sendable, Comparable {
    case excellent = "excellent"    // < 50ms
    case good      = "good"        // < 150ms
    case fair      = "fair"        // < 300ms
    case poor      = "poor"        // >= 300ms
    case offline   = "offline"

    private var sortOrder: Int {
        switch self {
        case .excellent: return 4
        case .good:      return 3
        case .fair:      return 2
        case .poor:      return 1
        case .offline:   return 0
        }
    }

    public static func < (lhs: NetworkQualityTier, rhs: NetworkQualityTier) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }

    /// Derive tier from a latency value in milliseconds.
    public static func from(latencyMs: Int) -> NetworkQualityTier {
        #if canImport(MeetingFlowCore)
        return MeetingFlowCore.networkQualityTierFromLatency(latencyMs: Int32(latencyMs)).toSwift()
        #else
        switch latencyMs {
        case ..<50:   return .excellent
        case ..<150:  return .good
        case ..<300:  return .fair
        default:      return .poor
        }
        #endif
    }
}

// MARK: - AdaptiveModelSelector

/// Automatically selects the optimal Gemini model based on current network quality.
/// Downgrades to faster/cheaper models when network is slow, upgrades when fast.
public actor AdaptiveModelSelector {

    // MARK: - Singleton

    public static let shared = AdaptiveModelSelector()

    // MARK: - State

    private var currentTier: NetworkQualityTier = .good
    private var userPreferredModel: GeminiModel = AppConfig.primaryGeminiModel
    private var overrideActive: Bool = false

    // MARK: - Init

    private init() {}

    // MARK: - Public API

    /// Update the network quality tier. Called by enhanced `NetworkMonitorService`.
    public func updateNetworkQuality(_ tier: NetworkQualityTier) {
        let previousTier = currentTier
        currentTier = tier

        if previousTier != tier {
            AppLogger.network.info("AdaptiveModelSelector: network quality changed \(previousTier.rawValue, privacy: .public) → \(tier.rawValue, privacy: .public)")
            #if canImport(MeetingFlowCore)
            overrideActive = MeetingFlowCore.shouldOverrideForTier(tier: tier.toRust())
            #else
            overrideActive = tier < .good
            #endif
        }
    }

    /// Set the user's preferred model (from settings).
    public func setUserPreference(_ model: GeminiModel) {
        userPreferredModel = model
    }

    /// Select the model for this request. The decision lives in the shared Rust
    /// core: the network tier no longer changes the model (both answer models
    /// are remote and equally affected by a slow link); measured sustained
    /// slowness of the chosen model steps it down to DeepSeek V4 Flash.
    public func selectModel() async -> GeminiModel {
        let preferred = userPreferredModel
        let shouldDowngrade = await PerformanceProfiler.shared.shouldDowngrade(model: preferred)
        let selected = MeetingFlowCore.selectModel(
            currentTier: currentTier.toRust(),
            preferredModel: preferred.toRust(),
            overrideActive: overrideActive,
            shouldDowngrade: shouldDowngrade
        ).toSwift()
        if selected != preferred {
            AppLogger.network.warning(
                "AdaptiveModelSelector: latency override \(preferred.rawValue, privacy: .public) → \(selected.rawValue, privacy: .public)"
            )
        }
        return selected
    }

    /// Whether the model is currently being overridden from user preference.
    public var isOverridden: Bool { overrideActive }

    /// The model a consistently slow `model` steps down to (itself when it has
    /// no faster step).
    public nonisolated static func latencyFallback(for model: GeminiModel) -> GeminiModel {
        MeetingFlowCore.latencyFallback(model: model.toRust()).toSwift()
    }

    /// Current network quality tier.
    public var networkTier: NetworkQualityTier { currentTier }

}
