using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Small Windows-side model selector that mirrors the macOS adaptive downgrade behavior.
///
/// The tier classification + tier→model decision table live in the shared Rust
/// core; the network-quality measurement (connectivity / latency) stays native
/// and is passed in. Mirrors macOS 8d477f5f. The native decision table is
/// retained as <see cref="SelectModelNative"/> for WinUIParityTests / fallback.
/// </summary>
public sealed class AdaptiveModelSelector
{
    public static readonly AdaptiveModelSelector Shared = new();

    private AdaptiveModelSelector() { }

    public string SelectModel(string preferredModel, NetworkMonitor networkMonitor, bool adaptiveEnabled)
    {
        // OpenRouter already sorts DeepSeek providers by live latency. Preserve
        // that explicit model instead of sending it through the Gemini-only
        // shared tier table.
        if (preferredModel.StartsWith("deepseek/", StringComparison.OrdinalIgnoreCase))
        {
            return preferredModel;
        }
        // Platform connectivity / preference gating stays native.
        if (!adaptiveEnabled || !networkMonitor.IsConnected)
        {
            return networkMonitor.IsConnected ? preferredModel : "gemini-2.5-flash";
        }

        // Derive the network tier from the measured latency, then let the shared
        // core apply the tier table. overrideActive mirrors the macOS
        // updateNetworkQuality transition (tier < good). No PerformanceProfiler
        // downgrade signal exists on Windows, so shouldDowngrade is false.
        var tier = CoreMethods.NetworkQualityTierFromLatency(networkMonitor.LastLatencyMs);
        bool overrideActive = CoreMethods.ShouldOverrideForTier(tier);

        return CoreMethods.SelectModel(
            tier,
            CoreMappings.ParseGeminiModel(preferredModel),
            overrideActive,
            shouldDowngrade: false).ToModelId();
    }

    /// <summary>
    /// Called by NetworkMonitor when latency is measured.
    /// Stores the latest latency for model selection decisions.
    /// </summary>
    public void UpdateNetworkLatency(int latencyMs)
    {
        _lastKnownLatencyMs = latencyMs;
    }

    private int _lastKnownLatencyMs;

    /// <summary>
    /// Native (pre-Rust) latency→model selection. Retained for WinUIParityTests
    /// comparison and as a fallback if the core is unavailable.
    /// </summary>
    private string SelectModelNative(string preferredModel, NetworkMonitor networkMonitor, bool adaptiveEnabled)
    {
        if (!adaptiveEnabled || !networkMonitor.IsConnected)
        {
            return networkMonitor.IsConnected ? preferredModel : "gemini-2.5-flash";
        }

        return networkMonitor.LastLatencyMs switch
        {
            > 0 and < 150 => preferredModel,
            >= 150 and < AppConfig.AdaptiveModelLatencyThresholdMs => DowngradeToFlash(preferredModel),
            _ => "gemini-2.5-flash",
        };
    }

    private static string DowngradeToFlash(string preferredModel)
    {
        return preferredModel.Contains("pro")
            ? "gemini-2.5-flash"
            : preferredModel;
    }
}
