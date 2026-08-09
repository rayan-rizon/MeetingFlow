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

    /// Select the optimal model for the current network conditions.
    /// Returns the user's preferred model when network is good, downgrades otherwise.
    public func selectModel() async -> GeminiModel {
        // OpenRouter performs provider-level latency routing for DeepSeek. Keep
        // the explicit user choice intact instead of passing it through the
        // legacy Gemini-only Rust tier table.
        if userPreferredModel == .deepSeekV4Flash {
            return userPreferredModel
        }
        #if canImport(MeetingFlowCore)
        // Tier table + latency-fallback decision live in the shared Rust core.
        // The network-quality measurement (currentTier / overrideActive) and the
        // PerformanceProfiler downgrade signal stay native and are passed in.
        let tierAdjusted = MeetingFlowCore.selectModel(
            currentTier: currentTier.toRust(),
            preferredModel: userPreferredModel.toRust(),
            overrideActive: overrideActive,
            shouldDowngrade: false
        ).toSwift()

        let shouldDowngrade = await PerformanceProfiler.shared.shouldDowngrade(model: tierAdjusted)
        guard shouldDowngrade else { return tierAdjusted }

        let downgraded = MeetingFlowCore.latencyFallback(model: tierAdjusted.toRust()).toSwift()
        if downgraded != tierAdjusted {
            AppLogger.network.warning(
                "AdaptiveModelSelector: latency override \(tierAdjusted.rawValue, privacy: .public) → \(downgraded.rawValue, privacy: .public)"
            )
        }
        return downgraded
        #else
        let tierAdjusted: GeminiModel
        if overrideActive {
            switch currentTier {
            case .excellent, .good:
                tierAdjusted = userPreferredModel
            case .fair:
                // Downgrade to Flash if user was on Pro
                switch userPreferredModel {
                case .gemini25Pro, .gemini3Pro:
                    tierAdjusted = .gemini25Flash
                default:
                    tierAdjusted = userPreferredModel
                }
            case .poor:
                // Use the lightest available model
                tierAdjusted = .gemini25FlashLite
            case .offline:
                // Templates only — model won't be used, but return cheapest
                tierAdjusted = .gemini25FlashLite
            }
        } else {
            tierAdjusted = userPreferredModel
        }

        // Latency-based override: if the chosen model has been consistently slow recently,
        // step down one tier to protect live-meeting responsiveness.
        let shouldDowngrade = await PerformanceProfiler.shared.shouldDowngrade(model: tierAdjusted)
        guard shouldDowngrade else { return tierAdjusted }

        let downgraded = latencyFallback(for: tierAdjusted)
        if downgraded != tierAdjusted {
            AppLogger.network.warning(
                "AdaptiveModelSelector: latency override \(tierAdjusted.rawValue, privacy: .public) → \(downgraded.rawValue, privacy: .public)"
            )
        }
        return downgraded
        #endif
    }

    /// Whether the model is currently being overridden from user preference.
    public var isOverridden: Bool { overrideActive }

    /// Current network quality tier.
    public var networkTier: NetworkQualityTier { currentTier }

    #if !canImport(MeetingFlowCore)
    private func latencyFallback(for model: GeminiModel) -> GeminiModel {
        switch model {
        case .deepSeekV4Flash:
            return .deepSeekV4Flash
        case .gemini3Pro, .gemini25Pro:
            return .gemini25Flash
        case .gemini3Flash, .gemini25Flash, .gemini2Flash:
            return .gemini25FlashLite
        case .gemini25FlashLite:
            return .gemini25FlashLite
        }
    }
    #endif
}
