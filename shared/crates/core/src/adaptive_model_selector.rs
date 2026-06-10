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

/// Select the optimal model for the current network conditions.
///
/// Pure port of `AdaptiveModelSelector.selectModel()`. The actor state is passed
/// in: `current_tier`, the user's `preferred_model`, whether the override is
/// `override_active`, and the result of the native
/// `PerformanceProfiler.shouldDowngrade(model:)` await as `should_downgrade`.
///
/// When the override is inactive the user's preference is honored; otherwise the
/// tier table applies. Finally, if `should_downgrade` is true the chosen model is
/// stepped down one tier via `latency_fallback`.
#[uniffi::export]
pub fn select_model(
    current_tier: NetworkQualityTier,
    preferred_model: GeminiModel,
    override_active: bool,
    should_downgrade: bool,
) -> GeminiModel {
    let tier_adjusted = if override_active {
        match current_tier {
            NetworkQualityTier::Excellent | NetworkQualityTier::Good => preferred_model,
            NetworkQualityTier::Fair => match preferred_model {
                // Downgrade to Flash if user was on Pro.
                GeminiModel::Gemini25Pro | GeminiModel::Gemini3Pro => GeminiModel::Gemini25Flash,
                _ => preferred_model,
            },
            // Poor / Offline → lightest available model.
            NetworkQualityTier::Poor => GeminiModel::Gemini25FlashLite,
            NetworkQualityTier::Offline => GeminiModel::Gemini25FlashLite,
        }
    } else {
        preferred_model
    };

    if !should_downgrade {
        return tier_adjusted;
    }

    latency_fallback(tier_adjusted)
}

/// Step a model down one tier to protect live responsiveness.
/// Port of `AdaptiveModelSelector.latencyFallback(for:)`.
#[uniffi::export]
pub fn latency_fallback(model: GeminiModel) -> GeminiModel {
    match model {
        GeminiModel::Gemini3Pro | GeminiModel::Gemini25Pro => GeminiModel::Gemini25Flash,
        GeminiModel::Gemini3Flash | GeminiModel::Gemini25Flash | GeminiModel::Gemini2Flash => {
            GeminiModel::Gemini25FlashLite
        }
        GeminiModel::Gemini25FlashLite => GeminiModel::Gemini25FlashLite,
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
    fn test_select_model_override_inactive_honors_preference() {
        // Override off: always the user's preference, regardless of tier.
        for tier in [
            NetworkQualityTier::Excellent,
            NetworkQualityTier::Good,
            NetworkQualityTier::Fair,
            NetworkQualityTier::Poor,
            NetworkQualityTier::Offline,
        ] {
            assert_eq!(
                select_model(tier, GeminiModel::Gemini25Pro, false, false),
                GeminiModel::Gemini25Pro
            );
        }
    }

    #[test]
    fn test_select_model_excellent_and_good_keep_preference() {
        for tier in [NetworkQualityTier::Excellent, NetworkQualityTier::Good] {
            assert_eq!(
                select_model(tier, GeminiModel::Gemini3Pro, true, false),
                GeminiModel::Gemini3Pro
            );
        }
    }

    #[test]
    fn test_select_model_fair_downgrades_pro_to_flash() {
        // Pro variants → Flash on fair networks.
        assert_eq!(
            select_model(
                NetworkQualityTier::Fair,
                GeminiModel::Gemini25Pro,
                true,
                false
            ),
            GeminiModel::Gemini25Flash
        );
        assert_eq!(
            select_model(
                NetworkQualityTier::Fair,
                GeminiModel::Gemini3Pro,
                true,
                false
            ),
            GeminiModel::Gemini25Flash
        );
        // Non-Pro preference is left untouched on fair.
        assert_eq!(
            select_model(
                NetworkQualityTier::Fair,
                GeminiModel::Gemini25Flash,
                true,
                false
            ),
            GeminiModel::Gemini25Flash
        );
        assert_eq!(
            select_model(
                NetworkQualityTier::Fair,
                GeminiModel::Gemini25FlashLite,
                true,
                false
            ),
            GeminiModel::Gemini25FlashLite
        );
        assert_eq!(
            select_model(
                NetworkQualityTier::Fair,
                GeminiModel::Gemini3Flash,
                true,
                false
            ),
            GeminiModel::Gemini3Flash
        );
    }

    #[test]
    fn test_select_model_poor_and_offline_use_flash_lite() {
        for tier in [NetworkQualityTier::Poor, NetworkQualityTier::Offline] {
            for pref in [
                GeminiModel::Gemini25Pro,
                GeminiModel::Gemini3Pro,
                GeminiModel::Gemini25Flash,
                GeminiModel::Gemini3Flash,
            ] {
                assert_eq!(
                    select_model(tier, pref, true, false),
                    GeminiModel::Gemini25FlashLite
                );
            }
        }
    }

    #[test]
    fn test_select_model_applies_latency_fallback_when_downgrading() {
        // Override off, preference Pro, but should_downgrade=true → latency_fallback(Pro)=Flash.
        assert_eq!(
            select_model(
                NetworkQualityTier::Good,
                GeminiModel::Gemini25Pro,
                false,
                true
            ),
            GeminiModel::Gemini25Flash
        );
        // Override on, fair tier downgrades Pro→Flash, then latency fallback Flash→FlashLite.
        assert_eq!(
            select_model(
                NetworkQualityTier::Fair,
                GeminiModel::Gemini25Pro,
                true,
                true
            ),
            GeminiModel::Gemini25FlashLite
        );
        // FlashLite is already lowest → latency fallback is a no-op.
        assert_eq!(
            select_model(
                NetworkQualityTier::Good,
                GeminiModel::Gemini25FlashLite,
                false,
                true
            ),
            GeminiModel::Gemini25FlashLite
        );
    }

    #[test]
    fn test_latency_fallback_table() {
        assert_eq!(
            latency_fallback(GeminiModel::Gemini3Pro),
            GeminiModel::Gemini25Flash
        );
        assert_eq!(
            latency_fallback(GeminiModel::Gemini25Pro),
            GeminiModel::Gemini25Flash
        );
        assert_eq!(
            latency_fallback(GeminiModel::Gemini3Flash),
            GeminiModel::Gemini25FlashLite
        );
        assert_eq!(
            latency_fallback(GeminiModel::Gemini25Flash),
            GeminiModel::Gemini25FlashLite
        );
        assert_eq!(
            latency_fallback(GeminiModel::Gemini2Flash),
            GeminiModel::Gemini25FlashLite
        );
        assert_eq!(
            latency_fallback(GeminiModel::Gemini25FlashLite),
            GeminiModel::Gemini25FlashLite
        );
    }
}
