using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Lightweight HTTP + WebSocket companion server for the Windows shell.
/// Serves the bundled companion page over LAN and streams response events to phones.
/// </summary>
public sealed class LocalWebServer : INotifyPropertyChanged, IDisposable
{
    public static readonly LocalWebServer Shared = new();

    private readonly object _clientsLock = new();
    private readonly List<WebSocketClient> _clients = [];

    private TcpListener? _listener;
    private CancellationTokenSource? _serverCts;
    private string _companionHtml = "<html><body><h1>Companion UI not found.</h1></body></html>";
    private bool _isRunning;
    private Uri? _localUrl;
    private int _connectedDevices;
    private string? _pairingSecret;

    private readonly object _tokenLock = new();
    private string _pendingTokens = string.Empty;
    private CancellationTokenSource? _flushCts;
    private Timer? _heartbeatTimer;
    private const int HeartbeatIntervalMs = 15_000;

    private LocalWebServer()
    {
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public bool IsRunning
    {
        get => _isRunning;
        private set => SetField(ref _isRunning, value);
    }

    public Uri? LocalUrl
    {
        get => _localUrl;
        private set => SetField(ref _localUrl, value);
    }

    public int ConnectedDevices
    {
        get => _connectedDevices;
        private set => SetField(ref _connectedDevices, value);
    }

    public void Start()
    {
        if (IsRunning)
        {
            return;
        }

        try
        {
            LoadCompanionHtml();

            _serverCts = new CancellationTokenSource();
            _listener = new TcpListener(IPAddress.Any, 0);
            _listener.Start();

            var port = ((IPEndPoint)_listener.LocalEndpoint).Port;
            _pairingSecret = GeneratePairingSecret();
            LocalUrl = BuildLocalUrl(ResolveLocalAddress(), port, _pairingSecret);
            IsRunning = true;

            EventBus.Shared.OnResponseToken += HandleResponseToken;
            EventBus.Shared.OnResponseGenerationStarted += HandleResponseStarted;
            EventBus.Shared.OnResponseComplete += HandleResponseComplete;

            _ = Task.Run(() => AcceptLoopAsync(_serverCts.Token));

            // Start heartbeat pings to detect dead connections
            _heartbeatTimer = new Timer(_ => SendHeartbeatPings(), null,
                TimeSpan.FromMilliseconds(HeartbeatIntervalMs),
                TimeSpan.FromMilliseconds(HeartbeatIntervalMs));

            AppLogger.UI.Info($"Local companion server listening at {LocalUrl}");
        }
        catch (Exception ex)
        {
            AppLogger.UI.Error("Failed to start local companion server", ex);
            Stop();
        }
    }

    public void Stop()
    {
        _heartbeatTimer?.Dispose();
        _heartbeatTimer = null;

        EventBus.Shared.OnResponseToken -= HandleResponseToken;
        EventBus.Shared.OnResponseGenerationStarted -= HandleResponseStarted;
        EventBus.Shared.OnResponseComplete -= HandleResponseComplete;

        try
        {
            _flushCts?.Cancel();
        }
        catch
        {
        }

        try
        {
            _serverCts?.Cancel();
        }
        catch
        {
        }

        try
        {
            _listener?.Stop();
        }
        catch
        {
        }

        lock (_clientsLock)
        {
            foreach (var client in _clients.ToList())
            {
                client.Dispose();
            }
            _clients.Clear();
        }

        ConnectedDevices = 0;
        LocalUrl = null;
        IsRunning = false;
        lock (_tokenLock)
        {
            _pendingTokens = string.Empty;
        }
        _pairingSecret = null;
        _listener = null;
        _flushCts?.Dispose();
        _flushCts = null;
        _serverCts?.Dispose();
        _serverCts = null;
    }

    public void Dispose()
    {
        Stop();
    }

    private async Task AcceptLoopAsync(CancellationToken cancellationToken)
    {
        if (_listener is null)
        {
            return;
        }

        try
        {
            while (!cancellationToken.IsCancellationRequested)
            {
                var tcpClient = await _listener.AcceptTcpClientAsync(cancellationToken);
                _ = Task.Run(() => HandleClientAsync(tcpClient, cancellationToken), cancellationToken);
            }
        }
        catch (OperationCanceledException)
        {
        }
        catch (ObjectDisposedException)
        {
        }
        catch (Exception ex)
        {
            AppLogger.UI.Error("Local companion accept loop failed", ex);
            Stop();
        }
    }

    private async Task HandleClientAsync(TcpClient tcpClient, CancellationToken cancellationToken)
    {
        NetworkStream? stream = null;
        // When the connection is upgraded to a WebSocket, ownership of the TcpClient/stream
        // transfers to the WebSocketClient (kept alive in _clients). We must NOT dispose it
        // here, or the socket is torn down immediately after the 101 handshake.
        var ownershipTransferred = false;

        try
        {
            stream = tcpClient.GetStream();
            var request = await ReadHttpRequestAsync(stream, cancellationToken);
            if (string.IsNullOrWhiteSpace(request))
            {
                return;
            }

            if (IsWebSocketUpgrade(request))
            {
                if (!IsAuthorized(request))
                {
                    await SendForbiddenResponseAsync(stream, cancellationToken);
                    return;
                }

                await UpgradeToWebSocketAsync(tcpClient, stream, request, cancellationToken);
                ownershipTransferred = true;
                return;
            }

            if (request.StartsWith("GET", StringComparison.OrdinalIgnoreCase))
            {
                if (!IsAuthorized(request))
                {
                    await SendForbiddenResponseAsync(stream, cancellationToken);
                    return;
                }

                await ServeCompanionHtmlAsync(stream, cancellationToken);
            }
        }
        catch (Exception ex)
        {
            AppLogger.UI.Debug($"Local companion client dropped: {ex.Message}");
        }
        finally
        {
            if (!ownershipTransferred)
            {
                try { stream?.Dispose(); } catch { }
                try { tcpClient.Dispose(); } catch { }
            }
        }
    }

    private async Task<string> ReadHttpRequestAsync(NetworkStream stream, CancellationToken cancellationToken)
    {
        var buffer = new byte[4096];
        using var requestBytes = new MemoryStream();

        while (!cancellationToken.IsCancellationRequested)
        {
            int read = await stream.ReadAsync(buffer.AsMemory(0, buffer.Length), cancellationToken);
            if (read <= 0)
            {
                break;
            }

            requestBytes.Write(buffer, 0, read);
            if (requestBytes.Length >= 4)
            {
                var data = requestBytes.ToArray();
                for (int i = 3; i < data.Length; i++)
                {
                    if (data[i - 3] == '\r' && data[i - 2] == '\n' && data[i - 1] == '\r' && data[i] == '\n')
                    {
                        return Encoding.UTF8.GetString(data);
                    }
                }
            }

            if (requestBytes.Length > 16 * 1024)
            {
                break;
            }
        }

        return Encoding.UTF8.GetString(requestBytes.ToArray());
    }

    private static bool IsWebSocketUpgrade(string request)
    {
        return request.IndexOf("Upgrade: websocket", StringComparison.OrdinalIgnoreCase) >= 0;
    }

    private async Task ServeCompanionHtmlAsync(NetworkStream stream, CancellationToken cancellationToken)
    {
        var body = Encoding.UTF8.GetBytes(_companionHtml);
        var header = string.Join("\r\n",
            "HTTP/1.1 200 OK",
            "Content-Type: text/html; charset=utf-8",
            $"Content-Length: {body.Length}",
            "Connection: close",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "",
            "");

        var response = Encoding.UTF8.GetBytes(header).Concat(body).ToArray();
        await stream.WriteAsync(response.AsMemory(0, response.Length), cancellationToken);
        await stream.FlushAsync(cancellationToken);
    }

    private static async Task SendForbiddenResponseAsync(NetworkStream stream, CancellationToken cancellationToken)
    {
        const string bodyText = "Forbidden";
        var body = Encoding.UTF8.GetBytes(bodyText);
        var header = string.Join("\r\n",
            "HTTP/1.1 403 Forbidden",
            "Content-Type: text/plain; charset=utf-8",
            $"Content-Length: {body.Length}",
            "Connection: close",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "",
            "");

        var response = Encoding.UTF8.GetBytes(header).Concat(body).ToArray();
        await stream.WriteAsync(response.AsMemory(0, response.Length), cancellationToken);
        await stream.FlushAsync(cancellationToken);
    }

    private async Task UpgradeToWebSocketAsync(
        TcpClient tcpClient,
        NetworkStream stream,
        string request,
        CancellationToken cancellationToken)
    {
        var acceptKey = BuildAcceptKey(request);
        if (string.IsNullOrWhiteSpace(acceptKey))
        {
            tcpClient.Dispose();
            return;
        }

        var response = string.Join("\r\n",
            "HTTP/1.1 101 Switching Protocols",
            "Upgrade: websocket",
            "Connection: Upgrade",
            $"Sec-WebSocket-Accept: {acceptKey}",
            "",
            "");

        var responseBytes = Encoding.UTF8.GetBytes(response);
        await stream.WriteAsync(responseBytes.AsMemory(0, responseBytes.Length), cancellationToken);
        await stream.FlushAsync(cancellationToken);

        var client = new WebSocketClient(tcpClient, stream);
        AddClient(client);
        _ = Task.Run(() => ReceiveLoopAsync(client, cancellationToken), cancellationToken);
        _ = BroadcastAsync(new Dictionary<string, string>
        {
            ["type"] = "connected",
            ["message"] = "Meeting Flow companion connected"
        });
    }

    private async Task ReceiveLoopAsync(WebSocketClient client, CancellationToken cancellationToken)
    {
        var buffer = new byte[2048];

        try
        {
            while (!cancellationToken.IsCancellationRequested && client.TcpClient.Connected)
            {
                int read = await client.Stream.ReadAsync(buffer.AsMemory(0, buffer.Length), cancellationToken);
                if (read <= 0)
                {
                    break;
                }
            }
        }
        catch
        {
        }
        finally
        {
            RemoveClient(client);
        }
    }

    private void AddClient(WebSocketClient client)
    {
        lock (_clientsLock)
        {
            _clients.Add(client);
            ConnectedDevices = _clients.Count;
        }
    }

    private void RemoveClient(WebSocketClient client)
    {
        lock (_clientsLock)
        {
            if (_clients.Remove(client))
            {
                client.Dispose();
                ConnectedDevices = _clients.Count;
            }
        }
    }

    private async Task BroadcastAsync(IReadOnlyDictionary<string, string> payload)
    {
        WebSocketClient[] snapshot;
        lock (_clientsLock)
        {
            snapshot = _clients.ToArray();
        }

        if (snapshot.Length == 0)
        {
            return;
        }

        var json = JsonSerializer.Serialize(payload);
        var frame = EncodeWebSocketFrame(json);
        var deadClients = new List<WebSocketClient>();

        foreach (var client in snapshot)
        {
            try
            {
                await client.WriteAsync(frame);
            }
            catch
            {
                deadClients.Add(client);
            }
        }

        foreach (var deadClient in deadClients)
        {
            RemoveClient(deadClient);
        }
    }

    private static byte[] EncodeWebSocketFrame(string text)
    {
        var payload = Encoding.UTF8.GetBytes(text);
        using var frame = new MemoryStream();

        frame.WriteByte(0x81);
        if (payload.Length <= 125)
        {
            frame.WriteByte((byte)payload.Length);
        }
        else if (payload.Length <= ushort.MaxValue)
        {
            frame.WriteByte(126);
            frame.WriteByte((byte)((payload.Length >> 8) & 0xFF));
            frame.WriteByte((byte)(payload.Length & 0xFF));
        }
        else
        {
            frame.WriteByte(127);
            for (int i = 7; i >= 0; i--)
            {
                frame.WriteByte((byte)((payload.LongLength >> (i * 8)) & 0xFF));
            }
        }

        frame.Write(payload, 0, payload.Length);
        return frame.ToArray();
    }

    /// <summary>
    /// Send WebSocket ping frames (RFC 6455 opcode 0x89) to detect dead connections.
    /// Matches macOS heartbeat behavior (every 15 seconds).
    /// </summary>
    private void SendHeartbeatPings()
    {
        WebSocketClient[] snapshot;
        lock (_clientsLock)
        {
            snapshot = _clients.ToArray();
        }

        if (snapshot.Length == 0) return;

        // RFC 6455 ping frame: FIN + opcode 0x9, zero-length payload.
        // Route through the per-client WriteAsync lock so pings never interleave with
        // broadcast frames on the same NetworkStream.
        var pingFrame = new byte[] { 0x89, 0x00 };

        foreach (var client in snapshot)
        {
            _ = SendPingAsync(client, pingFrame);
        }
    }

    private async Task SendPingAsync(WebSocketClient client, byte[] pingFrame)
    {
        try
        {
            await client.WriteAsync(pingFrame);
        }
        catch
        {
            RemoveClient(client);
        }
    }

    private void HandleResponseToken(string token)
    {
        lock (_tokenLock)
        {
            _pendingTokens += token;

            if (_flushCts == null)
            {
                _flushCts = new CancellationTokenSource();
                var flushToken = _flushCts.Token;
                _ = Task.Run(async () =>
                {
                    try
                    {
                        await Task.Delay(50, flushToken);
                        FlushTokens();
                    }
                    catch (OperationCanceledException)
                    {
                    }
                });
            }
        }
    }

    private void FlushTokens()
    {
        string batch;
        lock (_tokenLock)
        {
            _flushCts?.Cancel();
            _flushCts?.Dispose();
            _flushCts = null;

            batch = _pendingTokens;
            if (string.IsNullOrEmpty(batch)) return;

            _pendingTokens = string.Empty;
        }

        _ = BroadcastAsync(new Dictionary<string, string>
        {
            ["type"] = "token",
            ["text"] = batch
        });
    }

    private void HandleResponseStarted(Guid responseId)
    {
        _ = BroadcastAsync(new Dictionary<string, string>
        {
            ["type"] = "generating"
        });
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        FlushTokens();
        _ = BroadcastAsync(new Dictionary<string, string>
        {
            ["type"] = "complete",
            ["text"] = evt.FullText,
            ["category"] = evt.QuestionCategory
        });
    }

    private void LoadCompanionHtml()
    {
        try
        {
            var candidatePaths = new[]
            {
                Path.Combine(AppContext.BaseDirectory, "companion.html"),
                Path.Combine(Directory.GetCurrentDirectory(), "Sources", "MeetingFlow", "Resources", "companion.html")
            };

            var path = candidatePaths.FirstOrDefault(File.Exists);
            if (path is not null)
            {
                _companionHtml = File.ReadAllText(path);
                return;
            }

            AppLogger.UI.Warning("companion.html was not found in the Windows bundle");
        }
        catch (Exception ex)
        {
            AppLogger.UI.Error("Failed to load companion.html", ex);
        }
    }

    private static string ResolveLocalAddress()
    {
        foreach (var networkInterface in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (networkInterface.OperationalStatus != OperationalStatus.Up ||
                networkInterface.NetworkInterfaceType == NetworkInterfaceType.Loopback)
            {
                continue;
            }

            var ipProps = networkInterface.GetIPProperties();
            foreach (var address in ipProps.UnicastAddresses)
            {
                if (address.Address.AddressFamily == AddressFamily.InterNetwork &&
                    !IPAddress.IsLoopback(address.Address))
                {
                    return address.Address.ToString();
                }
            }
        }

        return "127.0.0.1";
    }

    private static string? BuildAcceptKey(string request)
    {
        const string header = "Sec-WebSocket-Key:";
        var start = request.IndexOf(header, StringComparison.OrdinalIgnoreCase);
        if (start < 0)
        {
            return null;
        }

        start += header.Length;
        var end = request.IndexOf("\r\n", start, StringComparison.Ordinal);
        if (end < 0)
        {
            return null;
        }

        var key = request[start..end].Trim();
        if (string.IsNullOrWhiteSpace(key))
        {
            return null;
        }

        var combined = Encoding.ASCII.GetBytes($"{key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11");
        var hash = SHA1.HashData(combined);
        return Convert.ToBase64String(hash);
    }

    private static Uri BuildLocalUrl(string host, int port, string pairingSecret)
    {
        return new Uri($"http://{host}:{port}/?pair={Uri.EscapeDataString(pairingSecret)}");
    }

    private static string GeneratePairingSecret()
    {
        Span<byte> bytes = stackalloc byte[24];
        RandomNumberGenerator.Fill(bytes);
        return Convert.ToBase64String(bytes)
            .TrimEnd('=')
            .Replace('+', '-')
            .Replace('/', '_');
    }

    private bool IsAuthorized(string request)
    {
        if (string.IsNullOrWhiteSpace(_pairingSecret))
        {
            return false;
        }

        var target = ExtractRequestTarget(request);
        if (string.IsNullOrWhiteSpace(target))
        {
            return false;
        }

        if (!Uri.TryCreate($"http://localhost{target}", UriKind.Absolute, out var uri))
        {
            return false;
        }

        var query = ParseQuery(uri.Query);
        if (!query.TryGetValue("pair", out var providedSecret) || providedSecret is null)
        {
            return false;
        }

        // Fixed-time comparison to avoid leaking the pairing secret via timing.
        var expected = Encoding.UTF8.GetBytes(_pairingSecret);
        var provided = Encoding.UTF8.GetBytes(providedSecret);
        return CryptographicOperations.FixedTimeEquals(expected, provided);
    }

    private static string? ExtractRequestTarget(string request)
    {
        using var reader = new StringReader(request);
        var requestLine = reader.ReadLine();
        if (string.IsNullOrWhiteSpace(requestLine))
        {
            return null;
        }

        var parts = requestLine.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        return parts.Length >= 2 ? parts[1] : null;
    }

    private static Dictionary<string, string> ParseQuery(string query)
    {
        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var pair in query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var parts = pair.Split('=', 2);
            if (parts.Length != 2)
            {
                continue;
            }

            values[Uri.UnescapeDataString(parts[0])] = Uri.UnescapeDataString(parts[1]);
        }

        return values;
    }

    private void SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value))
        {
            return;
        }

        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }

    private sealed class WebSocketClient : IDisposable
    {
        private readonly SemaphoreSlim _writeLock = new(1, 1);

        public WebSocketClient(TcpClient tcpClient, NetworkStream stream)
        {
            TcpClient = tcpClient;
            Stream = stream;
        }

        public TcpClient TcpClient { get; }
        public NetworkStream Stream { get; }

        /// <summary>Serialize all writes to this client's stream — heartbeat pings and
        /// broadcast frames run on different threads and must not interleave.</summary>
        public async Task WriteAsync(byte[] frame)
        {
            await _writeLock.WaitAsync();
            try
            {
                await Stream.WriteAsync(frame.AsMemory(0, frame.Length));
                await Stream.FlushAsync();
            }
            finally
            {
                _writeLock.Release();
            }
        }

        public void Dispose()
        {
            try
            {
                _writeLock.Dispose();
            }
            catch
            {
            }

            try
            {
                Stream.Dispose();
            }
            catch
            {
            }

            try
            {
                TcpClient.Dispose();
            }
            catch
            {
            }
        }
    }
}
