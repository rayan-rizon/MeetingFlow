using System;
using System.Diagnostics;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.Windows.Services;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Monitors internet connectivity to fallback to offline templates or local Whisper.
/// Mirrors macOS NetworkMonitorService.
/// </summary>
public class NetworkMonitor
{
    public static NetworkMonitor Shared { get; } = new();
    private const string ProxyProbeUrl = "https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/ai-proxy";
    private readonly HttpClient _httpClient = new() { Timeout = TimeSpan.FromSeconds(5) };

    public bool IsConnected { get; private set; } = true;
    public int LastLatencyMs { get; private set; }

    public event EventHandler<bool>? ConnectivityChanged;

    private NetworkMonitor()
    {
        NetworkChange.NetworkAvailabilityChanged += OnNetworkAvailabilityChanged;
        CheckConnectivity();
    }

    private void OnNetworkAvailabilityChanged(object? sender, NetworkAvailabilityEventArgs e)
    {
        if (!e.IsAvailable)
        {
            UpdateConnectivityState(false, 0, "Network availability changed");
            return;
        }

        _ = CheckConnectivityAsync();
    }

    public async Task<bool> CheckConnectivityAsync()
    {
        bool previousState = IsConnected;
        
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, ProxyProbeUrl);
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
            AppLogger.Core.Info($"Network connectivity confirmed: {IsConnected}");
        }

        return IsConnected;
    }

    public void CheckConnectivity()
    {
        _ = CheckConnectivityAsync();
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
        AppLogger.Core.Info($"{reason}: {IsConnected}");
    }
}
