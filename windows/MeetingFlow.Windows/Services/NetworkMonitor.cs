using System;
using System.Net.NetworkInformation;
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
        IsConnected = e.IsAvailable;
        ConnectivityChanged?.Invoke(this, IsConnected);
        EventBus.Shared.PublishNetworkStatus(IsConnected);
        AppLogger.Core.Info($"Network availability changed: {IsConnected}");
    }

    public async Task<bool> CheckConnectivityAsync()
    {
        bool previousState = IsConnected;
        
        try
        {
            using var ping = new Ping();
            var started = DateTime.UtcNow;
            var reply = await ping.SendPingAsync("8.8.8.8", 3000);
            IsConnected = reply.Status == IPStatus.Success;
            LastLatencyMs = IsConnected
                ? (int)(DateTime.UtcNow - started).TotalMilliseconds
                : 0;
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
}
