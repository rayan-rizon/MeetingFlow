using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Windows-side model selection, delegated to the shared Rust core (macOS
/// parity). The network tier no longer changes the model — both answer models
/// are remote and equally affected by a slow link — and Windows has no latency
/// profiler feeding a downgrade signal, so this returns the (plan-clamped)
/// preferred model. The core call is kept so a future downgrade signal lands in
/// one place.
/// </summary>
public sealed class AdaptiveModelSelector
{
    public static readonly AdaptiveModelSelector Shared = new();

    private AdaptiveModelSelector() { }

    public string SelectModel(string preferredModel, NetworkMonitor networkMonitor, bool adaptiveEnabled)
    {
        if (!adaptiveEnabled || !networkMonitor.IsConnected)
        {
            return preferredModel;
        }

        var tier = CoreMethods.NetworkQualityTierFromLatency(networkMonitor.LastLatencyMs);
        return CoreMethods.SelectModel(
            tier,
            CoreMappings.ParseGeminiModel(preferredModel),
            CoreMethods.ShouldOverrideForTier(tier),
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
}
