namespace MeetingFlow.Windows.Services;

/// <summary>
/// Small Windows-side model selector that mirrors the macOS adaptive downgrade behavior.
/// </summary>
public sealed class AdaptiveModelSelector
{
    public static readonly AdaptiveModelSelector Shared = new();

    private AdaptiveModelSelector() { }

    public string SelectModel(string preferredModel, NetworkMonitor networkMonitor, bool adaptiveEnabled)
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

    /// <summary>
    /// Called by NetworkMonitor when latency is measured.
    /// Stores the latest latency for model selection decisions.
    /// </summary>
    public void UpdateNetworkLatency(int latencyMs)
    {
        _lastKnownLatencyMs = latencyMs;
    }

    private int _lastKnownLatencyMs;

    private static string DowngradeToFlash(string preferredModel)
    {
        return preferredModel.Contains("pro")
            ? "gemini-2.5-flash"
            : preferredModel;
    }
}
