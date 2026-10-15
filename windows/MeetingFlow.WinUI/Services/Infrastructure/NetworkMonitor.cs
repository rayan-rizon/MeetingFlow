using System;
using System.Diagnostics;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Network quality tier classification.
/// </summary>
public enum NetworkQualityTier
{
    Good,
    Fair,
    Poor,
    Offline
}

/// <summary>
/// Monitors internet connectivity, latency quality, and connection type.
/// WinUI 3 version — no WPF dependencies.
/// </summary>
public class NetworkMonitor
{
    public static NetworkMonitor Shared { get; } = new();
    private const int ProbeIntervalSeconds = 90;
    private readonly HttpClient _httpClient = new() { Timeout = TimeSpan.FromSeconds(5) };

    private Timer? _probeTimer;

    public bool IsConnected { get; private set; } = true;
    public int LastLatencyMs { get; private set; }
    public NetworkQualityTier QualityTier { get; private set; } = NetworkQualityTier.Good;
    public string ConnectionType { get; private set; } = "Unknown";

    public event EventHandler<bool>? ConnectivityChanged;
    public event EventHandler<NetworkQualityTier>? QualityChanged;

    private NetworkMonitor()
    {
        NetworkChange.NetworkAvailabilityChanged += OnNetworkAvailabilityChanged;
        DetectConnectionType();
        CheckConnectivity();
    }

    public void Start()
    {
        _probeTimer?.Dispose();
        _probeTimer = new Timer(_ => MeasureLatency(), null,
            TimeSpan.FromSeconds(5),
            TimeSpan.FromSeconds(ProbeIntervalSeconds));
        AppLogger.Net.Info("NetworkMonitor started with periodic latency probing");
    }

    public void Stop()
    {
        _probeTimer?.Dispose();
        _probeTimer = null;
        AppLogger.Net.Info("NetworkMonitor stopped");
    }

    private void OnNetworkAvailabilityChanged(object? sender, NetworkAvailabilityEventArgs e)
    {
        DetectConnectionType();

        if (!e.IsAvailable)
        {
            UpdateConnectivityState(false, 0, "Network availability changed");
            UpdateQualityTier(NetworkQualityTier.Offline);
            return;
        }

        _ = CheckConnectivityAsync();
    }

    public async Task<bool> CheckConnectivityAsync()
    {
        bool previousState = IsConnected;

        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, "https://www.gstatic.com/generate_204");
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(4));
            var stopwatch = Stopwatch.StartNew();
            using var response = await _httpClient.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cts.Token);
            stopwatch.Stop();

            IsConnected = response.IsSuccessStatusCode || IsReachableStatus(response.StatusCode);
            LastLatencyMs = IsConnected ? (int)stopwatch.ElapsedMilliseconds : 0;
        }
        catch
        {
            IsConnected = false;
            LastLatencyMs = 0;
        }

        if (IsConnected != previousState)
        {
            ConnectivityChanged?.Invoke(this, IsConnected);
            EventBus.Shared.PublishNetworkStatus(IsConnected);
            AppLogger.Net.Info($"Network connectivity changed: {(IsConnected ? "Online" : "Offline")} via {ConnectionType}");

            if (IsConnected)
                MeasureLatency();
            else
                UpdateQualityTier(NetworkQualityTier.Offline);
        }

        return IsConnected;
    }

    public void CheckConnectivity() => _ = CheckConnectivityAsync();

    public void MeasureLatency()
    {
        if (!IsConnected) return;

        _ = Task.Run(async () =>
        {
            try
            {
                // Time the backend every answer goes through, not Google's retired
                // Gemini host. Any HTTP status counts: only the round trip matters.
                using var request = new HttpRequestMessage(HttpMethod.Head, SupabaseService.HealthProbeUrl);
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                var stopwatch = Stopwatch.StartNew();
                using var response = await _httpClient.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cts.Token);
                stopwatch.Stop();

                LastLatencyMs = (int)stopwatch.ElapsedMilliseconds;
                var tier = ClassifyQuality(LastLatencyMs);
                UpdateQualityTier(tier);

                if (LastLatencyMs > AppConfig.NetworkLatencyWarningMs)
                    AppLogger.Net.Warning($"Network latency high: {LastLatencyMs}ms (tier: {QualityTier})");
            }
            catch
            {
                QualityTier = NetworkQualityTier.Poor;
                LastLatencyMs = 999;
            }
        });
    }

    private static NetworkQualityTier ClassifyQuality(int latencyMs)
    {
        if (latencyMs <= 100) return NetworkQualityTier.Good;
        if (latencyMs <= AppConfig.NetworkLatencyWarningMs) return NetworkQualityTier.Fair;
        return NetworkQualityTier.Poor;
    }

    private void UpdateQualityTier(NetworkQualityTier tier)
    {
        if (QualityTier == tier) return;
        QualityTier = tier;
        QualityChanged?.Invoke(this, tier);
        EventBus.Shared.PublishNetworkQualityChanged(tier);
    }

    private void DetectConnectionType()
    {
        try
        {
            foreach (var iface in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (iface.OperationalStatus != OperationalStatus.Up ||
                    iface.NetworkInterfaceType == NetworkInterfaceType.Loopback)
                    continue;

                ConnectionType = iface.NetworkInterfaceType switch
                {
                    NetworkInterfaceType.Wireless80211 => "WiFi",
                    NetworkInterfaceType.Ethernet or
                    NetworkInterfaceType.GigabitEthernet or
                    NetworkInterfaceType.FastEthernetT or
                    NetworkInterfaceType.FastEthernetFx => "Ethernet",
                    NetworkInterfaceType.Wwanpp or
                    NetworkInterfaceType.Wwanpp2 => "Cellular",
                    _ => "Other"
                };
                return;
            }
            ConnectionType = "Unknown";
        }
        catch
        {
            ConnectionType = "Unknown";
        }
    }

    private static bool IsReachableStatus(HttpStatusCode statusCode)
        => statusCode is HttpStatusCode.BadRequest
            or HttpStatusCode.Unauthorized
            or HttpStatusCode.Forbidden
            or HttpStatusCode.NotFound
            or HttpStatusCode.MethodNotAllowed;

    private void UpdateConnectivityState(bool isConnected, int latencyMs, string reason)
    {
        IsConnected = isConnected;
        LastLatencyMs = latencyMs;
        ConnectivityChanged?.Invoke(this, IsConnected);
        EventBus.Shared.PublishNetworkStatus(IsConnected);
        AppLogger.Net.Info($"{reason}: {IsConnected}");
    }
}
