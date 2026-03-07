import Foundation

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
        switch latencyMs {
        case ..<50:   return .excellent
        case ..<150:  return .good
        case ..<300:  return .fair
        default:      return .poor
        }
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
            overrideActive = tier < .good
        }
    }

    /// Set the user's preferred model (from settings).
    public func setUserPreference(_ model: GeminiModel) {
        userPreferredModel = model
    }

    /// Select the optimal model for the current network conditions.
    /// Returns the user's preferred model when network is good, downgrades otherwise.
    public func selectModel() -> GeminiModel {
        guard overrideActive else { return userPreferredModel }

        switch currentTier {
        case .excellent, .good:
            return userPreferredModel
        case .fair:
            // Downgrade to Flash if user was on Pro
            switch userPreferredModel {
            case .gemini25Pro, .gemini3Pro:
                return .gemini25Flash
            default:
                return userPreferredModel
            }
        case .poor:
            // Use the lightest available model
            return .gemini25FlashLite
        case .offline:
            // Templates only — model won't be used, but return cheapest
            return .gemini25FlashLite
        }
    }

    /// Whether the model is currently being overridden from user preference.
    public var isOverridden: Bool { overrideActive }

    /// Current network quality tier.
    public var networkTier: NetworkQualityTier { currentTier }
}
