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
using MeetingFlow.WinUI.Models;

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
    private readonly SemaphoreSlim _pendingConnections = new(8, 8);

    private TcpListener? _listener;
    private CancellationTokenSource? _serverCts;
    private string _companionHtml = "<html><body><h1>Companion UI not found.</h1></body></html>";
    private bool _isRunning;
    private Uri? _localUrl;
    private int _connectedDevices;
    private byte[]? _pairingKey;
    private string? _encodedPairingKey;
    private string? _pairingChallenge;

    private readonly object _tokenLock = new();
    private string _pendingTokens = string.Empty;
    private CancellationTokenSource? _flushCts;
    private Timer? _heartbeatTimer;
    private const int HeartbeatIntervalMs = 15_000;
    private const int HttpRequestBufferBytes = 4096;
    private const int MaxHttpRequestBytes = 16 * 1024;
    private const int MaxWebSocketClients = 8;
    private readonly CompanionCommandDecoder _commandDecoder = new();
    private readonly object _commandLock = new();

    /// <summary>Raised (off the UI thread) for each verified command from the phone.</summary>
    public event Action<CompanionCommand>? CommandReceived;

    /// <summary>Supplies the meeting state the phone shows (macOS LocalWebServer.pushState).</summary>
    public Func<Dictionary<string, object?>>? StateProvider { get; set; }

    /// <summary>Supplies recent answers for a phone that joins mid-meeting.</summary>
    public Func<IReadOnlyList<Dictionary<string, object?>>>? HistoryProvider { get; set; }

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
            _pairingKey = GenerateRandomBytes(32);
            _encodedPairingKey = Base64UrlEncode(_pairingKey);
            _pairingChallenge = GeneratePairingChallenge();
            LocalUrl = BuildLocalUrl(ResolveLocalAddress(), port, _encodedPairingKey);
            IsRunning = true;

            EventBus.Shared.OnResponseToken += HandleResponseToken;
            EventBus.Shared.OnResponseGenerationStarted += HandleResponseStarted;
            EventBus.Shared.OnResponseComplete += HandleResponseComplete;
            EventBus.Shared.OnTranscriptionComplete += HandleTranscriptionComplete;
            EventBus.Shared.OnPartialTranscription += HandlePartialTranscription;

            _ = Task.Run(() => AcceptLoopAsync(_serverCts.Token));

            // Start heartbeat pings to detect dead connections
            _heartbeatTimer = new Timer(_ => SendHeartbeatPings(), null,
                TimeSpan.FromMilliseconds(HeartbeatIntervalMs),
                TimeSpan.FromMilliseconds(HeartbeatIntervalMs));

            AppLogger.UI.Info($"Local companion server listening on {LocalUrl.Host}:{LocalUrl.Port}");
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
        EventBus.Shared.OnTranscriptionComplete -= HandleTranscriptionComplete;
        EventBus.Shared.OnPartialTranscription -= HandlePartialTranscription;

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
        _pairingKey = null;
        _encodedPairingKey = null;
        _pairingChallenge = null;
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
                if (!await _pendingConnections.WaitAsync(0, cancellationToken))
                {
                    tcpClient.Dispose();
                    continue;
                }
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
            using var headerTimeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            headerTimeout.CancelAfter(TimeSpan.FromSeconds(5));
            var request = await ReadHttpRequestAsync(stream, headerTimeout.Token);
            if (string.IsNullOrWhiteSpace(request))
            {
                return;
            }

            if (IsWebSocketUpgrade(request))
            {
                if (!CompanionRequestPolicy.HasLocalHost(request)
                    || !CompanionRequestPolicy.IsSameOriginIfPresent(request)
                    || !IsAuthorizedWebSocket(request))
                {
                    await SendForbiddenResponseAsync(stream, cancellationToken);
                    return;
                }

                await UpgradeToWebSocketAsync(tcpClient, stream, request, cancellationToken);
                ownershipTransferred = true;
                return;
            }

            if (CompanionRequestPolicy.IsCompanionPageRequest(request) && CompanionRequestPolicy.HasLocalHost(request))
            {
                await ServeCompanionHtmlAsync(stream, cancellationToken);
            }
            else
            {
                // Only the documented page is served; no other LAN path inherits it.
                await SendForbiddenResponseAsync(stream, cancellationToken);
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
            _pendingConnections.Release();
        }
    }

    private async Task<string> ReadHttpRequestAsync(NetworkStream stream, CancellationToken cancellationToken)
    {
        var buffer = new byte[HttpRequestBufferBytes];
        using var requestBytes = new MemoryStream();

        while (!cancellationToken.IsCancellationRequested)
        {
            int read = await stream.ReadAsync(buffer.AsMemory(0, buffer.Length), cancellationToken);
            if (read <= 0) break;

            requestBytes.Write(buffer, 0, read);
            if (HasHttpHeaderTerminator(requestBytes))
            {
                return Encoding.UTF8.GetString(requestBytes.ToArray());
            }

            if (requestBytes.Length > MaxHttpRequestBytes) break;
        }

        return Encoding.UTF8.GetString(requestBytes.ToArray());
    }

    private static bool HasHttpHeaderTerminator(MemoryStream requestBytes)
    {
        if (requestBytes.Length < 4) return false;

        var data = requestBytes.GetBuffer();
        var length = (int)requestBytes.Length;
        for (int i = 3; i < length; i++)
        {
            if (IsHttpHeaderTerminatorAt(data, i))
            {
                return true;
            }
        }

        return false;
    }

    private static bool IsHttpHeaderTerminatorAt(byte[] data, int index)
    {
        return data[index - 3] == '\r'
            && data[index - 2] == '\n'
            && data[index - 1] == '\r'
            && data[index] == '\n';
    }

    private static bool IsWebSocketUpgrade(string request)
    {
        return request.IndexOf("Upgrade: websocket", StringComparison.OrdinalIgnoreCase) >= 0;
    }

    private async Task ServeCompanionHtmlAsync(NetworkStream stream, CancellationToken cancellationToken)
    {
        var html = _companionHtml.Replace("__MEETING_FLOW_PAIRING_CHALLENGE__", _pairingChallenge ?? string.Empty);
        var body = Encoding.UTF8.GetBytes(html);
        var header = string.Join("\r\n",
            "HTTP/1.1 200 OK",
            "Content-Type: text/html; charset=utf-8",
            $"Content-Length: {body.Length}",
            "Connection: close",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "X-Frame-Options: DENY",
            "Referrer-Policy: no-referrer",
            $"Content-Security-Policy: {CompanionRequestPolicy.ContentSecurityPolicy}",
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

        var selectedProtocol = ExtractWebSocketProtocol(request);
        var responseLines = new List<string>
        {
            "HTTP/1.1 101 Switching Protocols",
            "Upgrade: websocket",
            "Connection: Upgrade",
            $"Sec-WebSocket-Accept: {acceptKey}"
        };
        if (!string.IsNullOrWhiteSpace(selectedProtocol))
        {
            responseLines.Add($"Sec-WebSocket-Protocol: {selectedProtocol}");
        }
        responseLines.Add("");
        responseLines.Add("");
        var response = string.Join("\r\n", responseLines);

        var responseBytes = Encoding.UTF8.GetBytes(response);
        await stream.WriteAsync(responseBytes.AsMemory(0, responseBytes.Length), cancellationToken);
        await stream.FlushAsync(cancellationToken);

        var client = new WebSocketClient(tcpClient, stream);
        if (!AddClient(client))
        {
            client.Dispose();
            return;
        }
        _ = Task.Run(() => ReceiveLoopAsync(client, cancellationToken), cancellationToken);
        _ = BroadcastAsync(new Dictionary<string, string>
        {
            ["type"] = "connected",
            ["message"] = "Meeting Flow companion connected"
        });
        if (HistoryProvider?.Invoke() is { } history)
            _ = BroadcastObjectAsync(new Dictionary<string, object?> { ["type"] = "history", ["answers"] = history });
        NotifyStateChanged();
    }

    /// <summary>Sends the phone a fresh meeting state; safe to call from any thread.</summary>
    public void NotifyStateChanged()
    {
        if (ConnectedDevices == 0 || StateProvider is null) return;
        EventBus.DispatchUI(() =>
        {
            try
            {
                var state = StateProvider();
                state["type"] = "state";
                _ = BroadcastObjectAsync(state);
            }
            catch (Exception ex)
            {
                AppLogger.Core.Warning($"Companion state push failed: {ex.Message}");
            }
        });
    }

    private void HandleTranscriptionComplete(TranscriptionEvent evt)
    {
        if (evt.Speaker is SpeakerLabel.Ai || string.IsNullOrWhiteSpace(evt.Text)) return;
        _ = BroadcastAsync(new Dictionary<string, string>
        {
            ["type"] = "transcript_final",
            ["id"] = (evt.TurnId ?? Guid.NewGuid()).ToString(),
            ["text"] = evt.Text,
            ["speaker"] = evt.Speaker == SpeakerLabel.Interviewer ? "Speaker" : "You"
        });
    }

    private void HandlePartialTranscription(PartialTranscriptionEvent evt)
    {
        if (evt.Speaker is SpeakerLabel.Ai) return;
        _ = BroadcastAsync(new Dictionary<string, string>
        {
            ["type"] = "transcript_partial",
            ["text"] = evt.Text,
            ["speaker"] = evt.Speaker == SpeakerLabel.Interviewer ? "Speaker" : "You"
        });
    }

    private void HandleCommandText(string text)
    {
        var key = _pairingKey;
        if (key is null) return;
        CompanionCommand? command;
        lock (_commandLock) command = _commandDecoder.Decode(text, key);
        if (command is null) return;
        AppLogger.Core.Info($"Companion command: {command.GetType().Name}");
        try { CommandReceived?.Invoke(command); }
        catch (Exception ex) { AppLogger.Core.Warning($"Companion command failed: {ex.Message}"); }
        NotifyStateChanged();
    }

    private async Task ReceiveLoopAsync(WebSocketClient client, CancellationToken cancellationToken)
    {
        var buffer = new byte[2048];
        // Commands from the phone can arrive split across reads or several to a read.
        var pending = new List<byte>();

        try
        {
            while (!cancellationToken.IsCancellationRequested && client.TcpClient.Connected)
            {
                int read = await client.Stream.ReadAsync(buffer.AsMemory(0, buffer.Length), cancellationToken);
                if (read <= 0)
                {
                    break;
                }
                pending.AddRange(buffer.AsSpan(0, read).ToArray());
                while (WebSocketFrameReader.Next(pending) is { } frame)
                {
                    if (frame.Opcode == 0x1) HandleCommandText(Encoding.UTF8.GetString(frame.Payload));
                    else if (frame.Opcode == 0x8) return;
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

    private bool AddClient(WebSocketClient client)
    {
        lock (_clientsLock)
        {
            if (_clients.Count >= MaxWebSocketClients)
            {
                return false;
            }
            _clients.Add(client);
            ConnectedDevices = _clients.Count;
            return true;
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

    private Task BroadcastAsync(IReadOnlyDictionary<string, string> payload) =>
        BroadcastJsonAsync(JsonSerializer.Serialize(payload));

    private Task BroadcastObjectAsync(IReadOnlyDictionary<string, object?> payload) =>
        BroadcastJsonAsync(JsonSerializer.Serialize(payload));

    private async Task BroadcastJsonAsync(string json)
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

        var frameText = EncryptFrameText(Encoding.UTF8.GetBytes(json));
        if (frameText is null)
        {
            return;
        }

        var frame = EncodeWebSocketFrame(frameText);
        var writes = snapshot.Select(async client =>
        {
            try { await client.WriteAsync(frame); return (client, failed: false); }
            catch { return (client, failed: true); }
        });
        var results = await Task.WhenAll(writes);
        var deadClients = results.Where(result => result.failed).Select(result => result.client);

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
        NotifyStateChanged();
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        FlushTokens();
        _ = BroadcastAsync(new Dictionary<string, string>
        {
            ["type"] = "complete",
            ["id"] = evt.ResponseId.ToString(),
            ["text"] = evt.FullText,
            ["question"] = ConversationContextManager.Shared.History.LastOrDefault(t => t.Speaker == "interviewer")?.Text ?? string.Empty,
            ["category"] = evt.QuestionCategory
        });
        NotifyStateChanged();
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
            if (!IsUsableNetworkInterface(networkInterface)) continue;

            var address = FirstUsableIPv4Address(networkInterface);
            if (address is not null)
            {
                return address;
            }
        }

        return "127.0.0.1";
    }

    private static bool IsUsableNetworkInterface(NetworkInterface networkInterface)
    {
        return networkInterface.OperationalStatus == OperationalStatus.Up
            && networkInterface.NetworkInterfaceType != NetworkInterfaceType.Loopback;
    }

    private static string? FirstUsableIPv4Address(NetworkInterface networkInterface)
    {
        foreach (var address in networkInterface.GetIPProperties().UnicastAddresses)
        {
            if (address.Address.AddressFamily == AddressFamily.InterNetwork
                && !IPAddress.IsLoopback(address.Address))
            {
                return address.Address.ToString();
            }
        }

        return null;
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

    private static Uri BuildLocalUrl(string host, int port, string pairingKey)
    {
        return new Uri($"http://{host}:{port}/#key={pairingKey}");
    }

    private static byte[] GenerateRandomBytes(int count)
    {
        var bytes = new byte[count];
        RandomNumberGenerator.Fill(bytes);
        return bytes;
    }

    private static string GeneratePairingChallenge()
    {
        return Base64UrlEncode(GenerateRandomBytes(16));
    }

    private static string Base64UrlEncode(byte[] bytes)
    {
        return Convert.ToBase64String(bytes)
            .TrimEnd('=')
            .Replace('+', '-')
            .Replace('/', '_');
    }

    private bool IsAuthorizedWebSocket(string request)
    {
        if (_pairingKey is null || string.IsNullOrWhiteSpace(_pairingChallenge))
        {
            return false;
        }

        var proof = ExtractWebSocketProtocol(request);
        if (string.IsNullOrWhiteSpace(proof) || !proof.StartsWith("mf.v1.", StringComparison.Ordinal))
        {
            return false;
        }

        using var hmac = new HMACSHA256(_pairingKey);
        var expected = Base64UrlEncode(hmac.ComputeHash(Encoding.UTF8.GetBytes(_pairingChallenge)));
        var provided = proof["mf.v1.".Length..];
        return FixedTimeEquals(provided, expected);
    }

    private static string? ExtractWebSocketProtocol(string request)
    {
        const string header = "Sec-WebSocket-Protocol:";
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

        return request[start..end]
            .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .FirstOrDefault(value => value.StartsWith("mf.v1.", StringComparison.Ordinal));
    }

    private static bool FixedTimeEquals(string provided, string expected)
    {
        var providedBytes = Encoding.UTF8.GetBytes(provided);
        var expectedBytes = Encoding.UTF8.GetBytes(expected);
        if (providedBytes.Length != expectedBytes.Length)
        {
            return false;
        }

        return CryptographicOperations.FixedTimeEquals(providedBytes, expectedBytes);
    }

    private string? EncryptFrameText(byte[] plaintext)
    {
        if (_pairingKey is null)
        {
            return null;
        }

        var nonce = GenerateRandomBytes(16);
        var ciphertext = XorWithHmacKeystream(plaintext, _pairingKey, nonce);
        var tag = HmacSha256(_pairingKey, Concat(
            Encoding.UTF8.GetBytes("mf-v1-frame"),
            nonce,
            ciphertext));
        return JsonSerializer.Serialize(new Dictionary<string, string>
        {
            ["type"] = "encrypted",
            ["iv"] = Base64UrlEncode(nonce),
            ["ciphertext"] = Base64UrlEncode(ciphertext),
            ["tag"] = Base64UrlEncode(tag)
        });
    }

    private static byte[] HmacSha256(byte[] key, byte[] data)
    {
        using var hmac = new HMACSHA256(key);
        return hmac.ComputeHash(data);
    }

    private static byte[] XorWithHmacKeystream(byte[] input, byte[] key, byte[] nonce)
    {
        var output = new byte[input.Length];
        var offset = 0;
        uint counter = 0;

        while (offset < input.Length)
        {
            var counterBytes = BitConverter.GetBytes(IPAddress.HostToNetworkOrder((int)counter));
            var block = HmacSha256(key, Concat(
                Encoding.UTF8.GetBytes("mf-v1-stream"),
                nonce,
                counterBytes));

            for (var i = 0; i < block.Length && offset < input.Length; i++, offset++)
            {
                output[offset] = (byte)(input[offset] ^ block[i]);
            }
            counter++;
        }

        return output;
    }

    private static byte[] Concat(params byte[][] arrays)
    {
        var length = arrays.Sum(array => array.Length);
        var result = new byte[length];
        var offset = 0;
        foreach (var array in arrays)
        {
            Buffer.BlockCopy(array, 0, result, offset, array.Length);
            offset += array.Length;
        }
        return result;
    }

    private void SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value))
        {
            return;
        }

        field = value;
        EventBus.DispatchUI(() => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name)));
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
