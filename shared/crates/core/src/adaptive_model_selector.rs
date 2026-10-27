//! Adaptive model selection based on measured network quality.
//!
//! Port of the PURE tier→model decision logic in `AdaptiveModelSelector.swift`:
//! the `NetworkQualityTier` classification, the tier/preference→model table, and
//! the latency fallback. The live `PerformanceProfiler.shouldDowngrade` await is
//! taken as an input (`should_downgrade`) so this stays pure; the platform layer
//! owns the actor state (current tier, user preference, override flag) and feeds
//! it in.

use crate::models::GeminiModel;

// ─────────────────────────────────────────────
// MARK: - Network Quality Tier
// ─────────────────────────────────────────────

/// Abstracted network quality classification based on measured latency.
/// Mirrors the Swift `NetworkQualityTier` enum (ordering: offline < poor < fair
/// < good < excellent).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum NetworkQualityTier {
    Excellent, // < 50ms
    Good,      // < 150ms
    Fair,      // < 300ms
    Poor,      // >= 300ms
    Offline,
}

impl NetworkQualityTier {
    /// Port of the Swift private `sortOrder` used for `Comparable`.
    fn sort_order(self) -> i32 {
        match self {
            NetworkQualityTier::Excellent => 4,
            NetworkQualityTier::Good => 3,
            NetworkQualityTier::Fair => 2,
            NetworkQualityTier::Poor => 1,
            NetworkQualityTier::Offline => 0,
        }
    }

    /// `lhs < rhs`, mirroring Swift's `Comparable` conformance on `sortOrder`.
    fn is_below(self, other: NetworkQualityTier) -> bool {
        self.sort_order() < other.sort_order()
    }
}

/// Derive a tier from a latency value in milliseconds.
/// Port of `NetworkQualityTier.from(latencyMs:)`.
///
/// Note: like Swift, this never returns `.offline` — that state is set
/// explicitly by the network monitor, not derived from a latency sample.
#[uniffi::export]
pub fn network_quality_tier_from_latency(latency_ms: i32) -> NetworkQualityTier {
    if latency_ms < 50 {
        NetworkQualityTier::Excellent
    } else if latency_ms < 150 {
        NetworkQualityTier::Good
    } else if latency_ms < 300 {
        NetworkQualityTier::Fair
    } else {
        NetworkQualityTier::Poor
    }
}

/// Whether a tier change should activate the model override.
/// Port of the Swift `updateNetworkQuality` transition `overrideActive = tier < .good`.
#[uniffi::export]
pub fn should_override_for_tier(tier: NetworkQualityTier) -> bool {
    tier.is_below(NetworkQualityTier::Good)
}

// ─────────────────────────────────────────────
// MARK: - Model Selection
// ─────────────────────────────────────────────

/// Select the model for the current conditions.
///
/// Both answer models are served remotely through the same proxy, so the
/// network tier no longer picks a "lighter" model — a slow link slows either
/// one equally, and the lighter Gemini tiers it used to fall back to are gone.
/// `current_tier` and `override_active` are kept for the platform contract.
/// Sustained slowness of the chosen model itself (`should_downgrade`, measured
/// by the platform profiler) still steps it down via `latency_fallback`.
#[uniffi::export]
pub fn select_model(
    current_tier: NetworkQualityTier,
    preferred_model: GeminiModel,
    override_active: bool,
    should_downgrade: bool,
) -> GeminiModel {
    let _ = (current_tier, override_active);
    if should_downgrade {
        latency_fallback(preferred_model)
    } else {
        preferred_model
    }
}

/// Step a consistently slow model down to the faster one. DeepSeek V4 Flash
/// reaches its first token in ~0.44 s against GPT-6 Luna's ~1.2 s, at lower
/// accuracy, so this is a responsiveness trade taken only under measured
/// sustained slowness. A slow Claude Sonnet steps down to GPT-6 Luna rather
/// than all the way to the least accurate model.
#[uniffi::export]
pub fn latency_fallback(model: GeminiModel) -> GeminiModel {
    match model {
        GeminiModel::ClaudeSonnet55 => GeminiModel::Gpt6Luna,
        GeminiModel::Gpt6Luna
        | GeminiModel::DeepSeekV4Flash
        | GeminiModel::ClaudeHaiku55
        | GeminiModel::DeepSeekV41Flash
        | GeminiModel::Glm53Flash => GeminiModel::DeepSeekV4Flash,
    }
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_tier_from_latency_bands() {
        assert_eq!(
            network_quality_tier_from_latency(0),
            NetworkQualityTier::Excellent
        );
        assert_eq!(
            network_quality_tier_from_latency(49),
            NetworkQualityTier::Excellent
        );
        // 50 is the boundary → no longer Excellent.
        assert_eq!(
            network_quality_tier_from_latency(50),
            NetworkQualityTier::Good
        );
        assert_eq!(
            network_quality_tier_from_latency(149),
            NetworkQualityTier::Good
        );
        assert_eq!(
            network_quality_tier_from_latency(150),
            NetworkQualityTier::Fair
        );
        assert_eq!(
            network_quality_tier_from_latency(299),
            NetworkQualityTier::Fair
        );
        assert_eq!(
            network_quality_tier_from_latency(300),
            NetworkQualityTier::Poor
        );
        assert_eq!(
            network_quality_tier_from_latency(5000),
            NetworkQualityTier::Poor
        );
    }

    #[test]
    fn test_should_override_for_tier() {
        // tier < .good → override.
        assert!(should_override_for_tier(NetworkQualityTier::Fair));
        assert!(should_override_for_tier(NetworkQualityTier::Poor));
        assert!(should_override_for_tier(NetworkQualityTier::Offline));
        // good / excellent → no override.
        assert!(!should_override_for_tier(NetworkQualityTier::Good));
        assert!(!should_override_for_tier(NetworkQualityTier::Excellent));
    }

    #[test]
    fn test_select_model_honors_preference_on_every_network_tier() {
        for tier in [
            NetworkQualityTier::Excellent,
            NetworkQualityTier::Good,
            NetworkQualityTier::Fair,
            NetworkQualityTier::Poor,
            NetworkQualityTier::Offline,
        ] {
            for override_active in [false, true] {
                assert_eq!(
                    select_model(tier, GeminiModel::Gpt6Luna, override_active, false),
                    GeminiModel::Gpt6Luna
                );
            }
        }
    }

    #[test]
    fn test_sustained_slowness_steps_down_to_the_faster_model() {
        assert_eq!(
            select_model(NetworkQualityTier::Good, GeminiModel::Gpt6Luna, false, true),
            GeminiModel::DeepSeekV4Flash
        );
        assert_eq!(latency_fallback(GeminiModel::Gpt6Luna), GeminiModel::DeepSeekV4Flash);
        assert_eq!(latency_fallback(GeminiModel::ClaudeHaiku55), GeminiModel::DeepSeekV4Flash);
        assert_eq!(latency_fallback(GeminiModel::ClaudeSonnet55), GeminiModel::Gpt6Luna);
        assert_eq!(
            latency_fallback(GeminiModel::DeepSeekV4Flash),
            GeminiModel::DeepSeekV4Flash
        );
    }
}
